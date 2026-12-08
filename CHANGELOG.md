# Changelog

## 1.1.2 (8 December 2026)

- Finishes the 1.1.1 fix. Uncork runs a game it has no name for yet from Steam's own loader, and 1.1.1 looked at the loader's name before the game's .exe, so such a game and Steam still shared one identity. Now the Windows .exe comes first and the loader's name only when there is no .exe. A Steam entry remembered in 1.1.1 is forgotten.
- `Thrum --zone-apps` lists how ⌃⌥G would remember each running program and says if two programs would share one key.

## 1.1.1 (8 December 2026)

- Game zones tell programs run by Wine apart. Wine gives Steam, its helpers and games without their own bundle the same identity, so in 1.1.0 ⌃⌥G in one of them remembered all of them, and the zones came on (holding the pointer) in Steam too. Now Thrum goes by the program's own name: the game's bundle, the loader copied under the game's name, or the Windows .exe it runs. If a program gives none of these, ⌃⌥G knocks and remembers nothing. A game remembered that way in 1.1.0 is forgotten; press ⌃⌥G in it once more.

## 1.1.0 (8 December 2026)

- Sand under your finger: the pointer texture now has fine sand, coarse sand and ripples. Grains come faster as you move faster and get coarser when you press harder than usual. A light touch keeps the normal grain. After ten minutes of sand within half an hour the grains come half as often, to spare the motor. Off by default.
- Press travel: on a slow press you feel light steps on the way to the click, and on to the deep click once Thrum has learned where it is (press through to the second click on the panel two or three times). Quick ordinary clicks stay as they are. It's only feel: macOS does nothing different. Off by default.
- Game zones: the trackpad as a controller. Gas and brake by how hard you press, steering by sliding (with a click at straight ahead and a knock at full lock), a camera that moves like a mouse or a stick, keys and clicks. Sets for racing, shooters, action games and platformers, and an editor that shows your fingers and their force live. ⌃⌥G in a game turns the zones on there. Needs Accessibility.
- Thrum's own effects stay quiet while the zones are on.

## 1.0.3 (8 December 2026)

- The ticks really stop at the end of a page now, in chat apps, Chrome and apps built on Electron too. Thrum reads where the content under the pointer ends before the first tick, so pushing at a page that is already at its end is quiet from the start, with one knock. In 1.0.1 and 1.0.2 it only watched whether the page moved, and those apps report that late: a flick was over before Thrum could decide, and the ticks went on.
- The motion check got better too: it keeps watching through the glide after a flick and carries over from one flick to the next, and it checks the structure's answer. Scrolling back the other way ticks again at once, and the end of one page no longer mutes the start of a scroll somewhere else.
- Known limit: while a chat is still writing its reply, the page itself moves, so pushing at its bottom keeps ticking until the reply is done.
- Long scroll gestures leave one line in ~/Library/Logs/Thrum.log saying which app was under the pointer and what the page-end check decided.

## 1.0.2 (8 December 2026)

- Back to the 1.0 look: the panel under the menu bar icon and the welcome window in light and dark, as before. The black windows from 1.0.1 are gone.
- The page-end and desktop fixes from 1.0.1 stay. "Quiet at the end of the page" is a checkbox under Scroll in the panel.

## 1.0.1 (8 December 2026)

- Scrolling knows where the page ends. The ticks stop there and you feel one knock instead of ticking on into nothing. This needs Accessibility access, which Thrum now asks for once; without it scrolling ticks as before.
- A swipe toward a desktop that doesn't exist knocks instead of thumping. Swipes switched off in Trackpad settings, and three-finger swipes while three-finger drag is on, stay silent.
- The menu bar icon opens a plain macOS menu with the switches; everything else moved to a Settings window (⌘,).
- New look for the settings and welcome windows: black, Didot, no colour except the green and red status dots.

## 1.0.0 (7 December 2026)

First public release.

- Haptic ticks for scrolling, detents for pinch and rotate, a thump for three- and four-finger swipes, a knock at screen edges.
- Feel buttons (Accessibility) and a ribbed pointer, both off by default.
- Beat haptics from the Mac's own audio, timed for the output delay.
- Experiment: the trackpad as a speaker, behind a warning, quiet, with a five-minute auto-off.
- English and Russian, light and dark, welcome window, a daily update check against GitHub that can be switched off.
