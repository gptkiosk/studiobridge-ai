#!/usr/bin/env python3
"""StudioBridge Splitter: splits a song into backing, rhythm and vocals with Demucs.

A small HTTP service for the home network. Python standard library only; Demucs runs as a
separate process for each song, so its memory is released as soon as the song is done.

  POST /split?name=<file name>&detail=4|6   body = the audio file
       -> {"id": ..., "stems": ["backing", "rhythm", "vocals"], "parts": [...], "seconds": ...}
  GET  /jobs/<id>/<stem>.wav          -> a deck stem (backing | rhythm | vocals)
  GET  /jobs/<id>/parts/<part>.wav    -> one instrument (vocals, drums, bass, other; with detail=6
                                         also guitar and piano)
  POST /align?name=<file name>        body = a vocal recording
       -> {"words": [{"w": "word", "t": seconds}, ...], "seconds": ...}   (see align.py)
  GET  /health                        -> {"ok": true}

The three deck stems are mixed from the instrument parts: rhythm = drums + bass, backing =
everything that is not vocals, drums or bass.

Every request must carry the shared secret in the X-StudioBridge-Token header.
"""
import hmac
import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

HOME = Path(os.environ.get("SPLITTER_HOME", Path(__file__).resolve().parent))
PORT = int(os.environ.get("SPLITTER_PORT", "8765"))
JOBS = HOME / "jobs"
TOKEN_FILE = HOME / "token"
PYTHON = os.environ.get("SPLITTER_PYTHON", sys.executable)
MAX_UPLOAD = 300 * 1024 * 1024          # bytes
JOB_LIFETIME = 45 * 60                  # seconds a finished job's files are kept (disk is tight)
SPLIT_TIMEOUT = 30 * 60                 # seconds
ALIGN_MODEL = os.environ.get("SPLITTER_ALIGN_MODEL", "small")   # "base" misses whole verses of sung vocals
ALIGN_SCRIPT = Path(__file__).resolve().parent / "align.py"
STEMS = ("backing", "rhythm", "vocals")
MODELS = {4: ("htdemucs_ft", ("vocals", "drums", "bass", "other")),
          6: ("htdemucs_6s", ("vocals", "drums", "bass", "guitar", "piano", "other"))}

busy = threading.Lock()


def token():
    return TOKEN_FILE.read_text().strip()


def clean_old_jobs():
    now = time.time()
    for job in JOBS.glob("*"):
        if job.is_dir() and now - job.stat().st_mtime > JOB_LIFETIME:
            shutil.rmtree(job, ignore_errors=True)


def mix(inputs, output: Path):
    if len(inputs) == 1:
        shutil.copyfile(inputs[0], output)
        return
    command = ["ffmpeg", "-loglevel", "error", "-y"]
    for item in inputs:
        command += ["-i", str(item)]
    command += ["-filter_complex", "amix=inputs=%d:normalize=0" % len(inputs), "-c:a", "pcm_f32le", str(output)]
    subprocess.run(command, check=True, timeout=300, stderr=subprocess.PIPE)


def split(job: Path, source: Path, detail: int):
    """Runs Demucs in 32-bit float, keeps each instrument as a part, and mixes the deck's three stems."""
    model, names = MODELS[detail]
    out = job / "out"
    subprocess.run(
        [PYTHON, "-m", "demucs", "-n", model, "-d", "cpu", "--float32", "--clip-mode", "none", "-o", str(out), str(source)],
        check=True, timeout=SPLIT_TIMEOUT, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
    )
    parts = job / "parts"
    shutil.move(str(out / model / source.stem), str(parts))
    shutil.rmtree(out, ignore_errors=True)
    source.unlink(missing_ok=True)
    mix([parts / "vocals.wav"], job / "vocals.wav")
    mix([parts / "drums.wav", parts / "bass.wav"], job / "rhythm.wav")
    mix([parts / (name + ".wav") for name in names if name not in ("vocals", "drums", "bass")], job / "backing.wav")
    return list(names)


