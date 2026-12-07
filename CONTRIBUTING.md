# Working on Thrum

## Build and check in a minute

```
tools/build.sh --check   # build/Thrum.app for this Mac + self-test
tools/build.sh --run     # build and (re)start it in the background
```

No Xcode project: `tools/common.sh` calls `swiftc` on everything in `Sources/`. Strings live next to each other in the code as `tr("English", "Русский")`, so a change never forgets the other language.

## Command line

The app binary doubles as a test tool. Nothing below shows a window or a menu bar icon.

```
B=build/Thrum.app/Contents/MacOS/Thrum
$B --selftest                   # gestures, edges, beat detector, waveforms, versions
$B --probe                      # what's available on this Mac
$B --play tap 1.0 5             # five taps; names: tick tap knock thump bass snap sys1…sys6 sys15 sys16
$B --play tap 1.0 5 persistent  # same, other way of holding the motor (recycle | persistent | fresh)
$B --analyze song.wav 0.5       # beat detection on a file, motor stays quiet; THRUM_CSV=hits.csv
$B --watch 20                   # effects live without UI, counters in ~/Library/Logs/Thrum.log
$B --speaker song.wav 10 30     # experimental: 10 s of a file through the trackpad; THRUM_DRY=1 for stats only
$B --scroll-probe               # page-end detection on the window under the pointer (needs Accessibility for your terminal)
THRUM_LANG=ru $B --render-settings settings.png   # pictures: --render-welcome, --render-hero, --render-dmg-background
```

To test with the app's real permissions rather than your terminal's: `open -g -n build/Thrum.app --args --watch 20`, then read the log.

## Where things are

| File | What |
|---|---|
| `Sources/MT.swift` | MultitouchSupport bindings (`dlsym`), device discovery |
| `Sources/Haptics.swift` | waveforms and the haptic engine: queue, rate limit, finger gate |
| `Sources/Touch.swift` | raw finger frames |
| `Sources/Effects.swift` | scroll, gestures (with the macOS veto), edges, texture, buttons |
| `Sources/ScrollEnd.swift`, `Desktops.swift` | where a page ends; what a swipe means and which desktop is current |
| `Sources/AudioTap.swift`, `BeatDetector.swift`, `MusicEffect.swift` | system audio → beats → pulses |
| `Sources/TrackpadSpeaker.swift`, `SpeakerMode.swift` | the speaker experiment |
| `Sources/AppModel.swift` | settings and wiring |
| `Sources/UI/` | menu bar menu, settings and welcome windows, pictures |
| `docs/HOW-IT-WORKS.md` | what we know about the motor |

A new kind of pulse is one entry in `Waveform` (Haptics.swift): pulse amplitude 14–70 (factory clicks use 16–48), pulse length 4–8 ms, up to five tones of at most 10.6 ms each, 94 Hz or higher. Try it with `--play <name>`.

## Releases

`tools/release.sh` builds a universal app with the hardened runtime, notarizes and staples it, builds the disk image with `dmgbuild`, and notarizes and staples that too. Output goes to `dist/`. It needs a Developer ID Application certificate and a notarytool keychain profile:

```
python3 -m venv tools/.venv && tools/.venv/bin/pip install dmgbuild
NOTARY_PROFILE=<your profile> tools/release.sh
```

The version lives in `VERSION`. The release asset must keep the name `Thrum.dmg`, because the download links point to `releases/latest/download/Thrum.dmg`.
