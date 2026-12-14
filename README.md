# StemTools Setup

Setups for Windows and Mac that add four commands to your terminal:

| Command | What it does |
|---|---|
| `audiodownload <link>` | Saves a YouTube link's audio as WAV |
| `videodownload <link>` | Saves a YouTube link as MP4 (up to 1080p) |
| `stemsplit [song name]` | Splits a song into 8 stems: Drums, Bass, Vocals, Keys, Guitar, Orchestra, Synth, Other |
| `stemdownload <link>` | Downloads a song and splits it in one go |

## Install

Download the zip for your computer from the latest release, then follow its guide:

- **Windows**: [windows/README.md](windows/README.md)
- **Mac**: [mac/README.md](mac/README.md)

## Credits

This repository contains only setup and wrapper scripts. They download and use [yt-dlp](https://github.com/yt-dlp/yt-dlp), [FFmpeg](https://ffmpeg.org), [Ultimate Vocal Remover](https://github.com/Anjok07/ultimatevocalremovergui), the SCNet XL model from [Music-Source-Separation-Training](https://github.com/ZFTurbo/Music-Source-Separation-Training) and the [xlance MSR](https://huggingface.co/chenxie95/xlance-msr-ckpt) models, each under its own licence. This project is not affiliated with or endorsed by Ultimate Vocal Remover.
