# MovieMode

<p align="center">
  <img src="Assets/MovieMode-AppIcon.png" alt="MovieMode app icon" width="128" height="128">
</p>

<p align="center">
  A one-click movie mode for multi-display Macs — with optional <strong>auto movie mode</strong> when you fullscreen VLC, IINA, or the browser.
</p>

<p align="center">
  <a href="https://github.com/liewcf/movie-mode">Upstream: liewcf/movie-mode</a>
</p>

<p align="center">
  <img src="Assets/MovieMode-Screenshot.png" alt="MovieMode menu bar screenshot" width="311">
</p>

MovieMode is a small macOS menu bar app that helps you watch on one display while visually blacking out the others. Movie mode starts when you open the app. You can toggle it from the menu bar or enable **auto movie mode** to shield extra displays when fullscreen playback starts.

> The displays you cover stay connected and powered on. MovieMode places a black window over each one.

## What It Does

- Toggles movie mode from the macOS menu bar.
- Optionally turns on automatically when VLC, IINA, or a browser enters fullscreen.
- Keeps your chosen display(s) visible using a configurable display rule.
- Covers other active displays with borderless black shield windows.
- Restores the extra displays when movie mode ends.

## Install

### Download From Releases

MovieMode v0.3.0 is the latest release. The same app runs on Apple silicon and Intel Macs with macOS 13 or later. [Download the v0.3.0 universal zip](https://github.com/liewcf/movie-mode/releases/download/v0.3.0/MovieMode-v0.3.0.zip).

Unzip the download and move `MovieMode.app` to Applications. Opening the app immediately shields the displays selected by your display rule.

The v0.3.0 download uses an ad hoc signature. If macOS blocks it, you can build the app from source using the steps below.

### Build From Source

Requirements:

- macOS 13 or later
- Swift 5.9 or later

```sh
git clone https://github.com/liewcf/movie-mode.git
cd movie-mode
./script/build_and_run.sh
```

The script builds and launches `dist/MovieMode.app`. Use `./script/build_and_run.sh --build-only` to build the app and keep your displays available.

## Use MovieMode

- Left-click the menu bar icon to turn movie mode on or off.
- Right-click the menu bar icon for status, manual toggle, **Auto Movie Mode**, **Settings**, or quit.

When movie mode is on, the menu bar icon changes and shield windows cover the displays chosen by your display rule.

### Auto Movie Mode

1. Right-click the menu bar icon and enable **Auto Movie Mode**, or open **Settings** and turn on **Enable auto movie mode**.
2. Choose a **Display rule**:
   - **Playing display** (default): the fullscreen display stays visible; others are shielded.
   - **Main display**: the macOS main display stays visible; auto runs when fullscreen is on the main display.
   - **Watch display**: a display you pick stays visible; auto runs when fullscreen is on that display.
3. **Also keep Main Display visible** (default on): keeps your main display unshielded even when video plays on another screen.
4. For YouTube and other browsers, enable **Use Accessibility for browser detection** and grant Accessibility permission to MovieMode when macOS prompts you.

Auto mode is off by default. Manual left-click still works when auto is off.

**Left-click while auto is active:** first click keeps movie mode on but switches to manual control (fullscreen exit will not auto-dismiss). Click again to turn movie mode off. Auto mode can activate again for the next fullscreen session.

Open **Settings** from the menu bar right-click menu (not from the system Settings app). MovieMode is a menu bar accessory and uses its own settings window.

After changing the app, rebuild before launching from `dist/`:

```sh
./script/build_and_run.sh
```

## Privacy And Safety

MovieMode runs locally on your Mac. It has no accounts, no analytics, and no network service.

Your display rule and detection preferences are stored in macOS user defaults.

## Build And Test

```sh
swift build
swift test
```

To check that the packaged app can create its menu bar item without shielding your displays:

```sh
./script/build_and_run.sh --verify
```

To build a release zip for Apple silicon and Intel Macs:

```sh
./script/build_and_run.sh --package
```

The script writes the versioned zip to `dist/`. The bundled app uses a local ad hoc signature. It has no Developer ID signature or Apple notarization.

## FAQ

### Does MovieMode turn off my monitors?

No. MovieMode visually blacks out extra displays with black windows. Your monitors remain on.

### Which display stays visible?

By default, the macOS main display stays visible at launch. With **Playing display**, auto movie mode keeps the fullscreen monitor visible. With **Also keep Main Display visible** enabled, the main display stays visible during fullscreen playback too. If your selected **Watch display** is disconnected at launch, MovieMode keeps the main display visible. Change the rule in Settings.

### Does auto mode work with VLC, IINA, and YouTube?

MovieMode looks for fullscreen windows from supported players and browsers. It uses their size and position as a playback signal, so a fullscreen browser window can trigger it even when a video is paused. Optional Accessibility access lets it also check fullscreen state in the frontmost supported browser.

### Does MovieMode read my screen or send data anywhere?

Auto mode reads window metadata from macOS. If you enable Accessibility detection, it also checks the focused window in the frontmost supported browser for fullscreen state and dimensions. MovieMode does not capture screen images or transmit window data.

### How do I quit MovieMode?

Right-click the menu bar icon and choose **Quit MovieMode**.

## Development

MovieMode is a SwiftPM macOS app.

- Public app identity, executable target, bundle, and process name: `MovieMode`
- Internal testable core module: `FocusMonitorCore`
- Built app bundle: `dist/MovieMode.app`

See the [changelog](CHANGELOG.md) for version history.

## License

MovieMode is available under the MIT License. See [LICENSE](LICENSE).
