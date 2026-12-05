<p align="center">
  <img src="assets/Assets.xcassets/AppIcon.appiconset/AppIcon-mac-256.png" width="128" height="128" alt="FnLock logo">
</p>

<h1 align="center">FnLock</h1>

<p align="center">
  Turn Caps Lock into an Fn Lock toggle on macOS — with a working Caps Lock LED.
</p>

**FnLock** is a lightweight macOS menu bar utility that turns **Caps Lock** into an **Fn Lock** toggle, switching the top row between media/hardware controls and standard F1–F12 keys while lighting up the physical Caps Lock LED.

## How it works

- **Suppresses Caps Lock cleanly:** Maps Caps Lock (`0x700000039`) to No Action (`0x0`) via `UserKeyMapping` while running (preserving any other custom key mappings and restoring Caps Lock on quit), so pressing Caps Lock never toggles uppercase or pops up the macOS Caps Lock HUD.
- **Toggles F1–F12 mode:** Updates `HIDFKeyMode` via macOS’s `IOHIDEventSystemClient` and syncs `com.apple.keyboard.fnState` so System Settings stays up to date.
- **Drives the Caps Lock LED:** Uses `IOHIDKeyboardFilter`’s `HIDCapsLockLED` (`On` / `Off`) service property on built-in and external keyboards without polling or device-seizing, restoring `Auto` on quit.
- **Open at Login & Auto-Updates:** Supports macOS Login Items via `SMAppService` and checks GitHub Releases automatically via `AppUpdater`.

## Setup

1. Download the latest release from [Releases](https://github.com/vecmezoni/fnlock/releases) (requires macOS 14 or later) and drag **FnLock** to **Applications**.
2. Launch **FnLock**, click **Grant Input Monitoring…** in the menu bar, and enable it in **System Settings ▸ Privacy & Security ▸ Input Monitoring**.
3. Press **Caps Lock** to toggle between media keys (LED off) and standard F1–F12 keys (LED on).

## Building locally

```bash
# Run unit tests
swift test

# Generate FnLock.xcodeproj and build the app bundle
xcodegen generate
xcodebuild -project FnLock.xcodeproj -scheme FnLock -configuration Debug build
```

## License

MIT — see [LICENSE](LICENSE).
