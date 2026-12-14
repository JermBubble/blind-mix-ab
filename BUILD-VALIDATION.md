# Version 1.0 validation

- Universal executable: Apple silicon (arm64) and Intel (x86_64).
- macOS deployment target: 12.0.
- Ad-hoc code signature verified; Apple notarization is not included.
- 32 core assertions passed.
- 9 compiled-app audio integration tests passed, including MP3 encoding and
  gapless preparation using a separate test-only FFmpeg executable.
- 16 running-app checks passed using only the bundled demo pair, without playing
  sound: preparation readiness; Play/Pause availability; seven control placement
  checks; hiding names, waveforms and metrics; preserving assignment on reveal;
  and enabling Split controls in the appropriate mode.
- AudioQueue creation for 48 kHz Float32 stereo returned success without starting
  playback. Actual audible playback on a chosen speaker or headphone device still
  needs a listening check.

The developer UI-validation flag is absent from the distributed app. Test tools,
private temporary audio caches, and user audio are not included in either ZIP.
