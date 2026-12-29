<div align="center">

<img src="docs/banner.png" alt="Movie Duo playing to a Sony WH-1000XM5 and AirPods Pro, each with its own volume, and Whisper Mode on">

<br><br>

**Share a movie on your Mac, each with your own headphones, and still talk to each other.**

[![Release](https://img.shields.io/github/v/release/khondamir-rasulov/movie-duo?color=4285ee&label=release)](https://github.com/khondamir-rasulov/movie-duo/releases/latest)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-3a2a78)](#install)
[![License: MIT](https://img.shields.io/badge/license-MIT-e8526b)](LICENSE)

### [Download for Mac](https://github.com/khondamir-rasulov/movie-duo/releases/latest/download/Movie-Duo.dmg)

</div>

## What it does

- **Plays to two or more pairs of headphones.** Bluetooth, USB or plugged into the headphone jack, in any mix. Turn each one on or off with a click.
- **Gives you one volume for all.** macOS turns off volume control when you play to several outputs. Movie Duo brings it back and keeps the balance. Drag across a headset to change only that one.
- **Lets you talk with noise cancellation on.** Whisper Mode picks up your voices, removes the background noise and plays them into the headphones. The movie gets quieter while someone speaks.
- **Tames loud voices and quiet movies.** Each mic has its own volume, shouting is softened automatically, and Extra volume makes the movie or the voices up to twice as loud.
- **Reconnects headphones that drop out.** It keeps trying for 5, 10 or 30 seconds, or not at all.
- **Shows what matters.** Battery level, sample rate and which headset is the main clock, which you can change with a click.
- **Suits long evenings.** Keep the screen on while you watch, or set a sleep timer that mutes the sound.
- **Lives in the menu bar.** Connect headphones, set volumes and pick a microphone from one panel.

## Install

With [Homebrew](https://brew.sh):

```bash
brew install --cask khondamir-rasulov/tap/movie-duo
```

Or by hand:

1. [Download the DMG](https://github.com/khondamir-rasulov/movie-duo/releases/latest/download/Movie-Duo.dmg), open it and drag **Movie Duo** to **Applications**.

Either way, macOS blocks the app the first time, because it is not notarized by Apple. Open it once, then go to **System Settings › Privacy & Security** and click **Open Anyway**.

Needs macOS 15 or later, on Apple Silicon or Intel.

## Whisper Mode microphones

Pick one in the panel under Whisper Mode, or in Settings › Voice.

| Choice | Movie quality | Good to know |
|---|---|---|
| **MacBook only** | Full | You hear your own voice slightly late |
| **AirPods + MacBook** (AirPods Pro 2 or later, AirPods 4, AirPods Max 2) | Stays in 48 kHz stereo | The AirPods hear their wearer, the MacBook hears the other person, and the AirPods wearer's own voice is removed. Doesn't work while a Bluetooth mouse or keyboard is connected |
| **Headphones with Alexa built in + MacBook** (tested with the Sony WH-1000XM5) | Stays the same | Works the same way. Once you pick it, Movie Duo sets the headphones' voice assistant to Alexa to reach the mic, and it stays that way until you change it in the headphones' own app. Voices arrive about a third of a second late |
| **Another headset + MacBook** | Drops on that headset if it is Bluetooth | Works the same way, but some Bluetooth headsets go silent |
| **Both headphone mics** (default when nothing is lost, otherwise MacBook only) | Depends on each headset, as above | Not possible for AirPods together with an Alexa headset: macOS reports the AirPods' mic as a phone call, and the other headset then keeps its mic closed. Movie Duo uses the Alexa headset's mic and the MacBook mic instead |

<details>
<summary><b>How can a Bluetooth headset use its own mic without losing movie quality?</b></summary>
<br>

In our tests, macOS delivered sound from only one Bluetooth microphone at a time, and opening it dropped the movie to phone-call quality.

Headphones with Alexa built in have a second way to send their mic: a data channel meant for the Alexa app. Movie Duo reads the mic there, on your Mac, so the phone-call link stays closed and the movie keeps its quality. Nothing is sent to Amazon and no account is needed. The message format comes from [xm3-ama-bridge](https://github.com/sizeak/xm3-ama-bridge) (MIT).

If your headphones work this way, or don't, please [open an issue](https://github.com/khondamir-rasulov/movie-duo/issues).

</details>

<details>
<summary><b>Which permissions does it need?</b></summary>
<br>

- **Bluetooth:** list your paired headphones and connect them
- **Microphone:** Whisper Mode
- **Accessibility** (optional): the keyboard volume keys
- **System audio recording** (optional): Extra volume, and lowering the movie while you talk

macOS asks again after each update, because the app is not signed with an Apple Developer ID. Sound is processed on your Mac. Nothing is recorded or sent anywhere. Once a day the app asks GitHub whether there is a new version; you can turn that off in Settings.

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
