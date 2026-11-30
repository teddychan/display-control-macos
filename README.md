# Display Control

A Dragon App menu bar app for macOS that turns an external display (such as the Apple Studio Display) dark when nobody is at the Mac, without display sleep, so screen sharing and screen control keep working. Any local key press or trackpad touch lights it again.

Status: in development. This version is the app shell: menu, Settings, launch at login and eight languages. It doesn't change any display yet.

## Build

Requires macOS 26 and Swift 6.1 (Xcode 26).

```bash
swift build
swift test
./scripts/run.sh   # installs and launches "Display Control Debug"
```

See `AGENTS.md` for the Debug build identity and the display rules.

## Crash recovery

**Launch at login** also enables crash recovery. With the setting on and the background item allowed in macOS System Settings, Display Control reopens after a crash or force quit and restores the display's saved brightness and auto-brightness. Using **Quit** leaves it closed until you open it again or next log in. Turn off **Launch at login** to disable both automatic behaviors.

## License

MIT, see LICENSE.
