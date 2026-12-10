<p align="center"><img src="docs/media/hero-en.jpg" alt="Thrum: haptic feedback for your Mac's trackpad" width="100%"></p>

# Thrum

**Feel your Mac.**

There is a motor under your MacBook's trackpad. It fakes the click you feel when you press, and that's about all it does all day. Thrum gives it more work: a tick as you scroll, a detent as you pinch, a thump when a desktop swipe lands, a knock when the pointer hits the edge of the screen and, if you ask for it, the beat of whatever your Mac is playing.

**[Download Thrum](https://github.com/aonetimeusername/thrum/releases/latest/download/Thrum.dmg)** · macOS 14.2 or later · a Force Touch trackpad · free, MIT · [Читать по-русски](README.ru.md)

<p align="center"><img src="docs/media/feel-en.gif" alt="Thrum: a tick as you scroll, a detent as you pinch, a thump on a swipe, a knock at the screen edge, the beat under your finger" width="100%"></p>

## What you feel

| Effect | What happens |
|---|---|
| **Scroll** | A fine tick every 50 points of scrolling, like a wheel with notches. The spacing is adjustable. When the page can't go any further, the ticks stop and you feel one knock, the way a wheel hits its end (in Chrome and Electron apps about a second later, because they report the page's position late). Momentum scrolling goes quiet once your finger leaves the glass. |
| **Two-finger tap** | One light pulse when you lift after a short, stationary two-finger tap. Off by default. |
| **Pinch & rotate** | A detent every 12 % of zoom and every 15° of rotation. Thrum reads the raw finger positions, so it works in any app. |
| **Swipes** | One thump once a three- or four-finger swipe has travelled about 22 mm, roughly where macOS switches desktops or opens Mission Control. On the last desktop you get a knock instead, because there is nowhere to go. Swipes you have switched off in Trackpad settings stay silent. |
| **Screen edges** | A knock when the pointer runs into an edge that has no other display behind it, and a heavier one in the corners. |
| **Feel buttons** | A tap when the pointer slides onto a button, link, menu item or Dock icon. Off by default, needs Accessibility access. |
| **Pointer texture** | Fine sand under your finger while the pointer moves: grains come faster as you move faster and get coarser when you press harder. Coarse sand and ripples are there too. Off by default. |
| **Press travel** | Press slowly and you feel one or two light steps on the way to the click, and more on the way to the deep click, like a key with travel. It changes nothing in macOS, it's only feel. Off by default. |
| **Beat haptics** | Thrum listens to what the Mac plays, finds the kick drum and the snare, and pulses under your finger on the beat. It allows for the output's delay, including a rough guess for Bluetooth headphones that you can fine-tune. Off by default, needs System Audio Recording. |

Every effect has its own switch and strength. When no finger is on the trackpad Thrum stays still, because then you would only hear the motor tick instead of feeling it.

The sand keeps the motor busy for as long as the pointer moves, and nobody knows what hours of that do to it. So after ten minutes of sand within half an hour, the grains come half as often until the motor has had a rest.

## Game zones

The trackpad can also be a controller. Split it into sections and give each one a job: gas and brake that go deeper the harder you press, steering by sliding a finger, a camera, keys, clicks. Ready-made sets cover racing, shooters, action games and platformers, and you can change any section in a window that shows your fingers and how hard they press, live.

- The zones only work while a game you picked is in front. In the game, press **⌃⌥G** and Thrum remembers it; press it again to forget it. Switch away from the game and the zones let go of every key at once.
- Games under Wine all share one identity, so Thrum goes by the game's own name: its bundle in Uncork, else the Windows .exe it runs, else the loader copied under the game's name. Steam stays a separate program, even for a game that runs from Steam's own loader. If a program gives none of these, ⌃⌥G knocks and remembers nothing.
- Steering clicks as it passes straight ahead and knocks at full lock, so you don't need to look at the trackpad. Pressing the gas hums.
- macOS has no virtual gamepad an app like this can use, so the zones press keys and move the mouse. Keys are either down or up, so half the gas means W held half the time in quick bursts. Some games smooth that out, some don't. For smooth steering, switch the zone to the mouse and turn on mouse steering in the game.
- Needs Accessibility access, to press keys and to hold the pointer still while your fingers are on the zones.

