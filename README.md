![KeyGlow: bring your Mac's keyboard light to life](assets/banner.jpg)

> *"How to waste your Christmas Claude token bonus: teach a keyboard to breathe."*

KeyGlow is a small macOS menu bar app that controls the light under your Mac's built-in keyboard and animates it.

[![A keyboard lighting up as KeyGlow switches from Breathing to Heartbeat, Focus and Music](assets/demo.webp)](https://github.com/diogocsilva12/keyglow/blob/main/assets/demo.mp4)

<p align="center"><sub>Click it to watch with sound. The keyboard is drawn, but its light follows the app's real brightness.</sub></p>

<p align="center">
  <img src="assets/panel-light.png" width="320" alt="KeyGlow panel in light mode with the Breathing effect selected">
  <img src="assets/panel-dark.png" width="320" alt="KeyGlow panel in dark mode with the Music effect selected">
</p>

## Effects

| Effect | What the light does |
| --- | --- |
| Steady | Stays at one brightness |
| Breathing | Fades slowly in and out |
| Wave | Swells quickly and recedes slowly, with crests of different heights |
| Heartbeat | Beats twice, then rests |
| Candle | Flickers softly and never visibly repeats |
| Blink | Switches on and off |
| Key Pulse | Lights up on each key press, then fades to a dim glow |
| Music | Moves with whatever your Mac is playing, in Spotify or any other app: hits flare, calm parts glow softly. It adapts to each song's style and volume |
| Focus | A timer: fades slowly over a session of 5 to 90 minutes, then pulses for half a minute when time is up. The panel counts down, and you can pause |

**Intensity** sets the peak brightness and **Speed** sets the tempo. For Key Pulse, it sets how quickly each pulse fades. Music sets its own pace, and Focus has **Length** instead. Every effect stays below three flashes per second.

**Never fully dark** keeps a faint glow when Breathing, Wave, Heartbeat or Blink would go dark, so you can still see the keys. It is off until you turn it on.

Rest the pointer on a control for two seconds to see what it does.

To save battery, KeyGlow can do two things. Both are off until you turn them on:

- **Off when not in use** turns the light off after 10 seconds to 30 minutes without using the built-in keyboard, a trackpad or a mouse, whatever the effect. Using any of them brings it back. Only the end of a Focus session still shows.
- **Dim on low battery** uses a quarter of the light while the battery is at 20% or less and not charging.

When you switch KeyGlow off or quit it, macOS gets back your original brightness and automatic brightness setting. KeyGlow goes online only to ask GitHub for the latest version, once a day and when you click **Check for Updates**. Key Pulse and **Off when not in use** can tell that a key was pressed, but not which one. **Off when not in use** can also tell that the pointer was used, but not where.

Music is the only effect that needs a permission. The first time you choose it, macOS asks whether KeyGlow may record system audio. KeyGlow measures the sound as it plays and keeps none of it, and it does not use the microphone. It listens only while Music is selected and the display is awake. After an update, macOS may ask again.

## Install

You need macOS 14.2 or later and a Mac with a backlit built-in keyboard.

### Download

For Macs with Apple silicon:

1. Download [**KeyGlow.dmg**](https://github.com/diogocsilva12/keyglow/releases/latest/download/KeyGlow.dmg), open it, and drag KeyGlow onto Applications.
2. Open KeyGlow from Applications. macOS blocks it the first time, because the app is not notarized by Apple.
3. Go to **System Settings > Privacy & Security**, scroll down, and click **Open Anyway**.

### Build from source

This needs the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/diogocsilva12/keyglow.git
cd keyglow
./scripts/build-app.sh
cp -R build/KeyGlow.app /Applications/
open /Applications/KeyGlow.app
```

### Update

KeyGlow looks for a newer version once a day and shows **Update** next to its menu bar icon when there is one. You can also click **Check for Updates** at the bottom of the panel. The blue **Update** button there downloads it from this page's releases, checks it against GitHub's checksum, replaces the app, and reopens it. It works on Macs with Apple silicon.

### Use

KeyGlow has no Dock icon. Click the light icon in the menu bar to open the panel. To start it with your Mac, turn on **Open at login** after moving the app to Applications.

## Hardware limits

Tested on a MacBook Air (M1, 2020) with macOS 26. On that Mac:

- **No color.** The light is a single white LED channel with no color setting.
- **No per-key effects.** The whole keyboard is one light zone, so light cannot travel across the keys or spread out from a key you press. Key Pulse lights the whole keyboard instead.

External keyboards are ignored, including for Key Pulse and **Off when not in use**.

## How it works

| File | Role |
| --- | --- |
| [`Effect.swift`](Sources/KeyGlowCore/Effect.swift) | Defines each effect as brightness over time |
| [`LightingController.swift`](Sources/KeyGlowCore/LightingController.swift) | Runs the animation at 30 frames per second, dims or turns off the light to save battery, and takes and returns control of it |
| [`Backlight.swift`](Sources/KeyGlowCore/Backlight.swift) | Talks to the keyboard through Apple's private `CoreBrightness` framework |
| [`KeyPressDetector.swift`](Sources/KeyGlowCore/KeyPressDetector.swift) | Detects key presses and pointer use from totals macOS already keeps, without receiving any events |
| [`MusicListener.swift`](Sources/KeyGlowCore/MusicListener.swift) | Hears the Mac's audio output through a Core Audio tap |
| [`MusicFollower.swift`](Sources/KeyGlowCore/MusicFollower.swift) | Turns that sound into brightness, judged next to what the song did recently |
| [`Battery.swift`](Sources/KeyGlowCore/Battery.swift) | Tells when the battery is low |
| [`Updater.swift`](Sources/KeyGlowCore/Updater.swift) | Finds, checks and installs a newer version from GitHub |
| [`PanelView.swift`](Sources/KeyGlow/PanelView.swift) | The menu bar panel, which draws each effect's real curve |

Apple offers no public API for the keyboard light, so a macOS update could break KeyGlow. If the controls it needs are missing, the app shows a message instead of the panel.

If KeyGlow crashes, open it again and quit it to restore your original settings.

## Development

```bash
./scripts/test.sh
```

Use this script instead of `swift test`. The Command Line Tools keep the Testing framework outside the default search path, and the script points to it.

Every push and pull request is tested and built by GitHub Actions. To publish a new version, push a tag:

```bash
git tag v1.0.1
git push origin v1.0.1
```

That tests and builds the app, then publishes it on the [Releases](https://github.com/diogocsilva12/keyglow/releases) page. The updater looks there for a file named `KeyGlow.dmg`.

## Contributing

Ideas and bug reports are welcome as [issues](https://github.com/diogocsilva12/keyglow/issues). To change the code, fork the repository, make a branch, and open a pull request. Nothing merges by itself: the tests must pass, and the owner reviews and approves every change.

## License

[MIT](LICENSE)
