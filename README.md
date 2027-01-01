<div align="center">

<img src="Website/assets/icon.svg" width="96" alt="">

# Transcript

Turns video and audio into editable, timestamped text. Everything runs on your own device: no account, no subscription, nothing uploaded.

**[Website](https://heyandromeda.github.io/Transcript/)** · **[Download for iPhone](https://heyandromeda.github.io/Transcript/iphone/)** · **[Android](https://heyandromeda.github.io/Transcript/android/)** · **[Mac](https://heyandromeda.github.io/Transcript/mac/)**

<img src="Screenshots/hero.png" alt="Transcript on an iPhone Duo, a Mac and an Android phone. Your voice. Your words. Everywhere.">

</div>

## What it does

- Keeps what was actually said, including fillers and repeated words
- One sentence per line, with the current line highlighted during playback
- Edit, split and merge lines, with undo and redo
- Optional Autocorrect (off by default) removes “um” and accidental repeats and fixes missing capitals
- Layouts for iPhone Duo and Android foldables, including half open
- Exports plain text, Markdown, SRT and VTT

The speech model is downloaded once, the first time you transcribe (about 630 MB for the default). After that it works offline.

<img src="Screenshots/mac.png" alt="Transcript on a Mac, with the video on the left and the timed transcript on the right.">

## Made for foldables

Half open, the video and its controls stay on one side of the fold and the words on the other. You can fold or unfold while typing or playing.

<img src="Screenshots/foldables.png" alt="Transcript on a half-open iPhone Duo and a half-open Android foldable.">

## Download

Get the files from [Releases](../../releases). This is an early version.

| | Needs | File |
|---|---|---|
| Mac | macOS 27, Apple silicon | `Transcript-0.3.3-mac.dmg` |
| iPhone | iOS 27 | `Transcript-0.3.3-iphone-unsigned.ipa` |
| Android | Android 10, 64-bit ARM, 6 GB of memory recommended | `Transcript-0.3.3-android.apk` |

**Mac:** open the DMG and drag Transcript to Applications. It isn't notarized by Apple, so the first launch is blocked. Go to System Settings → Privacy & Security and click **Open Anyway**.

**iPhone:** the IPA is unsigned, so it can't be installed by itself. Use a sideloading tool that signs it with your own Apple ID. With a free Apple account, it has to be signed again every 7 days.

**Android:** open the APK on your phone and allow installs from that app when asked.

## Models

| Model | Best for |
|---|---|
| Parakeet Ultra (default) | Most recordings |
| Bark 3.0 | English, optional |
| Whisper | Other languages |

iPhones with 4 GB of memory (such as iPhone 11) use Whisper Small, because Parakeet needs more memory than iOS allows there. Android uses Parakeet Ultra only.

Model and library credits are in [Licenses.txt](Licenses.txt).

## Build

Needs Xcode 27. Open `Transcript.xcodeproj` and run the `Transcript` (Mac) or `TranscriptPhone` (iPhone) scheme. `project.yml` is the source for the project file: run `xcodegen generate` after adding files.

For Android, run `./gradlew assembleRelease` in `Android` with JDK 21 and the Android SDK.

The test recordings aren't included, so the test target needs your own `Tests/Fixtures/speech.wav`.
