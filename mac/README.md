# StemTools for Mac

Adds four commands to Terminal:

| Command | What it does |
|---|---|
| `audiodownload <link>` | Saves a YouTube link's audio as WAV |
| `videodownload <link>` | Saves a YouTube link as MP4 (up to 1080p) |
| `stemsplit [song name]` | Splits a song into 8 stems: Drums, Bass, Vocals, Keys, Guitar, Orchestra, Synth, Other |
| `stemdownload <link>` | Downloads a song and splits it in one go |

## Install

1. Unzip the download so the `StemTools-Setup-Mac` folder is in your Downloads folder.
2. Open **Terminal**, paste this line and press Return:

   ```
   bash ~/Downloads/StemTools-Setup-Mac/StemTools-Setup-Mac.sh
   ```

3. Press Return to accept each suggested folder, or type your own.
4. Wait for "All done", then open a new Terminal window.

Nothing else needs to be installed first: the setup downloads everything it needs (several GB) into its own folder. It never asks for your password.

## Use

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID
```

- `stemsplit` on its own splits the song you downloaded most recently.
- `stemsplit some words` splits the song whose name contains those words.
- `stemsplit /path/to/song.wav` splits that exact file.
- You can also type a download command on its own and paste the link when it asks. Do that, or put the link in quotes, when the link contains `&`.

Each song gets its own folder holding the stems and a copy of the full song. A stem with nothing in it (Guitar on a song with no guitar, for example) is left out and folded into Other. The folder opens when the split finishes.

To update StemTools or change its folders, run the setup again. It starts from your current folders and only downloads what is new.
