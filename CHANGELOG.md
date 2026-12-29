# Changelog

## 2.0.0

- Fixed: fan control could switch itself off and stay off. When macOS took more than a few seconds to let go of the fans, the app took the helper for dead, removed it, and failed to put it back.
- The helper is rebuilt. It answers at once whatever the fans are doing, restarts itself if it ever hangs, and Sirocco registers it again by itself if it goes missing.
- The fans go back to macOS if the temperature sensors stop answering, and before the Mac sleeps.
- Short temperature spikes no longer send the fans up and down.
- All new design, in light and dark: a menu bar popover, and a window with a page each for cooling, temperature, processor and power.
- Five levels, Off, Quiet, Balanced, Cool and Max, take the place of modes and presets. Each curve can be reshaped by dragging its two points, and keeps its shape. The curve you had becomes your Balanced.
- See the last ten minutes of every reading, and which apps are keeping the Mac busy.
- Right click the menu bar icon to switch levels.
- New icon.
- The app uses far less CPU while its window is closed.

## 1.0.1

- Fixed: the battery icon in the panel now matches the real charge instead of always showing three quarters.

## 1.0.0

- First release.
- Smart mode: fans follow your curve while plugged in and in use, otherwise macOS runs them.
- Minimum and maximum speed, ramp temperatures, away timeout, and Quiet, Balanced and Cool presets.
- Settings window with live readings for each fan and a graph of your fan curve.
- Menu bar fan that spins with the real fan speed, with optional temperature and speed.
- Privileged helper registered through SMAppService, talking over signature checked XPC. Sirocco registers it on launch and restarts it if it stops answering.
- Automatic updates through Sparkle.
