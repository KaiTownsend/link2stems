# link2stems

This is a terminal-based stem splitter that can split Drums, Bass, Vocals, Keys, Guitar, Synth, Strings, Brass, and Woodwinds directly from a Youtube link.

## Install

**Windows:** open **Command Prompt**, paste this line and press Enter:

```
powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/KaiTownsend/link2stems/main/windows/link2stems-Setup-Windows.ps1 | iex"
```

A window opens. Keep the suggested folders or choose your own, then press **Install**.

**Mac:** open **Terminal**, paste this line and press Return:

```
bash -c "$(curl -fsSL https://raw.githubusercontent.com/KaiTownsend/link2stems/main/mac/link2stems-Setup-Mac.sh)"
```

Press Return to accept each suggested folder, or type your own.

On both, wait for "All done", then open a new terminal window. The setup downloads everything it needs (several GB).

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

### Orchestra with no synths: `--orchfirst`

`--orch` finds the synths before the rest of the orchestra, which usually keeps synths from falling into the orchestra tracks. Use `--orchfirst` when the song has an orchestra and few or no synths, so the orchestra is found first. Everything else is the same as `--orch`:

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID --orchfirst
```

### Only the orchestra: `--orchonly`

Add `--orchonly` for music that is all orchestra. It separates the orchestra and the drums, and nothing else: you get Strings, Brass, Woodwinds, Drums and Unsorted Orchestra. Everything that is not orchestra or drums (vocals, bass, keys, guitar, synths) stays together in Other. Use `--orch` if you want those stems split too.

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID --orchonly
```

### Instrumental songs: `--novocal`

Add `--novocal` when a song has no singing. No Vocals stem is made, and anything the splitter would have mistaken for a voice stays with the instruments:

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID --novocal
```

### Skipping silence at the start: `--skipempty`

Add `--skipempty` to cut the silence before the music begins. The stems and the full song are all cut by the same amount, so they still line up:

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID --skipempty
```

The options can be combined. `link2stems --help` lists them in the terminal.

## Uninstalling

```
link2stems uninstall
```

This removes the commands and what the setup installed for them. Your downloaded audio, video and stems are left where they are.

## Credits

This repository contains only setup and wrapper scripts. They download and use [yt-dlp](https://github.com/yt-dlp/yt-dlp), [FFmpeg](https://ffmpeg.org), [Ultimate Vocal Remover](https://github.com/Anjok07/ultimatevocalremovergui), the SCNet XL and MVSep Mega models from [Music-Source-Separation-Training](https://github.com/ZFTurbo/Music-Source-Separation-Training), the [gilliaan](https://huggingface.co/gilliaan/Stem-Separation-Models) bowed strings model (non-commercial use only) and the [xlance MSR](https://huggingface.co/chenxie95/xlance-msr-ckpt) models, each under its own licence.
