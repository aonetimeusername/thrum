# Changelog

## 1.1.4 (12 December 2026)

- Thrum now picks up a Magic Trackpad switched on or reconnected after it started, within a couple of seconds. It used to look for trackpads only at launch and after sleep, so until the next sleep it didn't notice touches on such a trackpad. If no trackpad was there at launch, the panel said it found no Force Touch trackpad until you restarted Thrum. A trackpad that doesn't start the moment it turns up gets two more tries within about ten seconds. `Thrum --trackpads [seconds]` lists the trackpads Thrum sees and, given seconds, keeps watching them that long.
- Going straight from one remembered game to another now lets go of everything the zones held in the first one.
- Wine games remembered in 1.1.1 switch the zones on again. Since 1.1.2 Thrum knows such a game by its .exe, so the 1.1.1 entry matched nothing. Now it matches again for a game started from its own loader copy, and ⌃⌥G forgets the game whichever way it was remembered.
- The zones editor takes Shift, Control, Option and Command as a zone's key, left and right apart.
- In the zones editor, picking another section while a key field waits for a key now ends the wait, so the key no longer lands in the section that was open before.
- Sand comes back when the pointer leaves a screen edge while your finger keeps moving. Before, it stayed quiet until the finger stopped or lifted.
- After ten minutes of sand within half an hour, the motor now gets half as many pulses as well as half the grains. Before, the pulses dropped by only a quarter to two fifths, least of all on fast moves.
- Press travel: on a slow press, a step reached while the one before it was still being confirmed is no longer lost. On a quick deep press, no step plays after the deep click's thud, and steps still waiting don't play once press travel is switched off.
- If beat haptics can't start, a settings change tries again only after 10 seconds, and switching them off and on tries at once. Before, every settings change tried again. If the trackpad speaker can't start, its switch turns off and the reason stays below it.
- Updates: an update found once stays in the panel after a failed check and after a restart. Thrum checks once a day while it runs, even on a Mac that never sleeps, and retries about an hour after a failed check. After waking it waits 30 seconds for the network. The answer to Check for updates now stays for a minute.
- Without Accessibility, scrolling no longer checks with macOS on every scroll step, only every two seconds. Switched off, Thrum no longer looks at the page or the button under the pointer.
- `Thrum --zone-apps` compares the whole .exe path. It no longer misses two games that share an .exe name, or flags one game started from two loader copies.

## 1.1.3 (10 December 2026)

- No more crash on a Mac without a Force Touch trackpad. Since 1.0 Thrum quit at launch there; now it starts and its panel says it found no Force Touch trackpad. The same crash could hit a desktop Mac whose Magic Trackpad wasn't connected yet when Thrum started or woke from sleep.
- The game zones editor shows your fingers and plays the steering's feel only while its window is in front. In 1.1.2 it kept going behind other apps and when minimized, so with the Racing set you felt the steering's knock when sliding a finger sideways on the top half of the trackpad, in any app and even with Thrum switched off.
- Turning the zones on no longer jerks a camera that moves like a mouse by everything your finger did there while the editor was open.
- A Key, Left click or Right click zone with Start at 0 % kept pressing and letting go by itself while the game was in front. These now start at 2 % at least, and a set saved with 0 % works as 2 %. Gas and brake can still start at 0 %.
- When the set holds the pointer still, a Light / deep click zone now presses the left button itself on the click. Before, only the deep click got through.
- Switching away from a game at the wrong moment could leave a key or mouse button held down. Now the zones finish the step they are in and then let go of everything.
- ⌃⌥G works with Caps Lock on, and holding it down no longer remembers and forgets the game over and over.
- With "Straight is: zone middle", the knock at full lock no longer goes missing after you switch away from the game and come back.
- While the game zones are on, Thrum stops learning how hard you click, so the zones' own clicks can't pull that lower.
- If you take Accessibility away while a page is at its end, the ticks come back within a couple of seconds instead of staying quiet until access returns.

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
