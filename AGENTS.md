# AGENTS.md

Display Control is a Dragon menu bar app for macOS (SwiftPM, DragonKit). It makes one external
display physically dark when nobody is at the Mac while macOS keeps seeing an awake display, and
lights it again on local input. Terms are defined in `GLOSSARY.md`.

## Identity

| | Release | Debug |
|---|---|---|
| Bundle id | `com.dragonapp.display-control` | `com.dragonapp.display-control.debug` |
| App, product and executable name | `Display Control` | `Display Control Debug` |
| Installed at | `/Applications/Display Control.app` | `/Applications/Display Control Debug.app` |

The bundle id follows the other Dragon apps' form, `com.dragonapp.<app-name>` in lowercase with
hyphens (`com.dragonapp.spectacle-2`, `com.dragonapp.clipmenu-2`). The Homebrew cask and the
appcast folder are named `display-control`.

Runtime code reads names, the bundle id and cleanup paths from the running bundle
(`AppIdentity`), never from release literals, so the Debug build never touches the release
copy's settings, login item or permissions.

## Commands

```bash
swift build                 # build
swift test                  # unit tests
./scripts/run.sh            # Debug build: build, stamp, install to /Applications, launch
./scripts/hardware-check.sh # darkens the real default display twice for ~3 s, checks the restore
python3 <dragon-kit>/Scripts/dragon-conformance.py --app . --kit <dragon-kit>
```

`scripts/run-debug.sh` runs the same script. The Debug build gets `DragonBuildChannel = Debug`,
the git commit count as its build number and the commit date, so About reads
`vX.Y.Z Debug (n) · <date> UTC`. `CFBundleShortVersionString` stays numeric. The Debug build never
starts the updater, and `run.sh` removes `SUFeedURL` from its plist.

## Project rules

- Follow DragonKit's `CONFORMANCE.md`. Menu lifecycle items come only from
  `DragonAppMenu.items` (Settings… appears once). Settings panes are in canon order.
  The recovery LaunchAgent handles launch at login under the scoped R7 exception.
- Every user-visible string ships in all eight languages: en, es, fr, ja, ko, ru, zh-Hans,
  zh-Hant.
- Bundle inputs (`Info.plist`, icon, entitlements) live in `App/`.
- No notifications and no analytics, ever.

## Display rules

Every change keeps these true.

1. Dark means: auto-brightness off, brightness 0 (DisplayServices), gamma table zeroed for true
   black, and kept zero while Dark. WindowServer puts a display's ColorSync table back about a
   quarter second after any app that set gamma quits, with no event, so `SystemDarkWatch` reads
   the table back every 0.25 s while Dark and writes zero again only when it isn't.
2. Never use macOS display sleep: no `pmset displaysleepnow`, no display sleep timeout. Display
   sleep locks the session and stops screen capture and automation.
3. Never disconnect the display, never change the main display or the display arrangement, and
   leave virtual displays alone.
4. Light restores exactly what was there, in this order: auto-brightness first, then brightness,
   then gamma. Restoring brightness before auto-brightness makes the panel recompute its level
   (seen in testing: 0.421 became 0.289).
5. Only real local input counts as activity: physical keyboard, trackpad and mouse through
   IOHIDManager. Injected input (CGEvent posts, automation) and Screen Sharing remote input never
   reset idle and never light the display. HIDIdleTime and CGEventSource idle counters are reset
   by synthetic events, so never use them.
6. The input monitor only learns that input happened and which class of device sent it. It never
   reads key usages, usage pages, key codes, element values or characters, never stores them, and
   never uses CGEventTap or NSEvent key monitors. The first-run screen promises "It never reads or
   keeps what you type"; that must stay true.

   Any PR that adds or changes code capable of reading keyboard input must put
   `Reads keyboard input: yes` at the top of its PR body. This includes `IOHIDManager` matching
   keyboard usages, `IOHIDValueGetIntegerValue` on keyboard elements, `CGEventTap`, `NSEvent` global
   key monitors, and similar APIs. Get approval from a security or code reviewer before merge.
   Never self-merge such a PR.

   Display Control holds Input Monitoring permission, and macOS retains it across rebuilds signed with the same identity, so the new code runs with that permission.
7. The app never swallows the waking key: it passes through, as it does when macOS wakes a
   display.
8. Quitting restores the display; after a crash the next launch restores it from saved pre-dark
   state.
9. Input Monitoring is the only permission. No Accessibility.
10. No BetterDisplay dependency. No notifications. No analytics.
11. Any test that darkens a real display restores it on every exit path (trap) and never keeps it
    dark for more than a few seconds without warning.
