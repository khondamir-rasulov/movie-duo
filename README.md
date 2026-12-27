<img src="Icon/AppIcon.png" width="128" alt="Movie Duo icon">

# Movie Duo

Watch a movie on one Mac with two pairs of headphones: Bluetooth, USB or plugged into the headphone jack, in any mix.

- **One volume for both.** macOS turns off volume control when you play to two outputs. Movie Duo brings it back, and keeps the balance between the two.
- **Whisper Mode.** Talk to each other with noise cancellation on. Your voices are picked up, cleaned of background noise and played into the headphones.
- **All in the menu bar.** Connect headphones, set volumes and pick a microphone from one panel.

## Install

1. Download `Movie-Duo.dmg` from the [latest release](../../releases/latest).
2. Open it and drag **Movie Duo** to **Applications**.
3. The app is not notarized by Apple, so macOS blocks it the first time. Try to open it once, then go to **System Settings › Privacy & Security** and click **Open Anyway**.

Needs macOS 15 or later, on Apple Silicon or Intel.

## Microphones in Whisper Mode

| Choice | Good to know |
|---|---|
| **MacBook only** (default) | Full movie quality. You hear your own voice slightly late. |
| **One headset + MacBook** | The headset picks up its wearer, the MacBook picks up the other person. Movie quality drops on a Bluetooth headset while its mic is on. |
| **Both headphone mics** | Offered when both have a mic and at most one is on Bluetooth. |

In our tests, macOS delivered sound from only one Bluetooth microphone at a time, so two Bluetooth headsets can't both use their own mics.

## Status

Tested with AirPods Pro and a Sony WH-1000XM5 over Bluetooth on Apple Silicon. Wired and USB headphones, Intel Macs and macOS versions before 27 are supported in the code but not yet tested on real hardware. Reports are welcome.

## Permissions

- **Bluetooth:** list your paired headphones and connect them.
- **Microphone:** Whisper Mode.
- **Accessibility** (optional): the keyboard volume keys.

macOS asks for these again after each update, because the app is not signed with an Apple Developer ID.

Sound is processed on your Mac. Nothing is recorded or sent anywhere.

## Build from source

Needs the Xcode command line tools.

```bash
./build.sh install   # build and put it in /Applications
./build.sh dmg       # build and pack build/Movie-Duo.dmg
./build.sh test      # run the tests
```

## License

[MIT](LICENSE)
