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

## Force

On a Force Touch trackpad the same record carries the force on the glass as a float at +52, in the driver's own units. No permission is needed to read it. On the 14-inch MacBook Pro we measured with the click set to Medium: a finger lying still presses up to about 90, the click fires at about 120 and lets go at about 70, and the deep click fires at about 330. The force a deep press reaches before macOS reports the second stage depends on how fast you press (we saw 330, 373 and 549 on the same Mac), so Thrum keeps the lowest of the last few.

macOS doesn't tell a background app about the click stages: a global event monitor gets no pressure events at all. So Thrum learns the first click from this Mac's own clicks (the 10th percentile of the force at the last 15 presses) and the deep click only from presses on its own panel, where macOS does send the stages. `Thrum --pressure-probe` records a session of presses, and `Thrum --pressure-replay` plays it back through the press-travel logic.

Press travel plays a step only on a deliberate, slow press: the force has to rise slower than about 700 units a second, stay put for 40 ms, and the finger has to stand still. An ordinary click goes from a light touch to the click in 40–100 ms and passes every step without a sound.

## Sand

The grains are Poisson-timed: their rate is the density (grains per mm) times the finger's speed, capped at 300 a second. A separate thread keeps one actuator handle open and sends a frame every 8 ms. Each frame holds a few short low tones (fine sand, 100–160 Hz, amplitude 0.135–0.215) or a base pulse at the driver's floor of 14 (coarse sand). Tones softer than about 0.1 were sent without a single error and still couldn't be felt, which is where those numbers come from. Pulses from the other effects go out on the same thread and win over grains, followed by 24 ms of quiet.

Pressing harder than your usual pointing force (learned over a few seconds) makes the grain coarser, up to 2.5 times. A lighter touch leaves it as it is. After 600 seconds of sand within the last 1800, the rate halves until the window clears.

## Game zones

Each finger belongs to the zone it landed in until it lifts. Force becomes travel: 0 at 0.6 of the click force (a resting thumb), 1 at the deep click, which is capped at 2.8 times the click because a hard press overshoots. A pedal maps its start..full share of that travel to 0…1.

macOS gives apps no virtual gamepad: the CoreHID virtual device needs an entitlement Apple grants on request. So the zones post CGEvents. A pedal's level becomes how long its key is held: a sigma-delta modulator keeps the average equal to the level and never switches faster than 18 ms, so no press falls between two frames of a 60 Hz game. Mouse steering keeps the mouse where the finger is relative to straight ahead and brings it back when the finger lifts. While the zones are on, an event tap holds the real pointer still as long as a finger is on the glass. Thrum marks its own events so the tap lets them through, and a button that went down before the hold always gets its up.

## Everything else

- **Scroll and edges** come from ordinary `NSEvent` global monitors for scroll and mouse-move events, which need no permission.
- **The end of a page.** A scroll event says how far your fingers moved, not whether the page did, and plenty of pages keep sending events after they stop. Thrum answers it in two ways, both through the Accessibility API and off the main thread.

  The first reads the page's structure. Where the pointer rests, it looks for the pane that scrolls: an AppKit or WebKit scroll area tells it with its scroll bar (0 at the top, 1 at the bottom). In Chrome and Electron apps there is no scroll bar to ask, so Thrum walks up from the element under the pointer to the first tall element that fills its parent, the way a scrolled list's box fills its scroller, and checks whether its last piece of content stops short of its bottom edge. Hairlines (the sentinels lists use to load more) and overlays wider than the pane don't count; content running past the edge or clipped at it means "more below"; something without a place means "can't tell". A chat leaves room under its last message for the message box, so the bottom is where that gap is as large as Thrum has seen it in that pane. This read takes about 25 ms in an Electron chat app, so Thrum does it while the page rests after a gesture and holds ticks for up to 60 ms at the start of the next one while it reads again. If you push toward an end the page is already at, it is quiet from the first event and knocks once.

  The second watches motion, for pages whose structure can't tell. At most about 16 times a second it notes where the element under the pointer and one a third of a window further along are, and compares how far they moved with how far you scrolled. If they followed at least 40 % of the way, the page is moving; rubber-banding moves them much less and counts as stuck. Safari and AppKit apps report positions at once, but Chrome and Electron apps refresh them in batches, every 0.2–0.36 s while you scroll, so Thrum waits that out before it calls a page stuck: 0.15 s in an area that has followed at once three times, otherwise twice the worst lag it has seen there, at least 0.8 s. It keeps looking through the glide after a flick, and the wait carries over from one flick to the next while nothing moves; only time spent pushing counts. Elements as tall as the window are skipped: they are the scroller, not its content.

  The two check each other. If the structure says "end" and the page moves with the fingers anyway, the page wins for the rest of the gesture. If the page has just arrived at its end, the late batch that shows it also shows the last stretch of movement before it, and that doesn't restart the ticks. Pushing about 12 pt back the other way drops "stuck" at once, and a gesture anywhere else starts from "don't know", so the end of one page never mutes another. While a chat is still writing its reply, the page really does move, so it ticks until the reply is done.

  1.0.1 and 1.0.2 had only the motion check, looked only while the fingers were down and started over with every flick. A flick is over in a fifth of a second, so in Chrome and Electron apps nothing was ever decided, and a chat that opens at its bottom never moved at all. Pushing down there ticked forever. 1.0.3 fixed that. Without Accessibility access the answer is "don't know", and scrolling ticks as before. `Thrum --scroll-probe ends` reads the structure under the pointer; `--scroll-probe` tries the motion check without scrolling; `--scroll-probe real` with `THRUM_SCROLL_STYLE=trackpad` or `flick` scrolls for real and back. `defaults write studio.nazaroff.thrum scrollDebug -bool YES` writes every look to the log.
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
