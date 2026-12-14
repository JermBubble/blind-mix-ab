# Third-party components

- **libebur128 1.2.6** — MIT license. Source, upstream reference, hashes, and COPYING
  are in `vendor/libebur128/`. https://github.com/jiixyj/libebur128/tree/v1.2.6
- **minimp3** — CC0, pinned to commit
  `a86cb039a949337a271c7a342a73b3392628a882`. Unmodified headers, license, and
  provenance are in `vendor/minimp3/`. https://github.com/lieff/minimp3
- **AppKit and AudioToolbox** — Apple system frameworks, supplied by macOS and not
  redistributed here.
- **Audio Export Checker** — this project's earlier decoding, WAV inspection,
  and loudness components have been reused as local source.

Test-only FFmpeg is used to generate an original MP3 fixture. It is not included
with the app or source package. All bundled demo audio is originally synthesized
by `examples/make_demo.py`; no user music or third-party recordings are included.
