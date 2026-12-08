# How Thrum works

Thrum drives the haptic motor (Apple calls the trackpad's motor an *actuator*) through the private `MultitouchSupport.framework`. Nothing here is documented by Apple. Everything below was measured on one machine: a MacBook Pro with M3 Pro, built-in trackpad, macOS 27.0.1. Re-check it after a macOS update: `Thrum --probe` and `Thrum --selftest`.

## Finding the motor

The trackpad shows up in the IORegistry as `AppleMultitouchDevice` with `ActuationSupported = Yes` and a 64-bit `Multitouch ID`. Thrum loads the framework with `dlopen` and resolves every function with `dlsym`, so a missing symbol becomes a message instead of a crash. No permission is needed to drive the motor or to read finger positions, even from a background app.

```c
CFTypeRef MTActuatorCreateFromDeviceID(uint64_t deviceID);
IOReturn  MTActuatorOpen(CFTypeRef actuator, uint32_t options);      // options: 0
IOReturn  MTActuatorClose(CFTypeRef actuator);
IOReturn  MTActuatorActuate(CFTypeRef actuator, int32_t actuationID,
                            uint32_t flags, float intensity, float timeScale);
```

Opening takes about 11 ms the first time and about 8 ms after that. A successful `MTActuatorActuate` blocks for 3.6–4.3 ms. An ID that doesn't exist returns in microseconds.

## The eight factory waveforms

Valid IDs are 1–6, 15 and 16. IDs up to 36 return `kIOReturnNotFound`, and anything above 36 returns `kIOReturnBadArgument`. `MTActuatorGetProductionPlist` returns the factory table as an XML plist, with several variants for different hardware. Each entry has two parts:

- a **base waveform**: a Gaussian pulse 5–7 ms long, amplitude 16–48 depending on the ID. This is what you feel.
- up to two **tones**: short sines or squares (1.18 kHz, 3.6 kHz and similar) at small amplitudes. These make the audible "click".

IDs 15 and 16 have no pulse, only a 100 Hz sine at amplitude 0.29: a soft thud. Every entry also carries Light/Medium/Firm multipliers, which match the click strength setting in System Settings.

## The two floats

Most code that calls `MTActuatorActuate` passes zeros for the last three arguments, or declares the floats as integers. They are real floats (they arrive in `s0`/`s1` on arm64), and they matter:

- **`intensity`** scales the pulse and the tones. The driver clamps it to 0…2, then clamps the pulse amplitude to **14…70**. An intensity of exactly 0 means "factory amplitude, tones muted", not silence. That's why the zero everyone passes still clicks.
- **`timeScale`** stretches the durations. The pulse is clamped to 4…8 ms.
- **`flags`** bits 0/1/2 apply the Light/Medium/Firm multipliers, and bit 3 selects a mirrored variant of the ID.

Thrum maps each strength slider onto the range the driver actually allows for that waveform, so the left end of a slider is the faintest pulse the motor will play (amplitude 14), not a dead zone.

## Custom waveforms

```c
CFTypeRef MTActuationCreateFromDictionary(CFDictionaryRef waveform, uint64_t unused);  // 0
IOReturn  MTActuationActuate(CFTypeRef actuation, CFTypeRef actuator,
                             float intensity, float timeScale, uint32_t flags);
```

The dictionary has the same shape as a factory entry:

```
BaseWaveform     { Amplitude, DurationMS, Type = "Gaussian" }
BaseMultipliers  { Light, Medium, Firm }
Tones            [ { Amplitude 0…1, DelayMS, DurationMS, FrequencykHz, Type = "Sine" | "Square" } ]
ToneMultipliers  { Light, Medium, Firm }
```

Keep the dictionary alive until the call returns, or it is freed under you. The framework turns the dictionary into a short report for the motor:

- a 3-byte header: shape, pulse amplitude, pulse length;
- 5 bytes per tone: shape, amplitude 0–255, delay, duration, period.

Times are in units of 1/24 ms, so a tone lasts at most about 10.6 ms. Frequencies run from about 94 Hz to 12 kHz on a 24 kHz grid: 440 Hz becomes 436.4 Hz. **The parser keeps at most five tones.**

Thrum's own waveforms:

| Name | Used for | Shape |
|---|---|---|
| tick | scroll, rotate, texture | pulse 18, 4 ms, no tones, so it's silent |
| tap | zoom, buttons | pulse 26, 5 ms |
| knock | screen edges | pulse 34, 6 ms + 160 Hz sine |
| thump | swipes, corners | pulse 44, 7 ms + 110 Hz sine |
| bass | kick drum | no pulse, 100 Hz sine for 10 ms |
| snap | snare, hats | pulse 20, 4 ms + 600 Hz sine |

## One handle or many

A report on the [mactic](https://github.com/MatMercer/mactic) project says an actuator handle on M3 goes "spent" after one pulse. With correctly typed floats we couldn't tell from return codes. Thrum defaults to closing and reopening the handle in the background after every pulse; that costs about 8 ms and can't go stale. The two other modes, one long-lived handle and a fresh one per pulse, are under *Troubleshooting* in the gear menu. On the test machine all five pulses of the built-in test arrive in the default mode, and the normal click feels the same while Thrum holds the handle.

## Fingers

```c
MTDeviceCreateList();  MTRegisterContactFrameCallback(device, callback);  MTDeviceStart(device, 0);
// callback(device, touches, count, timestamp, frame)
```

Each finger is a 96-byte record: id at +16, state at +20 (3 touching, 4 touching and steady, 5 lifting), normalised x/y at +32/+36 (0…1, y up), size at +48. Thrum checks that the values make sense and turns gesture detection off if this layout ever changes. Finger presence still works then.

- **Pinch and rotate.** With two fingers, Thrum follows their distance and angle. It decides between a pinch and a two-finger scroll by whichever comes first: an 8 % change in distance or 10° of turn, against 8 mm of travel together. After that comes one detent per 12 % or 15°.
- **Swipes.** With three or more fingers, one thump once the group has moved about 22 mm, and only if every finger moved the same way. Before it plays, Thrum looks at what the swipe means on this Mac. The Trackpad settings live in the `com.apple.AppleMultitouchTrackpad` defaults (`TrackpadThreeFingerHorizSwipeGesture` and friends: 0 off, 1 pages, 2 desktops); a gesture that is switched off, or a three-finger swipe while three-finger drag is on, stays silent. For a sideways desktop swipe it asks SkyLight (`CGSCopyManagedDisplaySpaces`) which desktop is current on the display under the pointer. Fingers moving left go to the next desktop, so on the last one, or the first one going back, you get a knock instead of a thump.
- **The resting thumb.** A thumb lying on the glass while another finger points looks exactly like a pinch to geometry alone, and a thumb next to a two-finger scroll looks like a three-finger swipe. So macOS gets a veto: if it has been moving the pointer or scrolling for the last 100 ms (three events in a row, not one stray "may begin"), the gesture stays silent.

All of this is covered by `Thrum --selftest` with synthetic finger tracks.

## Everything else

- **Scroll and edges** come from ordinary `NSEvent` global monitors for scroll and mouse-move events, which need no permission.
- **The end of a page.** A scroll event says how far your fingers moved, not whether the page did, and plenty of pages keep sending events after they stop. So Thrum watches the content itself. Off the main thread, at most about 16 times a second, it asks the Accessibility API for the element under the pointer and a second one a third of a window further along (in case the first is a pinned header), notes their frames, and compares how far they moved with how far you scrolled. If they followed at least 40 % of the way, the page is moving. Rubber-banding moves them much less and counts as stuck, since that is macOS drawing the end. Elements as big as the window are skipped: they are the scroll area, not its content.

  Two things keep it from going quiet in the middle of a page. First, positions can arrive late. Safari and AppKit apps report them at once, but Chrome and apps built on Electron refresh them in batches, about every 0.36 s while you scroll, so a look can see nothing move on a page that is moving. Thrum measures that lag for each scroll area. One that has followed at once three times is judged after 0.15 s of no movement; anything else after twice its worst lag, at least 0.8 s. In practice the ticks stop about 0.2 s past the end in Safari and about a second past it in Chrome. Second, not everything under the pointer moves when its insides scroll. In a scroll area Thrum hasn't seen move yet, say a chat that already sits at its bottom, it goes quiet only if what stands still is ordinary content: text, images, links, buttons, table cells, or a block no taller than 40 % of the window. A canvas, a big pane or a text editor that never moved keeps ticking.

  Thrum keeps looking through the glide after a flick, not just while the fingers are down. A new flick picks its anchors again; if they are the same elements and nothing has moved, it is the same push going on, and the wait carries over instead of starting from zero. Only time spent pushing counts: Chromium doesn't refresh positions between gestures, so a pause proves nothing. A rubber band that snaps back between flicks counts as not moving: Thrum remembers where the content rested before the stretch. A gesture anywhere else starts from "don't know", so the end of one page never mutes another. Pushing about 12 pt back the other way drops "stuck" at once and takes fresh anchors: scrolling up from the end ticks right away, and a late Chromium batch can't be mistaken for a stop.

  1.0.1 and 1.0.2 got two things wrong. They looked only while the fingers were down and started the wait over with every flick, so in Chrome and Electron apps a flick was over before the 0.8 s ran out and nothing was ever decided. And they waited to see an area move before they would call it stuck, which never happens in a chat that opens at its bottom, like Claude. Pushing down there ticked forever. 1.0.3 fixed both. While a chat is still writing its reply the page really does move, so it ticks until the reply is done.

  Once stuck, the ticks stop and one knock plays for that push. Without Accessibility access the answer is "don't know", and scrolling ticks as before. `Thrum --scroll-probe` tries it on the window under the pointer; `--scroll-probe real` with `THRUM_SCROLL_STYLE=trackpad` scrolls it for real, finger-style, and back; `THRUM_SCROLL_STYLE=flick` does short flicks with a glide, the way most people scroll.
- **Feel buttons** asks the Accessibility API for the element under the pointer, at most about 30 times a second and off the main thread. It walks up to four parents looking for a button, link, menu item, tab or Dock item.
- **No finger, no pulse.** Every pulse is dropped when no finger has touched the trackpad in the last 120 ms, and pulses are spaced at least 18 ms apart. That keeps momentum scrolling quiet.

## Beat detection

System audio comes from a Core Audio process tap (`CATapDescription`, macOS 14.2+), which is why the permission is called *System Audio Recording*. The detector splits the signal into two bands, below 150 Hz for kicks and bass and above 2 kHz for snares and hats. In 5.3 ms steps it looks for a rise in energy over the previous 25 ms, against an adaptive threshold: median plus k × spread over the last 1.5 s.

Checked against a beat whose MIDI we had:

| Drum | Found | Timing |
|---|---|---|
| Claps | 24 of 24 | ±2 ms |
| Hats | 77 % | ±8 ms |
| Kicks | 78 % | about 33 ms after the note starts |

The kick figure is the sub-bass building up, not the detector being slow: changing the window from 6 to 25 ms didn't move it. The pulse is scheduled for when the sound actually leaves the speakers, using the output device's reported latency, with at least 160 ms for Bluetooth. `Thrum --analyze file.wav` runs the detector on a file without touching the motor.

## The trackpad speaker

Every 8 ms Thrum takes the newest 2048 samples, runs an FFT and picks up to five peaks between 125 Hz and 4 kHz. Tones are biased towards 250 Hz–2.5 kHz, where melodies and voices live, and towards notes that were already playing, so they don't flicker. Each peak becomes one tone that lasts a whole number of periods and never longer than the 8 ms frame.

A frame call blocks for about 3.6 ms, so 125 frames per second leave room to spare. Locally, 1801 frames in a row went out with no errors.

The sum of tone amplitudes is capped at 0.29, the strongest tone in the factory table. The result is honestly not good: you hear that music is playing and feel the rhythm, but in a full mix the song is hard to recognise. Ten tones (possible by sending the report directly, which Thrum doesn't do) made it worse, not better.

The open question is the motor's health: the factory waveforms are clicks of a few milliseconds, and this mode keeps it busy without a pause. Hence the warning, the volume limit and the five-minute auto-off.
