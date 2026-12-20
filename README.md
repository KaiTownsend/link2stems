# link2stems

This is a terminal-based stem splitter that can split Drums, Bass, Vocals, Keys, Guitar, Synth, Strings, Brass, and Woodwinds directly from a Youtube link.

## Install

**Windows:** open **PowerShell** (non-admin), paste this line and press Enter:

```
irm https://raw.githubusercontent.com/KaiTownsend/link2stems/main/windows/link2stems-Setup-Windows.ps1 | iex
```

A window opens. Pick your DAW, keep the suggested folders or choose your own, then press **Install**.

**Mac:** open **Terminal**, paste this line and press Return:

```
bash -c "$(curl -fsSL https://raw.githubusercontent.com/KaiTownsend/link2stems/main/mac/link2stems-Setup-Mac.sh)"
```

Type the number of your DAW, then press Return to accept each suggested folder, or type your own.

The stems folder is suggested to suit your DAW (Ableton Live or Logic Pro for now), so the stems show up in its browser.

The setup downloads everything it needs (several GB). Wait for "All done".

**Then close the window and open a new one.** The commands don't work in the window you installed from.

Splitting speed is faster on better GPUs. Without one it still works, but is much slower. The ETA wait time is usually an overestimate of the time it'll take to split your stems.

To update or change the folders, run the same line again. It starts from your current folders and only downloads what is new.

## Commands

Four commands for your terminal, on Windows and Mac:

| Command | What it does |
|---|---|
| `audiodownload <link>` | Saves a YouTube link's audio as WAV |
| `videodownload <link>` | Saves a YouTube link as MP4 (up to 1080p) |
| `stemsplit [song name]` | Splits a song into 7 stems: Drums, Bass, Vocals, Keys, Guitar, Synth, Other |
| `stemdownload <link>` | Downloads a song and splits it in one go |

## Use

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID
```

`stemsplit` works on songs you have already downloaded with `audiodownload` or `stemdownload`. On its own it splits the newest one. Add part of a song's name to pick another from your downloaded audio folder.

Each song gets its own folder holding the stems and a copy of the full song. Tags you used are added to the folder's name, so splitting a song again another way keeps both. A stem with nothing, or very little, in it (Guitar on a song with no guitar, for example) is left out and folded into the Other stem. The folder opens when the split finishes.

### Orchestral music: `--orch`

Synths can sometimes bleed into the Strings, Brass or Woodwinds stems. There is no way to prevent that completely.

A normal split does not look for an orchestra, which keeps it quick. Add `--orch` to `stemsplit` or `stemdownload` when a song has one. You get Strings, Brass and Woodwinds alongside the usual stems, and orchestral percussion goes to Drums:

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID --orch
```

Orchestral sound that belongs to no single section is saved as Unsorted Orchestra. A section that is hardly heard in the song is left out and goes there too.

The first time you use it, two more models are downloaded (1.7 GB together). A split takes two to three times as long as a non-orchestral one.

### More tags

Splits are very customizable. There are tags for songs with only one orchestral section, for music that is all orchestra, for instrumentals and more, and they can be combined:

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID --brass --novocal
```

This lists every tag with what it does:

```
link2stems --help
```

## Uninstalling

```
link2stems uninstall
```

This removes the commands and what the setup installed for them. Your downloaded audio, video and stems are left where they are.

## Credits

This repository contains only setup and wrapper scripts. They download and use [yt-dlp](https://github.com/yt-dlp/yt-dlp), [FFmpeg](https://ffmpeg.org), [Ultimate Vocal Remover](https://github.com/Anjok07/ultimatevocalremovergui), the SCNet XL and MVSep Mega models from [Music-Source-Separation-Training](https://github.com/ZFTurbo/Music-Source-Separation-Training), the [gilliaan](https://huggingface.co/gilliaan/Stem-Separation-Models) bowed strings model (non-commercial use only) and the [xlance MSR](https://huggingface.co/chenxie95/xlance-msr-ckpt) models, each under its own licence.
