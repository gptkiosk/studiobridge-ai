#!/usr/bin/env python3
"""Finds when each word is sung in a vocal recording.

Run by server.py as a separate process, so the speech model's memory is released afterwards.
Usage: align.py <audio file> <model name> [<language>]   ->   JSON on standard output:
  {"words": [{"w": "lantern", "t": 12.34}, ...], "seconds": <length of the audio>}
"""
import json
import sys

import whisper


def main():
    audio_path, model_name = sys.argv[1], sys.argv[2]
    language = sys.argv[3] if len(sys.argv) > 3 else "en"
    model = whisper.load_model(model_name, device="cpu")
    result = model.transcribe(
        audio_path,
        language=language,
        word_timestamps=True,
        fp16=False,
        condition_on_previous_text=False,   # stops one mistake snowballing through the song
        verbose=None,
    )
    words = []
    for segment in result.get("segments", []):
        for word in segment.get("words", []):
            text = word.get("word", "").strip()
            if text:
                words.append({"w": text, "t": round(float(word["start"]), 2)})
    seconds = result["segments"][-1]["end"] if result.get("segments") else 0
    json.dump({"words": words, "seconds": round(float(seconds), 2)}, sys.stdout)


if __name__ == "__main__":
    main()
