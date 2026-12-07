# TorporSync

Companion for TorporSim and aggro.torpor.dk. `torporsync link | run | status | install | unlink`, `--wow <folder>` to override discovery.
Protocol: docs/plans/2026-12-07-sync-protocol.md, section "TorporSync". Build: `cargo build --release` (Linux needs libdbus-1-dev).
Idea of the inbox addons credits Forever AI Companion (MIT, github.com/lucasmenares/forever-ai-companion); no code ported.

## How questions arrive
`/john` in the game draws a strip of black/white cells at the top of the screen and takes a screenshot; `torporsync run` watches `<wow>/Screenshots`, decodes the strip, sends the question and deletes that screenshot (screenshots without a strip are never touched). Format: protocol doc section 6.

## Voice (optional)
Answers can be spoken: install [Piper](https://github.com/rhasspy/piper) and `ffmpeg`, then set the voice model in the config file (`torporsync status` shows where the data lives; the config is `config.json` in the OS config dir under `torporsync`):
`{"piper_model": "/path/to/voice.onnx", "piper": "/path/to/piper"}` (`piper` only when it is not on PATH). Each answer is written into one of 60 pre-shipped ogg slots in `AddOns/TorporSim/Voice` (a slot is used once per game session); `/reload` gives them back. Without these, answers are text only. In the addon the option "John speaks" (`johnSpeaks`) turns the playback off.