<p align="center"><img src="docs/media/zones-en.png" width="722" alt="The game zones editor: a trackpad split into steering, brake and gas"></p>

<p align="center">
  <img src="docs/media/panel-en-dark.png" width="368" alt="The Thrum panel in the menu bar">
  &nbsp;
  <img src="docs/media/welcome-en-light.png" width="420" alt="The welcome window">
</p>

## Install

1. [Download Thrum.dmg](https://github.com/aonetimeusername/thrum/releases/latest/download/Thrum.dmg), open it and drag Thrum into Applications.
2. Open Thrum. The welcome window shows once; after that Thrum lives in the menu bar under a hand icon.
3. Rest a finger on the trackpad and press **Feel it**.

The app is signed with a Developer ID and notarized by Apple. Thrum asks for two permissions, each once, and works without them, only with less:

- **Accessibility**, to tell where a page ends, for *Feel buttons* and for game zones: Thrum asks the app under the pointer what kind of element is there and whether it moved when you scrolled, and game zones press keys with it. Without it, scrolling ticks all the way, end of page or not, and game zones do nothing.
- **System Audio Recording**, for *Beat haptics* and the speaker experiment: the sound is analysed in memory and never written anywhere.

## The experiment: a trackpad that plays music

Under **Experiments** there is a switch that turns the trackpad into a small speaker. In *Melody* mode Thrum follows the lead line of the song (a voice or a lead instrument) and plays it as one clear tone, like an old phone ringtone, with a soft pulse on every kick drum. *Whole mix* sends the five loudest frequencies of everything instead. Be warned that it's a toy. You can hear that music is playing and feel its rhythm, but in a full mix you will rarely recognise the song.

Before you try it, know that in this mode the motor works without a single break, and nobody, including us, knows what that does to it over months. So the mode is quiet by default, keeps its tones below the strongest tone in Apple's own waveform table and its beat pulses within the strength of a normal click, asks you to confirm the first time and switches itself off after five minutes. Use it to show friends, not as your speaker.

## Does it work on my Mac?

You need a trackpad with Force Click: a MacBook Pro from 2015 on, a MacBook Air from 2018 on, the 12-inch MacBook, or a Magic Trackpad 2 or later.

What we actually tested: a 14-inch MacBook Pro with M3 Pro and its built-in trackpad, on macOS 27.0.1. The download is a universal app and starts on Intel Macs, but we haven't tried one, or a Magic Trackpad. If something doesn't work, open an issue and paste what this prints:

```
/Applications/Thrum.app/Contents/MacOS/Thrum --probe
```

Thrum talks to the motor through Apple's private MultitouchSupport framework. That's the only way to do it, and the reason Thrum can't be in the App Store. It also means a macOS update can break it. If that happens, we'll try to fix it, without promising a date.

## Privacy

Thrum sends nothing anywhere except one request a day to GitHub to see whether a newer release exists. You can switch that off in the gear menu. No analytics, no account.

## How it works

The short version: the actuate call has a float that everyone passes as 0, and it turns out to be an intensity. The motor also accepts custom waveforms, a Gaussian pulse plus up to five tones, which is where the quiet ticks, the bass hit and the speaker come from. Gestures are read from the raw 96-byte finger records the trackpad reports, and swipes are cross-checked with what macOS itself is doing, so a resting thumb doesn't fire them.

The long version, with the parameters, limits and numbers we measured: [docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md).

## Build it yourself

```
git clone https://github.com/aonetimeusername/thrum
cd thrum
tools/build.sh --check
```

That builds `build/Thrum.app` for your Mac and runs the self-test (gestures, screen edges, the beat detector, waveforms). There is no Xcode project; the scripts call `swiftc` directly. We build with Xcode 27.1. More in [CONTRIBUTING.md](CONTRIBUTING.md).

## Thanks

[HapticKey](https://github.com/niw/HapticKey) showed years ago that the trackpad motor can be driven from an app, and [mactic](https://github.com/MatMercer/mactic) catalogued which waveform IDs exist. Thrum stands on both.

## License

MIT, see [LICENSE](LICENSE). Made by [NAZAROFF.STUDIO](https://nazaroff.studio). We also make [Uncork](https://uncorkmac.com/?src=thrum-github), a free app that runs Windows games from your Steam library on Apple Silicon Macs.
