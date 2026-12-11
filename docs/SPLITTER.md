# Splitter service

An optional companion that runs on a Mac on your own network. It does the two jobs the app
cannot do with Apple frameworks or OpenRouter:

- **Splitting** a song into backing, rhythm (drums + bass) and vocals, optionally keeping every
  instrument as its own file, using [Demucs](https://github.com/facebookresearch/demucs).
- **Timing** sung words in a vocal recording, using
  [Whisper](https://github.com/openai/whisper), so lyrics can follow the music.

It is a single Python file using only the standard library; Demucs and Whisper run as separate
processes per request, so memory is released when a song is done.

## Requirements

- An Apple silicon Mac. PyTorch no longer publishes builds for Intel Macs, and Demucs holds an
  Intel Mac to a PyTorch release with published vulnerabilities. Measured on an M4 with 16 GB: a 38-second song splits in
  about 15 seconds using about 2 GB of memory, and a three-minute vocal is timed in about 21
  seconds. Idle, the service uses about 20 MB and no CPU.
- Python 3.11, `ffmpeg` on the `PATH`, and about 2 GB of disk (environment 1 GB, split models
  0.4 GB, timing model 0.5 GB).

## Install

```sh
mkdir -p ~/StudioBridgeSplitter && cd ~/StudioBridgeSplitter
cp /path/to/studiobridge-ai/splitter/server.py /path/to/studiobridge-ai/splitter/align.py .
python3.11 -m venv venv
venv/bin/pip install -r /path/to/studiobridge-ai/splitter/requirements.txt
venv/bin/python server.py
```

The first start writes a random secret to `token` (readable only by you) and listens on port
8765. Models are downloaded the first time each is used.

In the app, open the gear icon on the Mix tab and enter the address, for example
`http://my-mac.local:8765`, and the contents of `token`.

### Start at login

Save this as `~/Library/LaunchAgents/com.example.studiobridge-splitter.plist`, with your own
paths, then run `launchctl bootstrap gui/$(id -u) <that file>`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.example.studiobridge-splitter</string>
  <key>ProgramArguments</key>
  <array>
    <string>/Users/you/StudioBridgeSplitter/venv/bin/python</string>
    <string>/Users/you/StudioBridgeSplitter/server.py</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>/opt/homebrew/bin:/usr/bin:/bin</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
</dict>
</plist>
```

Do not add `ProcessType` `Background`: it throttles the CPU and made splitting about five times
slower when tried.

## Settings

| Environment variable | Default | Meaning |
| --- | --- | --- |
| `SPLITTER_PORT` | `8765` | Port to listen on |
| `SPLITTER_HOME` | the folder holding `server.py` | Where `token` and `jobs/` live |
| `SPLITTER_ALIGN_MODEL` | `small` | Whisper model. `base` was tried and missed whole verses of singing |

## Requests

Every request needs the secret in the `X-StudioBridge-Token` header.

| Request | Answer |
| --- | --- |
| `GET /health` | `{"ok": true, "busy": false}` |
| `POST /split?name=<file>&detail=4` or `6`, body = audio | `{"id", "stems": ["backing","rhythm","vocals"], "parts": [...], "seconds"}` |
| `GET /jobs/<id>/<stem>.wav` | one of the three deck stems |
| `GET /jobs/<id>/parts/<part>.wav` | one instrument: vocals, drums, bass, other; with `detail=6` also guitar and piano |
| `POST /align?name=<file>`, body = a vocal recording | `{"words": [{"w": "word", "t": 12.34}], "seconds"}` |

One request is handled at a time; a second gets HTTP 429. Uploads are limited to 300 MB.
Finished jobs are deleted after 45 minutes.

## Known limits

- Versions are pinned in `requirements.txt`. CI only compiles the service, so a torch or Demucs
  change is checked by hand on the splitter Mac: split a song with both models, fetch every stem
  and part, and time a vocal.
- The six-part model's piano separation is the weakest, by its authors' own account.
- GPU (MPS) execution fails in the pinned PyTorch for this model, so the CPU is used.
- Plain HTTP on the local network: keep it on a network you trust.
