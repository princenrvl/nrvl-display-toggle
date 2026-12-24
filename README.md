<p align="center">
  <img src="docs/screenshots/icon.png" width="128" alt="NRVL Display Toggle icon">
</p>

<h1 align="center">NRVL Display Toggle</h1>

<p align="center">
  <b>Hand a monitor to your other computer with one keystroke, and take it back with the next.</b><br>
  A tiny, open-source app for the Mac menu bar and the Windows tray, for multi-monitor desks with a KVM.
</p>

<p align="center">
  <a href="https://github.com/princenrvl/nrvl-display-toggle/releases/latest"><img alt="Download" src="https://img.shields.io/github/v/release/princenrvl/nrvl-display-toggle?label=download&color=33c7b8"></a>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-111111">
  <img alt="Windows 10 and 11" src="https://img.shields.io/badge/Windows-10%20%2F%2011-111111">
  <img alt="Apple silicon and Intel" src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-111111">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-33c7b8"></a>
</p>

<p align="center">
  <img src="docs/screenshots/menu.png" width="400" alt="The menu: each monitor with its shortcut, brightness and volume sliders for each monitor, Hand Off and Scenes submenus">
</p>
<p align="center">
  <img src="docs/screenshots/hud.png" width="200" alt="The on-screen badge: DELL U2723QE, handed off">
  &nbsp;
  <img src="docs/screenshots/hud-brightness.png" width="200" alt="The on-screen badge: BenQ PD2730S brightness with a level bar">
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
- **Hand Off**: one shortcut switches the monitor to your other computer's input *and* hands it off. No reaching
  for the monitor's buttons. Bringing it back switches the input back when the monitor allows it.
- **Brightness and volume from the keyboard**, sent to the monitor itself over DDC/CI (real backlight, not a
  dimming filter). Sliders in the menu, mute, and keys that follow the monitor under your pointer.
- **Scenes**: set several monitors in one go, for example "PC mode": hand off the Dell, dim the BenQ to 40%.
- **Your own shortcuts** for every action, recorded in Settings. Sensible defaults, no Accessibility permission needed.
- **Automation**: a `nrvl-display://` link and a command line for the Shortcuts app, Focus modes, Raycast, Alfred
  and scripts.
- **Windows go back where they were** when a monitor returns (optional; needs Accessibility permission).
- **On-screen badge** confirms every switch and level change, like the macOS volume badge, and is announced to
  VoiceOver.
- **Live menu bar icon**: two screens when everything is on, one while a monitor is handed off.
- **Turn All Monitors On** when you're back at the Mac.
- **Can't lock you out**: it refuses to detach your last screen that's still on, and every monitor
  comes back on its own when you log out or restart.
- **Updates itself**: a notification says when a new version is out and what changed. Click **Update Now** and the app
  downloads it, checks it, replaces itself and reopens.
- **Launch at Login**, native and tiny: a single universal binary (about 500 KB), no Dock icon, no
  background services, no analytics. The only thing it contacts is GitHub, to look for updates.


## Which version?

Two versions are available, and both stay downloadable:

