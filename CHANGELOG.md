# Changelog

## 1.2.0 — 2026-12-24

- **Updates**: the app checks GitHub for a new version, notifies you with what changed, and updates itself when you
  click **Update Now**. Also in the menu: **Check for Updates…**
- **Windows version (beta)** for Windows 10 and 11, not yet tested on real monitors, with the same features: on/off, Hand Off, brightness and volume, scenes,
  your own shortcuts, links and command line, window restore, and updates.
- The About window links to [github.com/princenrvl](https://github.com/princenrvl).
- AirPlay screens are no longer listed in the Mac menu. Any already saved are removed on launch, with their shortcuts.
- A monitor sent to the other computer by Hand Off is remembered when the app restarts, so its input is still switched back.

## 1.1.1 — 2026-12-10

- Fixed blank rows with their own shortcuts appearing in the menu: nameless placeholder screens from macOS are
  now ignored, and any already saved are removed on launch.
- Fixed the last-screen safety check counting those placeholders as real screens.
- Closing Settings now frees its window, and the monitor list is saved only when it changes.

## 1.1.0 — 2026-12-07

- **Hand Off**: switch a monitor to the other computer's input over DDC/CI and hand it off in one step;
  switching back is attempted when it returns.
- **Brightness and volume** of external monitors over DDC/CI: menu sliders, mute, and shortcuts that follow
  the monitor under the pointer.
- **Scenes**: set power and brightness for several monitors at once.
- **Custom shortcuts** for every action, recorded in the new Settings window.
- **Automation**: `nrvl-display://` links and a command line for Shortcuts, Raycast, Alfred and scripts.
- **Window restore** (optional): windows move back when their monitor returns.
- Settings window (⌘,) with General, Monitors, Shortcuts and Scenes tabs.

## 1.0.0 — 2026-12-07

First release.

- Menu bar list of external monitors; click one to hand it off or bring it back.
- Global shortcuts ⌃⌥⌘1–9, shown in the menu.
- On-screen badge on every switch, announced to VoiceOver.
- Menu bar icon shows when a monitor is handed off.
- Turn All Monitors On, Launch at Login.
- Refuses to detach the last screen that's on; every monitor returns at logout or restart.
- Universal app (Apple silicon + Intel), drag-to-install DMG.
