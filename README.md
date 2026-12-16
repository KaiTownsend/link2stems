# link2stems

Four commands for your terminal, on Windows and Mac:

| Command | What it does |
|---|---|
| `audiodownload <link>` | Saves a YouTube link's audio as WAV |
| `videodownload <link>` | Saves a YouTube link as MP4 (up to 1080p) |
| `stemsplit [song name]` | Splits a song into 8 stems: Drums, Bass, Vocals, Keys, Guitar, Orchestra, Synth, Other |
| `stemdownload <link>` | Downloads a song and splits it in one go |

## Install

**Windows:** open **Command Prompt**, paste this line and press Enter:

```
powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/KaiTownsend/link2stems/main/windows/StemTools-Setup-Windows.ps1 | iex"
```

A window opens. Keep the suggested folders or choose your own, then press **Install**.

**Mac:** open **Terminal**, paste this line and press Return:

```
bash -c "$(curl -fsSL https://raw.githubusercontent.com/KaiTownsend/link2stems/main/mac/StemTools-Setup-Mac.sh)"
```

Press Return to accept each suggested folder, or type your own.

On both, wait for "All done", then open a new terminal window. The setup downloads everything it needs (several GB).

Splitting is fastest on a Windows PC with an NVIDIA graphics card or a Mac with Apple silicon. On other computers it still works, but is much slower.

To update or change the folders, run the same line again. It starts from your current folders and only downloads what is new.

## Use

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID
```

- `stemsplit` on its own splits the song you downloaded most recently.
- `stemsplit some words` splits the song whose name contains those words.
- `stemsplit` followed by a file's full path splits that exact file.
- You can also type a download command on its own and paste the link when it asks. Do that, or put the link in quotes, when the link contains `&`.

Each song gets its own folder holding the stems and a copy of the full song. The stems are numbered, so they always sort in the same order: Keys, Vocals, Synth, Guitar, Drums, Bass, then the orchestra, with Other last. A stem with nothing in it (Guitar on a song with no guitar, for example) is left out and folded into Other. So is a stem that only holds a few faint scraps. The folder opens when the split finishes.

A split starts by saying roughly how long it will take, and shows a running clock while it works.

### Songs built on synths: `--synth`

Add `--synth` to `stemsplit` or `stemdownload` when a song is all or mostly synths and has little or no orchestra:

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID --synth
stemsplit some words --synth
```

Leave it off for everything else. Without it, the orchestra is found first, which is the right choice for orchestral and mixed songs.

Expect some tracks to bleed into each other regardless: especially Orchestra/Synth tracks.

### Skipping silence at the start: `--skipempty`

Add `--skipempty` to `stemsplit` or `stemdownload` to cut the silence before the music begins. The stems and the full song are all cut by the same amount, so they still line up:

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID --skipempty
```

### Instrumental songs: `--novocal`

Add `--novocal` to `stemsplit` or `stemdownload` when a song has no singing. No Vocals stem is made, and anything the splitter would have mistaken for a voice stays with the instruments:

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID --novocal
```

### Orchestral music: `--orch`

Add `--orch` to `stemsplit` or `stemdownload` when a song has an orchestra and you want its sections apart. Instead of one Orchestra stem you get Strings, Brass and Woodwinds, alongside the usual stems. Orchestral percussion goes to Drums:

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID --orch
```

Orchestral sound that belongs to no single section is saved as Unsorted Orchestra. A section that is hardly heard in the song is left out and goes there too.

The first time you use it, two more models are downloaded (1.7 GB together). A split takes a little longer than usual.

### Only the orchestra: `--orchonly`

Add `--orchonly` for music that is all orchestra. It separates the orchestra and the drums, and nothing else: you get Strings, Brass, Woodwinds, Drums and Unsorted Orchestra. Everything that is not orchestra or drums (vocals, bass, keys, guitar, synths) stays together in Other. Use `--orch` if you want those apart too.

```
stemdownload https://www.youtube.com/watch?v=VIDEO_ID --orchonly
```

The options can be combined.

## Uninstalling

```
link2stems uninstall
```

This removes the commands and what the setup installed for them. Your downloaded audio, video and stems are left where they are. If you set it up before this command existed, run the setup line again first.

## Credits

This repository contains only setup and wrapper scripts. They download and use [yt-dlp](https://github.com/yt-dlp/yt-dlp), [FFmpeg](https://ffmpeg.org), [Ultimate Vocal Remover](https://github.com/Anjok07/ultimatevocalremovergui), the SCNet XL and MVSep Mega models from [Music-Source-Separation-Training](https://github.com/ZFTurbo/Music-Source-Separation-Training), the [gilliaan](https://huggingface.co/gilliaan/Stem-Separation-Models) bowed strings model (non-commercial use only) and the [xlance MSR](https://huggingface.co/chenxie95/xlance-msr-ckpt) models, each under its own licence.