| | **1.0.0 Simple** | **1.2.0 Advanced** (latest) |
|---|---|---|
| Turn monitors off for this Mac and back on | ✓ | ✓ |
| Shortcuts ⌃⌥⌘1–9, on-screen badge, Launch at Login | ✓ | ✓ |
| Hand Off: switch the monitor's input to the other computer | | ✓ |
| Brightness and volume from the keyboard and menu sliders | | ✓ |
| Scenes, your own shortcuts, Settings window | | ✓ |
| Links and command line for Shortcuts, Raycast, Alfred and scripts | | ✓ |
| Move windows back when a monitor returns | | ✓ |
| Talks to the monitor over the cable (DDC/CI) | Never | For brightness, volume and Hand Off |
| Tells you about new versions and updates itself | | ✓ |
| Windows 10 and 11 | | Beta |
| Works on Intel Macs | Fully | On/off and scenes only |
| Download | [1.0.0](https://github.com/princenrvl/nrvl-display-toggle/releases/tag/v1.0.0) | [1.2.0](https://github.com/princenrvl/nrvl-display-toggle/releases/tag/v1.2.0) |

**Pick Simple** if you only want to free a monitor for your KVM with a keystroke and never touch its
settings. It's the smallest, has the fewest moving parts, and works with any monitor.
**Pick Advanced** for everything else. If your monitor ignores DDC/CI, Advanced still does everything Simple
does.

The rest of this page describes Advanced.

## Install on a Mac

1. Download **`NRVL-Display-Toggle-1.2.0.dmg`** (or `1.0.0` for Simple) from [Releases](https://github.com/princenrvl/nrvl-display-toggle/releases).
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

## Install on Windows (beta)

Needs Windows 10 (version 1903 or later) or Windows 11. Nothing else to install.

1. Download **`NRVL-Display-Toggle-1.2.0.exe`** from [Releases](https://github.com/princenrvl/nrvl-display-toggle/releases).
2. Open it and choose **Yes** to install it for your user account. No administrator rights are needed. **No** runs it
   without installing.
3. Its icon appears near the clock. Windows may put it behind the **^** arrow; drag it out to keep it visible.

> [!NOTE]
> The app isn't code-signed yet, so Windows SmartScreen may warn about it. Choose **More info › Run anyway**.

Remove it any time in **Windows Settings › Apps › Installed apps**.

## Updates

The app looks for a new version when it starts and every 6 hours. When there is one, you get a notification with what
changed, and **Update to …** appears in the menu. Click either, then **Update Now**.

<p><img src="docs/screenshots/update.png" width="400" alt="The update window: the new version, what changed, and the Later and Update Now buttons"></p>

**Coming from 1.1.1 or older:** those versions can't update themselves, so download this one by hand once.

Every download is checked against the SHA-256 checksum GitHub publishes for the release before it replaces anything.

## Use

On Windows the default shortcuts use <kbd>Ctrl</kbd><kbd>Alt</kbd><kbd>Win</kbd> where the table says
<kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd>, and Hand Off is <kbd>Ctrl</kbd><kbd>Alt</kbd><kbd>Shift</kbd> + monitor number. Everything else on this page works the same way unless it says otherwise.

Default shortcuts (change any of them in **Settings › Shortcuts**):

| Shortcut | Does |
|---|---|
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd> + monitor number | Turn that monitor off for this Mac, or back on |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⇧</kbd><kbd>⌘</kbd> + monitor number | Hand it off: switch to the other computer's input, then let go |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>↑</kbd> / <kbd>↓</kbd> | Brightness of the monitor under the pointer |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>=</kbd> / <kbd>-</kbd> | Its speaker volume |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>0</kbd> | Mute or unmute it |

The menu also has brightness and volume sliders for each monitor, **Hand Off**, **Scenes**, **Turn All
Monitors On**, **Settings** and **Launch at Login**.

**Set up Hand Off once:** in **Settings › Monitors**, pick which input your other computer is plugged into.
The first time you hand off, the app also learns which input this Mac is on, so it can switch back.

**Scenes:** in **Settings › Scenes**, add a scene and choose for each monitor: leave it, on, off or hand off, plus an
optional brightness. Run it from the menu, a shortcut or a link.

<table>
  <tr>
    <td><img src="docs/screenshots/settings-shortcuts.png" alt="Settings, Shortcuts tab: every action with its recorded shortcut"></td>
    <td><img src="docs/screenshots/settings-scenes.png" alt="Settings, Scenes tab: PC mode hands off the Dell and sets the BenQ to 40%"></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/settings-monitors.png" alt="Settings, Monitors tab: which input the other computer is on, per monitor"></td>
    <td><img src="docs/screenshots/settings-general.png" alt="Settings, General tab: window restore and automation links"></td>
  </tr>
</table>

## Automation

Every action has a link, so the **Shortcuts** app (with **Open URLs**), Focus-mode automations, Raycast, Alfred
and scripts can drive it:

| Link | Does |
|---|---|
| `nrvl-display://toggle?monitor=dell` | Toggle a monitor (`on`, `off` and `handoff` work the same way) |
| `nrvl-display://brightness?monitor=benq&value=60` | Set brightness to 60% |
| `nrvl-display://volume?value=+10` | Raise the volume of the monitor under the pointer by 10% |
| `nrvl-display://mute?monitor=dell` | Mute or unmute |
| `nrvl-display://scene?name=PC%20mode` | Run a scene |
| `nrvl-display://all-on` | Bring every monitor back |

A monitor can be named by any unique part of its name. The same commands work from Terminal:

```bash
alias nrvl-display='"/Applications/NRVL Display Toggle.app/Contents/MacOS/DisplayToggle"'
```

```bash
nrvl-display brightness dell 70
```

Other examples: `nrvl-display toggle benq`, `nrvl-display volume -10`, `nrvl-display scene PC mode`.

On Windows, run the same commands with the app itself:

```bat
"%LOCALAPPDATA%\Programs\NRVL Display Toggle\NRVL Display Toggle.exe" brightness dell 70
```

## How it works

macOS can detach a display without the monitor or cable going away, which is the same thing it does when
you close a laptop lid. There's no public API for it, so the app uses the CoreGraphics call macOS uses
internally (`CGSConfigureDisplayEnabled`), applied **for the current session only**. Nothing is stored in
your display preferences, so logging out or restarting always restores every monitor.

Brightness, volume and input use **DDC/CI**, the standard way a computer changes a monitor's own settings over
the video cable. On Apple silicon the app sends these commands through macOS's private `IOAVService` calls.

On Windows the app uses only documented calls: `SetDisplayConfig` to detach and attach monitors, without saving the change,
so signing out or restarting restores every monitor; and the monitor configuration functions in `dxva2.dll` for DDC/CI.

The Mac app is a handful of Swift files in [`Sources/`](Sources), built with AppKit and SwiftUI. The Windows app is a handful
of C# files in [`windows/`](windows), built with Windows Forms on the .NET Framework that comes with Windows. Neither has
third-party dependencies.

## Build from source

The Mac app needs Xcode or its Command Line Tools (Swift 5.9+), on macOS 14 or later.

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
| `scripts/build-windows.sh` | Runs the Windows app's self-test and builds `dist/NRVL-Display-Toggle-<version>.exe`. Works on a Mac too; needs only the [.NET SDK 10](https://dotnet.microsoft.com) |
| `scripts/art.swift` | Draws the app icon and the installer background |

To sign for distribution, set `SIGN_IDENTITY="Developer ID Application: …"` before running `build.sh`.

## Status

> [!IMPORTANT]
> **Not notarized yet.** The app is signed only ad-hoc, not with an Apple Developer ID, and Apple hasn't notarized
> it. That's why macOS blocks the first launch (see [Install](#install)). A Developer ID signed and notarized build
> is planned. Until then you can check the download against the SHA-256 checksum on the release page, or
> [build it yourself](#build-from-source).

> [!WARNING]
> **The Windows app is a beta: it hasn't been tested on real monitors yet.** It was built on a Mac, where only its self-test
> can run. If a monitor doesn't come back, press <kbd>Win</kbd><kbd>P</kbd> and choose **Extend**, or sign out.

**Tested on:** a MacBook Pro (Apple M1 Pro) with the lid closed, running macOS 27, with two monitors: a
**BenQ PD2730S** and a **Dell U2723QE**. Other monitors, more than two monitors, Intel Macs and older macOS
versions should work but haven't been tried. If you try one, please open an issue and say whether it worked.

What was checked on that setup:

| Feature | Result |
|---|---|
| On/off, last-screen guard, menu, links, command line | Works on both monitors |
| Brightness | Works on both monitors |
| Volume | Works on the BenQ. The Dell has no built-in speakers and doesn't support mute |
| Scenes | Works (power and brightness) |
| Updating itself (1.2.0) | Works on the Mac: a test copy announced the new release, replaced itself and reopened |
| Hand Off input switching | **Not verified.** On the BenQ the input code of the second computer couldn't be found: it doesn't list its Thunderbolt and USB-C codes, and it kept reporting the Mac's input. If you get it working, please open an issue with your monitor and the code |
| Moving windows back | Not tried yet: it needs Accessibility permission granted by hand |

## Limits

- If another app already owns a shortcut, that shortcut won't work; pick another in Settings. The menu item
  still works.
- AirPlay screens aren't listed: they have no KVM or monitor controls. The last-screen check doesn't count them either.
- The built-in MacBook screen isn't listed. With the lid closed it can't be turned on anyway.
- **Brightness, volume and Hand Off need DDC/CI.** Some monitors ship with it turned off (on Dell monitors:
  **Menu › Others › DDC/CI › On**), and some docks and adapters block it. On/off works on any monitor.
- **On a Mac, DDC/CI needs Apple silicon.** On Intel Macs, on/off and scenes work, but brightness, volume and
  input switching don't.
- Switching the input back when a handed-off monitor returns only works if the monitor listens to the Mac while
  it shows another input. Many don't; then press the monitor's own input button.
- On a Mac, moving windows back needs Accessibility permission, which macOS ties to the exact app build. After updating
  the app you may have to allow it again.
- On Windows, plugging in a monitor or waking the PC can make Windows bring a detached monitor back by itself.
- The Mac app relies on private macOS calls. A future macOS update could change them. If that happens the app shows an
  error, and nothing else breaks.

## Contributing

Issues and pull requests are welcome. Please keep it small: no dependencies, and run
`./scripts/build.sh` (it runs the self-test) before opening a pull request.

## License

Open source under the [MIT License](LICENSE).

<p align="center">
  <img src="docs/screenshots/about.png" width="300" alt="About window: NRVL Display Toggle 1.0.0, an NRVL Apps product, created by NRVL in NRVL Labs">
</p>

<p align="center"><sub><b>NRVL Apps</b> · Created by NRVL in NRVL Labs</sub></p>
