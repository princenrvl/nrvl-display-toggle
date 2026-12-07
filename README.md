<p align="center">
  <img src="docs/screenshots/icon.png" width="128" alt="NRVL Display Toggle icon">
</p>

<h1 align="center">NRVL Display Toggle</h1>

<p align="center">
  <b>Hand a monitor to your other computer with one keystroke, and take it back with the next.</b><br>
  A tiny, open-source macOS menu bar app for multi-monitor desks with a KVM.
</p>

<p align="center">
  <a href="https://github.com/princenrvl/nrvl-display-toggle/releases/latest"><img alt="Download" src="https://img.shields.io/github/v/release/princenrvl/nrvl-display-toggle?label=download&color=33c7b8"></a>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-111111">
  <img alt="Apple silicon and Intel" src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-111111">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-33c7b8"></a>
</p>

<p align="center">
  <img src="docs/screenshots/menu.png" width="420" alt="The menu: each monitor with a checkmark when it is on and its keyboard shortcut">
  &nbsp;
  <img src="docs/screenshots/hud.png" width="220" alt="The on-screen badge: DELL U2723QE, handed off">
</p>

---

## Why

Monitors like the Dell U2723QE and BenQ PD2730S have a built-in KVM: one keyboard, mouse and screen shared
between two computers. But macOS keeps drawing on a monitor even after you switch it to the other machine, so
your windows, Dock and cursor get stranded on a screen you can no longer see.

**NRVL Display Toggle detaches the monitor from macOS without turning it off.** Your windows slide over to
the screens you're still using, the monitor stays powered for the KVM, and one more press brings everything back.

## Features

- **One-click toggle** for each external monitor, right from the menu bar. A checkmark shows which ones are on.
- **Global keyboard shortcuts**: <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>1</kbd> … <kbd>9</kbd>, numbered in
  the menu and stable across reboots. No Accessibility permission needed.
- **On-screen badge** confirms every switch, like the macOS volume badge, and is announced to VoiceOver.
- **Live menu bar icon**: two screens when everything is on, one while a monitor is handed off.
- **Turn All Monitors On** when you're back at the Mac.
- **Can't lock you out**: it refuses to detach your last screen that's still on, and every monitor
  comes back on its own when you log out or restart.
- **Launch at Login**, native and tiny: a single universal binary (about 500 KB), no Dock icon, no
  background services, no network access, no analytics.

<p align="center">
  <img src="docs/screenshots/menu-handed-off.png" width="420" alt="The menu with the Dell handed off: no checkmark, single-screen icon">
</p>

## Install

1. Download **`NRVL-Display-Toggle-1.0.0.dmg`** from the [latest release](https://github.com/princenrvl/nrvl-display-toggle/releases/latest).
2. Open it and drag the app onto **Applications**.

   <img src="docs/screenshots/installer.png" width="560" alt="The installer window: drag the app onto Applications">

3. Open **NRVL Display Toggle** from Applications. Its icon appears in the menu bar.

> [!NOTE]
> The app isn't notarized by Apple yet, so the first launch is blocked. Open it once, then go to
> **System Settings › Privacy & Security** and click **Open Anyway**. If macOS says the app "is damaged",
> that's the same check. Clear it once with:
>
> ```bash
> xattr -dr com.apple.quarantine "/Applications/NRVL Display Toggle.app"
> ```

## Use

| Do this | To |
|---|---|
| Click a monitor in the menu | Hand it off or bring it back |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd> + its number | Same, from any app |
| **Turn All Monitors On** | Bring every monitor back at once |
| **Launch at Login** | Start with your Mac |

A typical switch: press the shortcut (the monitor goes dark for the Mac and your windows move over), then
press the monitor's KVM button to show your other computer. Coming back is the same in reverse.

## How it works

macOS can detach a display without the monitor or cable going away, which is the same thing it does when
you close a laptop lid. There's no public API for it, so the app uses the CoreGraphics call macOS uses
internally (`CGSConfigureDisplayEnabled`), applied **for the current session only**. Nothing is stored in
your display preferences, so logging out or restarting always restores every monitor.

The whole app is one Swift file, [`Sources/DisplayToggle.swift`](Sources/DisplayToggle.swift), built on AppKit with no
third-party dependencies.

## Build from source

Needs Xcode or its Command Line Tools (Swift 5.9+), on macOS 14 or later.

```bash
git clone https://github.com/princenrvl/nrvl-display-toggle.git
```

```bash
cd nrvl-display-toggle && ./scripts/build.sh --install
```

| Script | Does |
|---|---|
| `scripts/build.sh` | Builds a universal `build/NRVL Display Toggle.app`, runs the self-test, and signs it (`--install` also copies it to `~/Applications` and launches it) |
| `scripts/make-dmg.sh` | Packs the built app into `dist/NRVL-Display-Toggle-<version>.dmg` with its SHA-256 checksum |
| `scripts/art.swift` | Draws the app icon and the installer background |

To sign for distribution, set `SIGN_IDENTITY="Developer ID Application: …"` before running `build.sh`.

## Status

> [!IMPORTANT]
> **Not notarized yet.** The app is signed only ad-hoc, not with an Apple Developer ID, and Apple hasn't notarized
> it. That's why macOS blocks the first launch (see [Install](#install)). A Developer ID signed and notarized build
> is planned. Until then you can check the download against the SHA-256 checksum on the release page, or
> [build it yourself](#build-from-source).

**Tested on:** a MacBook Pro (Apple M1 Pro) with the lid closed, running macOS 27, with two monitors: a
**BenQ PD2730S** and a **Dell U2723QE**. Other monitors, more than two monitors, Intel Macs and older macOS
versions should work but haven't been tried. If you try one, please open an issue and say whether it worked.

## Limits

- Shortcuts are fixed at <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd> + number. If another app already owns a
  combination, that shortcut won't work but the menu item still does.
- The built-in MacBook screen isn't listed. With the lid closed it can't be turned on anyway.
- It relies on a private macOS call. A future macOS update could change it. If that happens the app shows an
  error, and nothing else breaks.

## Contributing

Issues and pull requests are welcome. Please keep it small: one file, no dependencies, and run
`./scripts/build.sh` (it runs the self-test) before opening a pull request.

## License

Open source under the [MIT License](LICENSE).

<p align="center">
  <img src="docs/screenshots/about.png" width="300" alt="About window: NRVL Display Toggle 1.0.0, an NRVL Apps product, created by NRVL in NRVL Labs">
</p>

<p align="center"><sub><b>NRVL Apps</b> · Created by NRVL in NRVL Labs</sub></p>
