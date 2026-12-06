# Utter

Dictation for macOS that runs entirely on your Mac. Hold a key, speak, let go: the text is typed where your cursor is. Change your mind mid-sentence and Utter types the version you meant.

**[Download](https://github.com/Keshav-0907/utter/releases/latest/download/Utter.dmg)** · [Website](https://getutter.live) · macOS 15+ on Apple silicon

## Features

- **Hold to dictate** with Right Option, Right Command or Fn. Double-tap to go hands-free; Esc cancels.
- **Local speech models:** Parakeet (fast, the default), Qwen3-ASR (most accurate) or Apple Speech (macOS 26).
- **AI cleanup:** a small local model removes fillers and keeps your corrections. Its output is only used if it keeps your words.
- **Models page:** compare models by size, memory, speed and accuracy, or add one from Hugging Face with a check of how it will run on your Mac.
- **Updates itself** from GitHub releases, and keeps history and stats on your Mac only.

## Install

Open `Utter.dmg` and drag Utter to Applications. The app is not notarized yet, so on first launch go to **System Settings → Privacy & Security** and click **Open Anyway**, then allow Microphone and Accessibility.

## Build

Needs Xcode 26 and the Metal Toolchain (`xcodebuild -downloadComponent MetalToolchain`).

```sh
scripts/build-app.sh --run   # build, install to /Applications and launch
```

The binary also runs checks from the command line, e.g. `--transcribe-file clip.wav` and `--cleanup-eval qwen3-1.7b`.

## Releases

Work happens on `dev`. Each push to `main` builds and publishes a release (`0.1.<run number>`), and the website in `web/` deploys from `main` through Vercel.
