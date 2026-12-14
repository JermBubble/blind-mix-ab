# Blind Mix A/B for Mac

**Built by [JermBubble](https://github.com/JermBubble)**

**[Download v1.0 for Mac](https://github.com/JermBubble/blind-mix-ab/releases/download/v1.0/Blind-Mix-AB-Mac-v1.0.zip)** · [Release notes and all downloads](https://github.com/JermBubble/blind-mix-ab/releases) · [Source code](https://github.com/JermBubble/blind-mix-ab)

A native Mac listening tool for comparing two WAV or MP3 mixes with a shared
playhead, full-file loudness matching, blind labels, and optional simultaneous
playback. **No Terminal, Python installation, browser, or internet is needed to
use the finished app.**

## Start listening

1. Open **Blind Mix AB.app**. No audio plays automatically.
2. Drop one WAV or MP3 on each card, or drop two files together on either card.
   The **Choose mix** buttons also work. **Try demo pair** loads an original
   dry/punchy mix and a compressed/reverberant version.
3. Wait for both files to finish preparing. **Match loudness** starts enabled.
4. Click **Play**. Switch between **A only** and **B only** without restarting the
   song. **Pause** holds the heard position, **Stop** returns to the start (or loop
   in when looping), and the timeline lets you seek.
5. Compare a short passage with **Set loop in**, **Set loop out**, and **Loop**.
6. Turn on **Blind mode** to randomize the A/B assignments and hide filenames,
   waveforms, and measurements. Pick a preference, add notes, then **Reveal mixes**.
   Reveal keeps the same assignment; **New blind round** randomizes again.

Keyboard shortcuts: **Space** plays/pauses; **1, 2, 3, 4** select A, B, Both, Split.
Shortcuts do not intercept typing in the notes or alignment field.

The app supports Apple silicon and Intel Macs on macOS 12 or later. Headphones or
your usual monitoring setup can be used through the Mac's selected audio output.

## The four audition modes

| Mode | What you hear |
| --- | --- |
| **A only** | The coded A mix, preserving its stereo channels. |
| **B only** | The coded B mix at the same timeline position. |
| **Both** | Both stereo mixes together, each at half amplitude (−6.02 dB). |
| **Split** | The same blend, with A balanced slightly left and B slightly right. Default separation is 25%; the slider adjusts it. |

**Use solo A/B for your main quality decision.** Both and Split layer the audio:
correlated mixes can reinforce or cancel frequencies. Split changes the original
stereo balance; at full separation it retains A's left channel on the left and
B's right channel on the right. These modes help explore differences but cannot
separate stems or independently score compression, reverb, or mix quality.

## Loudness matching and headroom

- Each source is analyzed with the same libebur128 engine used in Audio Export
  Checker, then prepared for 48 kHz stereo playback using macOS's high-quality
  sample-rate converter.
- Matching is based on integrated LUFS measured on the **actual prepared stereo
  signal**, so mono-to-stereo duplication and rate conversion are accounted for.
- Only the louder signal is turned down to the quieter signal's loudness. No
  signal is boosted, compressed, or limited to achieve the match.
- A shared attenuation preserves relative levels while leaving at least 1 dB of
  sample headroom based on the prepared files' measured sample peaks. It is not a
  certified true-peak ceiling for every possible output device or conversion.
- Both/Split use an additional 0.5 weight per mix to keep coherent summing within
  that sample headroom. Switching between these modes can change perceived volume.
- Output volume starts at 50%. It affects monitoring, not the original files.
- If a file is shorter than 400 ms, silent, or below the loudness gate, the app
  clearly reports that loudness matching is unavailable and preserves original
  relative levels with the common headroom trim.

The user decides which mix sounds better. There is no automated quality score.

## Timing and alignment

A single stereo AudioQueue callback reads both mixes at one integer frame
position. Changing audition mode changes mixing coefficients, not either file's
playhead. A 10 ms gain transition reduces clicks when modes or gains change.

Files with different sample rates are converted to the same 48 kHz playback rate.
This aligns time, not musical content: export alternate mixes from the same bar
and starting point. **Original B offset (ms)** adjusts the second imported file;
positive values advance its content. The offset stays tied to the imported file,
even if blind labels are randomized. It is disabled while identities are hidden.

Different-length files use the longer available timeline, with silence after the
shorter source ends. A loop always wraps both sources on the same frame.

## Privacy and limits

- Your original audio is read only. No uploads, playback recording, or network
  requests are made.
- Prepared Float32 stereo caches are stored in a private, per-session temporary
  directory. They are read through a memory map and removed on normal quit. An
  abnormal process termination can leave temporary caches until system cleanup.
- A prepared stereo cache uses about 23 MB per minute per mix. Allow enough local
  disk space; both mixes can each be up to 60 minutes long.
- Supports mono/stereo standard PCM/float WAV and MP3, including MP3 gapless
  metadata when provided. RF64/BW64, compressed WAV, and multichannel playback are
  outside this version.
- **Copy comparison** copies preference, notes, mode, match status, alignment, and
  position. Hidden source identities stay hidden in copied reports until reveal.
  Notes and preferences are session-only; copy them before quitting.

## Source and validation

The app is built with Swift, AppKit, AudioToolbox, libebur128, and minimp3. Audio
decoding and loudness components are adapted from Audio Export Checker. This
project was developed with AI assistance; source and tests are included for review.

Validation covers shared timing, pause/seek/loop behavior, gain ramps, summing,
stereo balance, blind identity mapping, loudness matching, output headroom,
44.1/48/96/192 kHz preparation, mono/stereo matching, MP3, and input immutability.
The exact renderer used for device playback also produces the offline test audio.
See `tests/CoreTests.swift` and `tests/integration.py`.

Version 1.0 validation: 32 core assertions and 9 integration tests passed,
including the MP3 fixture. The running app also passed 16 checks for prepared
demo tracks, control placement, blind concealment, reveal mapping, and Split
controls. A silent output-creation probe succeeded at 48 kHz stereo.

Live speaker/headphone playback still needs a listening check on the user's
chosen device. This is an early local build, ad-hoc signed and not Apple-notarized.

## Development only

Rebuild using Apple's Xcode command-line tools:

```sh
bash macos/build.sh
```

Recreate the original demo pair with Python 3:

```sh
python3 examples/make_demo.py
```

Run the core and compiled-app integration tests:

```sh
bash tests/run.sh
```

For the MP3-encoding fixture, set `BLIND_MIX_TEST_FFMPEG` to a test-only FFmpeg
binary. FFmpeg is not bundled or required by the app.

The binary's diagnostic `--prepare` and `--render` commands exercise the same
preparation and renderer offline. No audio device is started by those commands.
The optional developer `UI-Validation.flag` resource enables a UI check using only
the bundled demo pair, without playing sound. It is absent from distributed builds.

## Components

Unmodified libebur128 1.2.6 source and its MIT license are in `vendor/libebur128/`.
The pinned minimp3 source and CC0 license are in `vendor/minimp3/`. Their license
notices are included in the app's Resources folder. Apple frameworks come with
macOS. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## More from JermBubble

[Audio Export Checker](https://github.com/JermBubble/audio-export-checker) measures
integrated LUFS and true peak for WAV/MP3 exports.

Next planned project: an audio-reactive visualizer.
