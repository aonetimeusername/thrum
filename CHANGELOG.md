# Changelog

## 1.0.3 (8 December 2026)

- Scrolling down in a chat that already sits at its bottom (Claude and other chat apps) ticked on forever, because Thrum only went quiet on pages it had seen move first. Now it stops there too, about a second after you start pushing, and knocks once. Over a canvas or a big editor pane it keeps ticking as before.
- Long scroll gestures leave one line in ~/Library/Logs/Thrum.log saying which app was under the pointer and what the page-end check decided, so "it keeps ticking" can be traced.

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
