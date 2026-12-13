# StemTools Setup

A one-window installer for Windows that sets up four commands, usable from any cmd window:

| Command | What it does |
|---|---|
| `audiodownload <link>` | Best available audio from a YouTube link, saved as WAV |
| `videodownload <link>` | H.264 / AAC MP4, up to 1080p (imports cleanly into After Effects) |
| `stemsplit [name or path]` | Splits a song into 8 stems: Drums, Bass, Vocals, Keys, Guitar, Orchestra, Synth, Other |
| `stemdownload <link>` | `audiodownload`, then `stemsplit` on the result |

## Install

1. Download the zip from the latest release and unzip it anywhere.
2. Double-click `StemTools-Setup.cmd`.
3. Choose the four folders (downloaded audio, downloaded video, stems, commands) or keep the defaults under `C:\StemTools`.
4. Press **Install**, wait for "All done", then open a new cmd window.

No administrator rights are needed. Running the setup again is safe: anything already installed is skipped, so it can also be used to change the folders.

## What it installs if missing

- **yt-dlp**, **ffmpeg** and **deno** (a JavaScript runtime yt-dlp needs for YouTube; skipped if Node.js is present), through winget
- **Ultimate Vocal Remover 6** (v6.0.1), using the build that matches the PC's graphics card, with its checksum verified
- Five separation models: SCNet XL (4-stem) and the xlance MSR Keys, Guitar, Orchestra and Synthesizer models

A fresh PC downloads about 3 GB. An NVIDIA card is strongly recommended; without a supported graphics card the split runs on the CPU and is slow.

## Using the commands

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID
```

- `stemsplit` with nothing after it splits the newest file in the audio folder.
- `stemsplit some words` splits the newest file there whose name contains those words.
- `stemsplit "C:\path\to\song.wav"` splits that exact file.
- Put a link in quotes if it contains `&`.

Each song's stems go into their own folder inside the stems folder, which opens in Explorer when the split finishes. A typical song takes one to two minutes on a recent NVIDIA card.

## How the split works

A 4-stem model takes out Drums, Bass and Vocals. Keys, Guitar, Orchestra and Synth are then each pulled out of what is left, and whatever remains becomes Other. Every step keeps its remainder, so the eight stems add back up to the original mix.

## Other ways to run it

```
powershell -ExecutionPolicy Bypass -File StemTools-Setup.ps1 -DryRun
```

shows what the setup would do without changing anything.

```
powershell -ExecutionPolicy Bypass -File StemTools-Setup.ps1 -NoGui -AudioDir D:\audio -VideoDir D:\video -StemsDir D:\stems -BinDir C:\tools
```

runs it without the window.

## Status

Tested on one PC (Windows 11, NVIDIA RTX 4090) where the tools were already installed. The install-from-scratch path, and the builds for RTX 50 series, AMD and Intel cards, have not been run on a real machine yet.

## Credits

This repository contains only the setup script. It downloads and uses [yt-dlp](https://github.com/yt-dlp/yt-dlp), [FFmpeg](https://ffmpeg.org), [Ultimate Vocal Remover](https://github.com/Anjok07/ultimatevocalremovergui), the SCNet XL model from [Music-Source-Separation-Training](https://github.com/ZFTurbo/Music-Source-Separation-Training) and the [xlance MSR](https://huggingface.co/chenxie95/xlance-msr-ckpt) models, each under its own licence.
