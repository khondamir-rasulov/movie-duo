<div align="center">

<img src="docs/banner.png" alt="Movie Duo playing to a Sony WH-1000XM5 and AirPods Pro, with one volume for both and Whisper Mode on">

<br><br>

**Share a movie on your Mac, each with your own headphones, and still talk to each other.**

[![Release](https://img.shields.io/github/v/release/khondamir-rasulov/movie-duo?color=4285ee&label=release)](https://github.com/khondamir-rasulov/movie-duo/releases/latest)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-3a2a78)](#install)
[![License: MIT](https://img.shields.io/badge/license-MIT-e8526b)](LICENSE)

### [Download for Mac](https://github.com/khondamir-rasulov/movie-duo/releases/latest/download/Movie-Duo.dmg)

</div>

## What it does

- **Plays to two pairs of headphones.** Bluetooth, USB or plugged into the headphone jack, in any mix.
- **Gives you one volume for both.** macOS turns off volume control when you play to two outputs. Movie Duo brings it back and keeps the balance between the two.
- **Lets you talk with noise cancellation on.** Whisper Mode picks up your voices, removes the background noise and plays them into the headphones.
- **Lives in the menu bar.** Connect headphones, set volumes and pick a microphone from one panel.

## Install

1. [Download the DMG](https://github.com/khondamir-rasulov/movie-duo/releases/latest/download/Movie-Duo.dmg), open it and drag **Movie Duo** to **Applications**.
2. Open the app. macOS blocks it the first time, because it is not notarized by Apple.
3. Go to **System Settings › Privacy & Security** and click **Open Anyway**.

Needs macOS 15 or later, on Apple Silicon or Intel.

## Whisper Mode microphones

| Choice | Movie quality | Good to know |
|---|---|---|
| **MacBook only** (default) | Full | You hear your own voice slightly late |
| **One headset + MacBook** | Drops on that headset if it is Bluetooth | The headset hears its wearer, the MacBook hears the other person |
| **Both headphone mics** | Drops on the Bluetooth headset, if there is one | Needs two mics, at most one of them Bluetooth |

<details>
<summary><b>Why can't two Bluetooth headsets both use their own mics?</b></summary>
<br>

In our tests, macOS delivered sound from only one Bluetooth microphone at a time. The other one sent pure silence, however the two were opened. If you know a way around this, please [open an issue](https://github.com/khondamir-rasulov/movie-duo/issues).

</details>

<details>
<summary><b>Which permissions does it need?</b></summary>
<br>

- **Bluetooth:** list your paired headphones and connect them
- **Microphone:** Whisper Mode
- **Accessibility** (optional): the keyboard volume keys

macOS asks again after each update, because the app is not signed with an Apple Developer ID. Sound is processed on your Mac. Nothing is recorded or sent anywhere.

</details>

<details>
<summary><b>What has been tested?</b></summary>
<br>

AirPods Pro and a Sony WH-1000XM5 over Bluetooth, on Apple Silicon with macOS 27. Wired and USB headphones, Intel Macs and older macOS versions are supported in the code but not yet tested on real hardware. [Reports are welcome](https://github.com/khondamir-rasulov/movie-duo/issues).

</details>

## Build from source

Needs the Xcode command line tools.

```bash
./build.sh install   # build and put it in /Applications
./build.sh dmg       # build and pack build/Movie-Duo.dmg
./build.sh test      # run the tests
```

## License

[MIT](LICENSE)