class Handler(BaseHTTPRequestHandler):
    server_version = "StudioBridgeSplitter/1"

    def log_message(self, fmt, *args):          # one short line per request, no bodies
        sys.stderr.write("%s %s\n" % (time.strftime("%Y-%m-%d %H:%M:%S"), fmt % args))

    def reply(self, status, payload):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def authorised(self):
        given = self.headers.get("X-StudioBridge-Token", "")
        if given and hmac.compare_digest(given, token()):
            return True
        self.reply(401, {"error": "The splitter secret is missing or wrong."})
        return False

    def do_GET(self):
        if not self.authorised():
            return
        path = urlparse(self.path).path
        if path == "/health":
            return self.reply(200, {"ok": True, "busy": busy.locked()})
        match = re.fullmatch(r"/jobs/([0-9a-f]{16})/(backing|rhythm|vocals)\.wav", path)
        part = re.fullmatch(r"/jobs/([0-9a-f]{16})/parts/(vocals|drums|bass|other|guitar|piano)\.wav", path)
        file = None
        if match:
            file = JOBS / match.group(1) / (match.group(2) + ".wav")
        elif part:
            file = JOBS / part.group(1) / "parts" / (part.group(2) + ".wav")
        if not file or not file.is_file():
            return self.reply(404, {"error": "No such file. Finished songs are kept for 45 minutes."})
        self.send_response(200)
        self.send_header("Content-Type", "audio/wav")
        self.send_header("Content-Length", str(file.stat().st_size))
        self.end_headers()
        with file.open("rb") as handle:
            shutil.copyfileobj(handle, self.wfile)

    def do_POST(self):
        if not self.authorised():
            return
        url = urlparse(self.path)
        if url.path not in ("/split", "/align"):
            return self.reply(404, {"error": "Unknown address."})
        length = int(self.headers.get("Content-Length") or 0)
        if length <= 0 or length > MAX_UPLOAD:
            return self.reply(413, {"error": "The file is empty or larger than 300 MB."})
        if not busy.acquire(blocking=False):
            return self.reply(429, {"error": "Another song is being worked on. Try again in a minute."})
        job = None
        try:
            clean_old_jobs()
            query = parse_qs(url.query)
            name = (query.get("name") or ["song"])[0]
            detail = 6 if (query.get("detail") or ["4"])[0] == "6" else 4
            extension = re.sub(r"[^a-z0-9]", "", Path(name).suffix.lower())[:5] or "wav"
            job = JOBS / secrets.token_hex(8)
            job.mkdir(parents=True)
            source = job / ("input." + extension)
            with source.open("wb") as handle:
                remaining = length
                while remaining > 0:
                    chunk = self.rfile.read(min(remaining, 1 << 20))
                    if not chunk:
                        raise IOError("upload ended early")
                    handle.write(chunk)
                    remaining -= len(chunk)
            started = time.time()
            if url.path == "/align":
                done = subprocess.run([PYTHON, str(ALIGN_SCRIPT), str(source), ALIGN_MODEL], check=True,
                                      timeout=SPLIT_TIMEOUT, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                shutil.rmtree(job, ignore_errors=True)
                return self.reply(200, json.loads(done.stdout.decode()))
            parts = split(job, source, detail)
            self.reply(200, {"id": job.name, "stems": list(STEMS), "parts": parts, "seconds": round(time.time() - started, 1)})
        except subprocess.CalledProcessError as error:
            detail = (error.stderr or b"").decode(errors="replace").strip().splitlines()[-1:] or ["unknown error"]
            if job:
                shutil.rmtree(job, ignore_errors=True)
            self.reply(422, {"error": "This file could not be processed: " + detail[0][:200]})
        except Exception as error:  # noqa: BLE001 - report anything else instead of dropping the connection
            if job:
                shutil.rmtree(job, ignore_errors=True)
            self.reply(500, {"error": "The splitter failed: " + str(error)[:200]})
        finally:
            busy.release()


def main():
    JOBS.mkdir(parents=True, exist_ok=True)
    if not TOKEN_FILE.exists():
        TOKEN_FILE.touch(mode=0o600)
        TOKEN_FILE.write_text(secrets.token_urlsafe(32) + "\n")
    os.chmod(TOKEN_FILE, 0o600)
    clean_old_jobs()
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()


if __name__ == "__main__":
    main()
