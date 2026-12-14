# StemTools for Windows

Adds four commands to the Command Prompt:

| Command | What it does |
|---|---|
| `audiodownload <link>` | Saves a YouTube link's audio as WAV |
| `videodownload <link>` | Saves a YouTube link as MP4 (up to 1080p) |
| `stemsplit [song name]` | Splits a song into 8 stems: Drums, Bass, Vocals, Keys, Guitar, Orchestra, Synth, Other |
| `stemdownload <link>` | Downloads a song and splits it in one go |

## Install

1. Unzip the download anywhere.
2. Double-click `StemTools-Setup-Windows.cmd`.
3. Keep the suggested folders or choose your own, then press **Install**.
4. Wait for "All done", then open a new Command Prompt window.

The setup downloads several GB. It doesn't need administrator rights.

An NVIDIA graphics card is recommended. Without one, splitting still works but is much slower.

## Use

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID
```

- `stemsplit` on its own splits the song you downloaded most recently.
- `stemsplit some words` splits the song whose name contains those words.
- `stemsplit "C:\path\to\song.wav"` splits that exact file.
- If a link contains `&`, put it in quotes.

Each song's stems are saved in their own folder, which opens when the split finishes.

To change the folders later, run the setup again.
