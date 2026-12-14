# StemTools Setup

Installers for Windows and macOS that set up four commands, usable from any terminal window:

| Command | What it does |
|---|---|
| `audiodownload <link>` | Best available audio from a YouTube link, saved as WAV |
| `videodownload <link>` | H.264 / AAC MP4, up to 1080p (imports cleanly into After Effects) |
| `stemsplit [name or path]` | Splits a song into 8 stems: Drums, Bass, Vocals, Keys, Guitar, Orchestra, Synth, Other |
| `stemdownload <link>` | `audiodownload`, then `stemsplit` on the result |

Both versions use the same models and the same chain, so the stems are named and split the same way.

## Install on Windows

1. Download `StemTools-Setup-Windows-<version>.zip` from the latest release and unzip it anywhere.
2. Double-click `StemTools-Setup-Windows.cmd`.
3. Choose the four folders (downloaded audio, downloaded video, stems, commands) or keep the defaults under `C:\StemTools`.
4. Press **Install**, wait for "All done", then open a new cmd window.

No administrator rights are needed. If missing, it installs:

- **yt-dlp**, **ffmpeg** and **deno** (a JavaScript runtime yt-dlp needs for YouTube; skipped if Node.js is present), through winget
- **Ultimate Vocal Remover 6** (v6.0.1), using the build that matches the PC's graphics card, with its checksum verified
- The five separation models listed below

An NVIDIA card is strongly recommended; without a supported graphics card the split runs on the CPU and is slow.

## Install on macOS

[Homebrew](https://brew.sh) must already be installed.

1. Download `StemTools-Setup-Mac-<version>.zip` from the latest release and unzip it.
2. Open Terminal and run the setup, for example:

   ```
   bash ~/Downloads/StemTools-Setup-Mac/StemTools-Setup-Mac.command
   ```

   Double-clicking the file also works, but macOS blocks downloaded scripts the first time: right-click it and choose **Open** instead.
3. Press Return to accept each suggested folder (under `~/StemTools`) or type another.
4. Wait for "All done", then open a new Terminal window.

Nothing needs `sudo`. If missing, it installs:

- **yt-dlp**, **ffmpeg**, **deno** and **uv**, through Homebrew
- The **Ultimate Vocal Remover 6** source code (v6.0.1) with its own Python environment. UVR 6 has no Mac app yet, so the Mac version runs UVR's engine from source.
- The five separation models listed below

It also adds a small block to `~/.zshrc` that puts the commands on your PATH and lets you paste YouTube links without quotes.

## What gets downloaded

A fresh machine downloads about 3 GB:

- SCNet XL (4-stem model for Drums, Bass and Vocals)
- xlance MSR Keys, Guitar, Orchestra and Synthesizer models

Running a setup again is safe: anything already installed is skipped, so it can also be used to change the folders.

## Using the commands

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID
```

- `stemsplit` with nothing after it splits the newest file in the audio folder.
- `stemsplit some words` splits the newest file there whose name contains those words.
- `stemsplit "/path/to/song.wav"` splits that exact file.
- Put a link in quotes if it contains `&`.

Each song's stems go into their own folder inside the stems folder, which opens when the split finishes. A typical song takes one to two minutes on a recent NVIDIA card.

## How the split works

A 4-stem model takes out Drums, Bass and Vocals. Keys, Guitar, Orchestra and Synth are then each pulled out of what is left, and whatever remains becomes Other. Every step keeps its remainder, so the eight stems add back up to the original mix.

## Other ways to run the setups

| | Windows | macOS |
|---|---|---|
| Show what would be done, change nothing | `powershell -ExecutionPolicy Bypass -File StemTools-Setup-Windows.ps1 -DryRun` | `bash StemTools-Setup-Mac.command --dry-run` |
| Skip the questions | add `-NoGui -AudioDir ... -VideoDir ... -StemsDir ... -BinDir ...` | `bash StemTools-Setup-Mac.command --yes` (uses the default folders) |

## Status

- **Windows**: the commands are in daily use on one PC (Windows 11, NVIDIA RTX 4090). The setup itself has only been run there with the tools already installed; installing from scratch, and the builds for RTX 50 series, AMD and Intel cards, have not been run on a real machine.
- **macOS**: **not yet run on a Mac.** The command script and the from-source engine were tested end to end on Windows, and the setup script was syntax-checked and dry-run only. Homebrew installs, the Python environment on macOS, and speed on Apple Silicon are unverified. UVR's own Mac support for version 6 is also still unreleased, so expect rough edges.

## Credits

This repository contains only setup and wrapper scripts. They download and use [yt-dlp](https://github.com/yt-dlp/yt-dlp), [FFmpeg](https://ffmpeg.org), [Ultimate Vocal Remover](https://github.com/Anjok07/ultimatevocalremovergui), the SCNet XL model from [Music-Source-Separation-Training](https://github.com/ZFTurbo/Music-Source-Separation-Training) and the [xlance MSR](https://huggingface.co/chenxie95/xlance-msr-ckpt) models, each under its own licence. This project is not affiliated with or endorsed by Ultimate Vocal Remover.
