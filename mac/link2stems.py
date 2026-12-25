#!/usr/bin/env python3
"""link2stems for macOS: audiodownload / videodownload / stemsplit / stemdownload."""
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
AUDIO_EXT = {".wav", ".flac", ".mp3", ".m4a", ".aiff", ".aif", ".ogg", ".opus"}

# Each step keeps its remainder, so the stems still add up to the original mix.
# The orchestra is only looked for with --orch. The synth and orchestra models both
# take most of what they are given, so with --orch both get the same sound and each
# part of it goes to the one that claimed it harder.
FOUR_STEM = "4S-SCNet-XL-ZFTurbo"
KEYS = "xlance_key_mss.ckpt"
GUITAR = "xlance_gtr_mss.ckpt"
ORCHESTRA = "xlance_orch_mss.ckpt"
ORCHESTRA_FIND = "xlance_orch_mss1.ckpt"
SYNTH_FIND = "xlance_syn_mss1.ckpt"
VOCALS = "BS-Roformer-Resurrection.ckpt"

def fail(message):
    print(message, file=sys.stderr)
    sys.exit(1)


def ask_link():
    """With no link after the command, ask for it. A pasted answer is read as
    plain text, so a link containing "&" is safe (after the command, the shell
    cuts the line there)."""
    try:
        link = input("Paste the link and press Return: ").strip().strip("'\"")
    except EOFError:
        link = ""
    if not link:
        fail("No link given.")
    return link


def load_config():
    path = HERE / "link2stems.config.json"
    if not path.is_file():
        fail(f"Missing {path}. Run the link2stems setup again.")
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def run_ytdlp(args):
    if not shutil.which("yt-dlp"):
        fail("yt-dlp was not found. Run the link2stems setup again.")
    if subprocess.run(["yt-dlp", "--no-playlist", "--no-mtime", *args]).returncode != 0:
        fail("Download failed.")


def get_audio(cfg, url):
    out = Path(cfg["audioDir"])
    out.mkdir(parents=True, exist_ok=True)
    # yt-dlp writes the saved file's path here.
    with tempfile.TemporaryDirectory(prefix="link2stems-") as tmp:
        path_file = Path(tmp) / "path.txt"
        run_ytdlp(["-f", "bestaudio/best", "-x", "--audio-format", "wav",
                   "--print-to-file", "after_move:filepath", str(path_file),
                   "-o", str(out / "%(title)s.%(ext)s"), url])
        lines = path_file.read_text(encoding="utf-8").split("\n") if path_file.is_file() else []
    saved = [line.strip("\r") for line in lines if line.strip()]
    print(f"\nSaved to: {out}")
    return Path(saved[-1]) if saved else None


def get_video(cfg, url):
    out = Path(cfg["videoDir"])
    out.mkdir(parents=True, exist_ok=True)
    run_ytdlp(["-S", "vcodec:h264,res,fps,acodec:m4a", "--merge-output-format", "mp4",
               "-o", str(out / "%(title)s.%(ext)s"), url])
    print(f"\nSaved to: {out}")


def resolve_song(cfg, query):
    """Nothing = newest file in the audio folder; a path = that file; anything
    else = newest file in the audio folder whose name contains it."""
    if query:
        direct = Path(query).expanduser()
        if direct.is_file():
            return direct
    audio_dir = Path(cfg["audioDir"])
    found = []
    if audio_dir.is_dir():
        found = [p for p in audio_dir.iterdir() if p.is_file() and p.suffix.lower() in AUDIO_EXT]
        found.sort(key=lambda p: p.stat().st_mtime, reverse=True)
    if query:
        found = [p for p in found if query.lower() in p.name.lower()]
        if not found:
            fail(f"No file in {audio_dir} has '{query}' in its name.")
    elif not found:
        fail(f"No audio files found in {audio_dir}.")
    return found[0]


def run_model(cfg, model, input_path, out_dir):
    env = dict(os.environ)
    # Lets torch fall back to the CPU for any operation the Mac GPU (MPS) lacks.
    env.setdefault("PYTORCH_ENABLE_MPS_FALLBACK", "1")
    command = [
        sys.executable, "-m", "uvr6.cli",
        "--models-dir", cfg["modelsDir"],
        "--user-data-dir", cfg["userDataDir"],
        "separate", "--method", "mdx", "--model", model,
        "--output", str(out_dir), "--format", "WAV", "--defaults",
        # 32-bit float keeps the in-between files from clipping.
        "--set", "wav_type_set=32-bit Float",
        str(input_path),
    ]
    # A model that fails is tried once more; if it fails again, what it said is shown.
    for attempt in (1, 2):
        result = subprocess.run(command, cwd=cfg["engineDir"], env=env,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        if result.returncode == 0:
            return
        time.sleep(3)
    tail = result.stdout.decode("utf-8", "replace").strip().splitlines()[-15:]
    fail(f"Model '{model}' failed:\n" + "\n".join(tail))


SECTION_MODEL = "mvsep_mega_model_bs_roformer_53_stems_v1.ckpt"
STRINGS_MODEL = "gilliaan_bsroformer_bowedstrings_v2.ckpt"
# model: (settings file, where both come from, what to call it, size)
ORCHESTRA_MODELS = {
    STRINGS_MODEL: ("gilliaan_bsroformer_bowedstrings_v2.yaml",
                    "https://huggingface.co/gilliaan/Stem-Separation-Models/resolve/main/BowedStrings/BandSplitRoformer",
                    "strings", "300 MB"),
    SECTION_MODEL: ("mvsep_mega_model_bs_roformer_53_stems.yaml",
                    "https://github.com/ZFTurbo/Music-Source-Separation-Training/releases/download/v1.0.21",
                    "orchestra sections", "1.4 GB"),
}


def get_orchestra_models(cfg, with_strings=True):
    """--orch: for music with an orchestra. A strings model takes the Strings
    first, then one large model takes Brass, Woodwinds, the percussion and any
    strings still there; the usual chain then runs on what is left. Orchestral
    sound that is still left at the end is saved as Unsorted Orchestra.
    --orchonly stops after the orchestra. The two models are downloaded
    the first time they are asked for."""
    folder = Path(cfg["modelsDir"]) / "MDX_Net_Models"
    data = folder / "model_data"
    (data / "mdx_c_configs").mkdir(parents=True, exist_ok=True)
    for name, (config_name, source, what, size) in ORCHESTRA_MODELS.items():
        if name == STRINGS_MODEL and not with_strings:
            continue
        config, model = data / "mdx_c_configs" / config_name, folder / name
        try:
            if not config.is_file():
                urllib.request.urlretrieve(f"{source}/{config_name}", str(config))
                # UVR needs this setting spelled out for the strings model.
                text = config.read_text()
                if name == STRINGS_MODEL and "zero_dc" not in text:
                    config.write_text(re.sub(r"(?m)^model:[ \t]*$", "model:\n  zero_dc: true", text))
            if not model.is_file():
                print(f"Downloading the {what} model ({size}, first time only)...", flush=True)
                part = model.with_name(model.name + ".part")
                urllib.request.urlretrieve(f"{source}/{name}", str(part))
                os.replace(part, model)
        except OSError as error:
            fail(f"The {what} model could not be downloaded: {error}")
        # UVR knows a model by the MD5 of its last 10,000 KiB; this file tells it which settings to use.
        with open(model, "rb") as stream:
            tail = 10000 * 1024
            if model.stat().st_size > tail:
                stream.seek(-tail, os.SEEK_END)
            card = data / (hashlib.md5(stream.read()).hexdigest() + ".json")
        if not card.is_file():
            card.write_text(json.dumps({"config_yaml": config_name, "is_roformer": True,
                                        "model_type": "BS-Roformer", "is_karaoke": False}))


# The order the stems are numbered in.
STEM_ORDER = ("Keys", "Vocals", "Synth", "Guitar", "Drums", "Bass",
              "Strings", "Brass", "Woodwinds", "Unsorted Orchestra", "Other")


def stem_file(folder, stem):
    matches = [p for p in Path(folder).iterdir() if p.is_file() and p.name.endswith(f"_({stem}).wav")]
    if len(matches) != 1:
        fail(f"Expected one '{stem}' file in {folder}, found {len(matches)}.")
    return matches[0]


def combine(first, second, out_path, subtract=False):
    """Adds two files of the same length, or subtracts the second from the first.
    (amix ignores the sign of a weight, so to subtract, the second file is
    inverted first.)"""
    if not shutil.which("ffmpeg"):
        fail("ffmpeg was not found. Run the link2stems setup again.")
    graph = "amix=inputs=2:normalize=0"
    if subtract:
        graph = "[1:a]aeval='-val(ch)':c=same[inverted];[0:a][inverted]" + graph
    command = ["ffmpeg", "-v", "error", "-y", "-i", str(first), "-i", str(second),
               "-filter_complex", graph,
               "-c:a", "pcm_f32le", str(out_path)]
    if subprocess.run(command).returncode != 0:
        fail("ffmpeg could not combine two files.")
    return Path(out_path)


def loud(path, level=-30):
    """How long a file is above a level: seconds, and the share of its length."""
    result = subprocess.run(["ffmpeg", "-hide_banner", "-nostats", "-i", str(path),
                             "-af", f"silencedetect=noise={level:.1f}dB:d=0.1", "-f", "null", "-"],
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    text = result.stdout.decode("utf-8", "replace")
    found = re.search(r"Duration: (\d+):(\d+):([\d.]+)", text)
    if not found:
        return float("inf"), 1.0   # could not measure: keep the stem
    total = int(found.group(1)) * 3600 + int(found.group(2)) * 60 + float(found.group(3))
    seconds = total - sum(float(x) for x in re.findall(r"silence_duration: ([\d.]+)", text))
    return seconds, seconds / max(total, 0.001)


def top_level(path):
    """The level of a file's loudest 5 seconds, in dB."""
    result = subprocess.run(["ffmpeg", "-hide_banner", "-nostats", "-i", str(path), "-af",
                             "asetnsamples=4410,astats=metadata=1:reset=1,"
                             "ametadata=print:key=lavfi.astats.Overall.RMS_level:file=-", "-f", "null", "-"],
                            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    levels = sorted((float(x) for x in re.findall(r"RMS_level=(-?[\d.]+)", result.stdout.decode("utf-8", "replace"))),
                    reverse=True)[:50]
    return sum(levels) / len(levels) if levels else 0.0   # could not measure: keep the stem


def skip_silence(song, folder):
    """Returns a copy of the song without the silence at its start, or the song
    itself when it has none."""
    probe = subprocess.run(["ffmpeg", "-hide_banner", "-nostats", "-t", "120", "-i", str(song),
                            "-af", "silencedetect=noise=-35dB:d=0.02", "-f", "null", "-"],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    text = probe.stdout.decode("utf-8", "replace")
    found = re.search(r"silence_start: (-?[\d.]+)[\s\S]*?silence_end: ([\d.]+)", text)
    if not found or float(found.group(1)) > 0.01 or float(found.group(2)) <= 0.03:
        return song
    skip = f"{float(found.group(2)):.3f}"
    codec = re.search(r"Audio: (pcm_\w+)", text)
    folder.mkdir(parents=True, exist_ok=True)
    trimmed = folder / f"{song.stem}.wav"
    if subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(song), "-ss", skip,
                       "-c:a", codec.group(1) if codec else "pcm_f32le", str(trimmed)]).returncode != 0:
        fail("ffmpeg could not cut the silence from the start.")
    print(f"  Skipped {skip} s of silence at the start")
    return trimmed


def split_song(cfg, song, skip_empty=False, no_vocal=False, orch_split=False, orch_only=False, only=(), tags=(), no_synth=False, to=None):
    if not Path(cfg["engineDir"], "uvr6").is_dir():
        fail(f"The separation engine was not found in {cfg['engineDir']}. Run the link2stems setup again.")
    base = song.stem if to is None else "Song"
    # The tags go in the folder's name, so splitting a song again another way keeps both.
    folder_name = f"{base} ({', '.join(tag.lstrip('-') for tag in tags)})" if tags else base
    out = Path(cfg["stemsDir"]) / folder_name
    # --to: the split is made in a folder of its own and the stems are moved when all of them are
    # ready, so one that fails leaves nothing behind.
    if to is not None:
        if not to or to.startswith("--"):
            fail("--to needs a folder after it.")
        to = Path(to).expanduser().absolute()
        try:
            to.mkdir(parents=True, exist_ok=True)
        except OSError:
            fail(f"The folder '{to}' could not be made.")
        there = [stem for stem in STEM_ORDER if (to / f"{stem}.wav").exists()]
        if there:
            fail(f"'{to}' already has stems in it ({there[0]}.wav). Choose another folder.")
        stage = tempfile.TemporaryDirectory(prefix="link2stems-")
        out = Path(stage.name)
    out.mkdir(parents=True, exist_ok=True)
    started = time.time()

    # Stems from an earlier split are cleared first, so splitting again with other
    # switches leaves nothing stale behind.
    names = "|".join(STEM_ORDER)
    old_stem = re.compile(rf"(\d+ ({names}) - {re.escape(base)}|{re.escape(base)} \(({names})\))\.wav(\.asd)?")
    for old in out.iterdir():
        if old_stem.fullmatch(old.name):
            old.unlink()

    def save(path, stem):
        shutil.move(str(path), str(out / f"{base} ({stem}).wav"))

    def start_clock(line):
        """Shows a line with the time since the split started ticking at its end.
        Returns the function that stops it."""
        if not sys.stdout.isatty():
            print(line, flush=True)
            return lambda: None
        done = threading.Event()

        def tick():
            while True:
                minutes, seconds = divmod(int(time.time() - split_started), 60)
                print(f"\r{line}  {minutes}:{seconds:02d} ", end="", flush=True)
                if done.wait(0.5):
                    return

        clock = threading.Thread(target=tick, daemon=True)
        clock.start()

        def stop():
            done.set()
            clock.join()
            print(flush=True)
        return stop

    with tempfile.TemporaryDirectory(prefix="link2stems-") as work:
        work = Path(work)

        def step(number, label, model, input_path):
            number += first_step
            folder = work / f"step{number}"
            stop_clock = start_clock(f"  {number}/{step_count}  {label}")
            try:
                run_model(cfg, model, input_path, folder)
            finally:
                stop_clock()
            return folder

        step_count = 3 if no_synth else 4
        if orch_split:
            with_strings = not only or "Strings" in only
            step_count = (3 if orch_only else 7 if no_synth else 9) + with_strings
            get_orchestra_models(cfg, with_strings)
        # The voice is taken out by a model of its own, which is one more step.
        if not no_vocal and not orch_only:
            step_count += 1
        print(f"Splitting: {song.name}")
        pace_key = "orchonly" if orch_only else str(step_count)
        # The time estimate comes from how long the last split with the same number of steps took on
        # this computer, with half as much again added. Until there has been one, it is a cautious guess.
        timing_file = HERE / "link2stems.timing.json"
        try:
            pace = json.loads(timing_file.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            pace = {}
        text = subprocess.run(["ffmpeg", "-hide_banner", "-i", str(song)], stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT).stdout.decode("utf-8", "replace")
        length = re.search(r"Duration: (\d+):(\d+):([\d.]+)", text)
        song_seconds = int(length.group(1)) * 3600 + int(length.group(2)) * 60 + float(length.group(3)) if length else 0
        if song_seconds > 0:
            per_step = pace.get(pace_key, 0) * 1.5 or 0.3
            minutes = max(1, -(-step_count * song_seconds * per_step // 60))
            print(f"  Should take about {minutes:.0f} min (longer if something else is using the graphics card).", flush=True)
        split_started = time.time()
        # --skipempty: silence at the start is cut from the song before it is split,
        # so the stems and the full song all start together where the music starts.
        source = skip_silence(song, work / "trimmed") if skip_empty else song
        # "#" sorts to the top of the folder.
        shutil.copy2(str(source), str(out / f"# Full Song - {base}{source.suffix}"))

        def take_out(source_path, stems, out_path):
            command = ["ffmpeg", "-v", "error", "-y", "-i", str(source_path)]
            for path in stems:
                command += ["-i", str(path)]
            labels = "".join(f"[{i + 1}:a]" for i in range(len(stems)))
            taken = f"{labels}amix=inputs={len(stems)}:normalize=0,aeval='-val(ch)':c=same[taken]"
            if len(stems) == 1:
                taken = "[1:a]aeval='-val(ch)':c=same[taken]"
            command += ["-filter_complex", taken + ";[0:a][taken]amix=inputs=2:normalize=0",
                        "-c:a", "pcm_f32le", str(out_path)]
            if subprocess.run(command).returncode != 0:
                fail("ffmpeg could not take the stems out of the song.")
            return out_path

        def join_sections(leftover):
            """With the sections out, the orchestra model still finds sound, mostly the sections' own
            distant or bright part. Each moment of it goes to the sections playing at that moment,
            by how loud each one is, and never more than half as loud as the section itself.
            A section heard for under 3% of the song is taken for stray sound and joins the
            leftover first, and so does one the tags say is not in the song.
            Returns the file with what no section claimed."""
            playing, stray = [], []
            for name in sections:
                path = out / f"{base} ({name}).wav"
                wanted = not only or name in only
                if not wanted or loud(path, level - 15)[1] < 0.03:
                    leftover = combine(leftover, path, work / f"with-{name}.wav")
                    path.unlink()
                    if wanted:
                        stray.append(name)
                else:
                    playing.append(path)
            if stray:
                print(f"  Hardly any: {', '.join(stray)} (moved to Unsorted Orchestra)")
            count = len(playing)
            if not count:
                return leftover
            # No model runs here, but on a long song this takes a while.
            stop_clock = start_clock("  Sharing out the rest of the orchestra")

            # Loudness is averaged over 0.6 s so the gain moves too slowly to be heard as static.
            # The average runs 0.3 s (13230 samples) late, so the leftover is held back to match.
            floor = f"{10 ** ((level - 25) / 20):.6f}"
            power = "apad=pad_len=13230,aeval='(val(0)*val(0)+val(1)*val(1))/2':c=mono,aformat=sample_fmts=dblp"
            command = ["ffmpeg", "-v", "error", "-y", "-i", str(leftover)]
            graph = ("aevalsrc='(1-abs(t-0.3)/0.3)/13230':d=0.6:s=44100,aformat=sample_fmts=dblp,"
                     f"asplit={count + 1}" + "".join(f"[k{i}]" for i in range(count + 1)) + ";"
                     f"[0:a]asplit[a][b];[a]adelay=13230S:all=1[r];[b]{power}[p0];[p0][k0]afir=gtype=none[e0];")
            labels, total = "[r]", f"{floor}+2*sqrt(max(val({count + 2}),0))"
            for i, path in enumerate(playing, 1):
                command += ["-i", str(path)]
                graph += f"[{i}:a]{power}[p{i}];[p{i}][k{i}]afir=gtype=none[e{i}];"
                labels += f"[e{i}]"
                total += f"+sqrt(max(val({i + 1}),0))"
            shares, exprs, maps, split = [], [], [], []
            for i in range(1, count + 1):
                exprs += [f"val({ch})*sqrt(max(val({i + 1}),0))/({total})" for ch in (0, 1)]
                shares.append(work / f"share{i}.wav")
                split.append(f"[all{i}]pan=stereo|c0=c{2 * i - 2}|c1=c{2 * i - 1}[s{i}]")
                maps += ["-map", f"[s{i}]", "-c:a", "pcm_f32le", str(shares[-1])]
            graph += (f"{labels}[e0]amerge=inputs={count + 2},aeval='{'|'.join(exprs)}',"
                      f"atrim=start_sample=13230,asetpts=N/SR/TB,asplit={count}"
                      + "".join(f"[all{i}]" for i in range(1, count + 1)) + ";" + ";".join(split))
            if subprocess.run(command + ["-filter_complex", graph] + maps).returncode != 0:
                fail("ffmpeg could not share the leftover orchestra between the sections.")
            for i, path in enumerate(playing, 1):
                os.replace(combine(path, shares[i - 1], work / f"joined{i}.wav"), path)
            unclaimed = take_out(leftover, shares, work / "unclaimed.wav")
            stop_clock()
            return unclaimed

        def save_unsorted(leftover):
            """What is left of the orchestra, with the harp, is saved as Unsorted Orchestra.
            When the tags name one section, it is that section's too."""
            unsorted = combine(join_sections(leftover), harp, work / "unsorted.wav")
            if len(only) != 1:
                return save(unsorted, "Unsorted Orchestra")
            path = out / f"{base} ({only[0]}).wav"
            if path.exists():
                unsorted = combine(path, unsorted, work / "one-section.wav")
            save(unsorted, only[0])

        chain_from, first_step, percussion = source, 0, None
        if orch_split:
            # The model works at 44.1 kHz; the song is brought to that first so its stems can be taken away from it.
            mix = work / "mix.wav"
            if subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(source), "-ar", "44100", "-ac", "2",
                               "-c:a", "pcm_f32le", str(mix)]).returncode != 0:
                fail("ffmpeg could not read the song.")
            level = -20.0
            text = subprocess.run(["ffmpeg", "-hide_banner", "-nostats", "-i", str(mix), "-af", "volumedetect",
                                   "-f", "null", "-"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT
                                  ).stdout.decode("utf-8", "replace")
            found_level = re.search(r"mean_volume: (-?[\d.]+) dB", text)
            if found_level:
                level = float(found_level.group(1))
            sections = {"Strings": "Bowed Strings", "Brass": "Brass", "Woodwinds": "Woodwind"}

            # The large model misses a lot of the strings on some recordings, so a strings model goes first.
            o, strings, no_strings = 0, None, mix
            if with_strings:
                o = 1
                strings = stem_file(step(1, "Strings", STRINGS_MODEL, mix), "Strings")
                no_strings = take_out(mix, [strings], work / "no-strings.wav")

            first = step(o + 1, "Brass, Woodwinds", SECTION_MODEL, no_strings)
            found = [stem_file(first, stem) for stem in sections.values()]
            percussion = stem_file(first, "Percussion")
            # The harp comes out here too, so no later step takes its plucks for a guitar or a synth.
            # It is saved with Unsorted Orchestra.
            harp = stem_file(first, "Harp")
            left = take_out(no_strings, found + [percussion, harp], work / "left.wav")

            # A second pass on what is left finds the sections the louder ones were hiding.
            second = step(o + 2, "Hidden parts", SECTION_MODEL, left)
            more = [stem_file(second, stem) for stem in sections.values()]
            more_harp = stem_file(second, "Harp")
            harp = combine(harp, more_harp, work / "harp.wav")
            for name, one, two in zip(sections, found, more):
                both = combine(one, two, work / f"{name}.wav")
                if name == "Strings" and strings:
                    both = combine(both, strings, work / "all-strings.wav")
                save(both, name)
            if orch_only:
                # The model's kit and percussion outputs overlap, so the kit is only taken once the percussion is out.
                kit = stem_file(second, "Drums")
                rest = take_out(left, more + [more_harp, kit], work / "no-sections.wav")
                save(combine(percussion, kit, work / "drums.wav"), "Drums")
                folder = step(o + 3, "Rest of the orchestra", ORCHESTRA, rest)
                save_unsorted(stem_file(folder, "Orchestra"))
                save(stem_file(folder, "No Orchestra"), "Other")
            else:
                chain_from = take_out(left, more + [more_harp], work / "no-sections.wav")
                first_step = o + 2
        if not orch_only:
            # The voice comes out first, with a model made only for voices: it finds more of it
            # (spoken and shouted lines too) than the four-stem model does. What the four-stem
            # model still takes for a voice in what is left joins the Vocals stem.
            voice = None
            if not no_vocal:
                folder = step(1, "Vocals", VOCALS, chain_from)
                voice, chain_from = stem_file(folder, "Vocals"), stem_file(folder, "Instrumental")
                first_step += 1
            folder = step(1, "Drums, Bass", FOUR_STEM, chain_from)
            save(stem_file(folder, "Bass"), "Bass")
            drums, rest = stem_file(folder, "Drums"), stem_file(folder, "Other")
            # --novocal: what the model took for a voice goes back in with the instruments.
            if no_vocal:
                rest = combine(rest, stem_file(folder, "Vocals"), work / "with-vocals.wav")
            else:
                save(combine(voice, stem_file(folder, "Vocals"), work / "vocals.wav"), "Vocals")

            n = 1
            if orch_split:
                n = 2
                folder = step(2, "Drums clean-up", ORCHESTRA, drums)
                kit = stem_file(folder, "No Orchestra")
                save(combine(kit, percussion, work / "drums.wav") if percussion else kit, "Drums")
                rest = combine(rest, stem_file(folder, "Orchestra"), work / "rest.wav")
            else:
                save(drums, "Drums")

            folder = step(n + 1, "Keys", KEYS, rest)
            save(stem_file(folder, "Keys"), "Keys")
            folder = step(n + 2, "Guitar", GUITAR, stem_file(folder, "No Keys"))
            save(stem_file(folder, "Guitar"), "Guitar")
            rest = stem_file(folder, "No Guitar")

            # --nosynth: the synth is not looked for, so nothing can be taken for one.
            if not orch_split and no_synth:
                save(rest, "Other")
            elif not orch_split:
                folder = step(4, "Synth", SYNTH_FIND, rest)
                save(stem_file(folder, "Synthesizer"), "Synth")
                save(stem_file(folder, "No Synthesizer"), "Other")
            elif no_synth:
                folder = step(5, "Rest of the orchestra", ORCHESTRA, rest)
                save_unsorted(stem_file(folder, "Orchestra"))
                save(stem_file(folder, "No Orchestra"), "Other")
            else:
                # The synth finder and the orchestra finder get the same sound, so neither wins by
                # going first. In each band of pitch at each moment, the Synth stem keeps what the
                # synth finder claimed harder than the orchestra finder did; the rest stays behind
                # for the orchestra. Channels 0-3 are the two claims, 4-5 the synth claim to cut down.
                # The filter's output comes 3072 samples late, which is trimmed off again.
                synth_claim = stem_file(step(5, "Synth", SYNTH_FIND, rest), "Synthesizer")
                orch_claim = stem_file(step(6, "Orchestra", ORCHESTRA_FIND, rest), "Orchestra")
                stop_clock = start_clock("  Deciding between synth and orchestra")

                def claim(first):
                    return "+".join(f"real(b{k},{ch})^2+imag(b{k},{ch})^2"
                                    for k in ("-2", "-1", "+0", "+1", "+2") for ch in (first, first + 1))
                share = f"(st(0,{claim(0)});st(1,{claim(2)});ld(0)*ld(0)/(ld(0)*ld(0)+ld(1)*ld(1)+1e-30))"
                graph = ("[0:a]asplit[s1][s2];[s1][1:a][s2]amerge=inputs=3,apad=pad_len=3072,"
                         f"afftfilt=real='re|re|re|re|re*{share}|re*{share}':imag='im|im|im|im|im*{share}|im*{share}'"
                         ":win_size=4096:overlap=0.75,atrim=start_sample=3072,asetpts=N/SR/TB,"
                         "pan=stereo|c0=c4|c1=c5,aeval='-val(ch)':c=same[synth];"
                         "[2:a][synth]amix=inputs=2:normalize=0:duration=first")
                no_synth = work / "no-synth.wav"
                if subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(synth_claim), "-i", str(orch_claim),
                                   "-i", str(rest), "-filter_complex", graph, "-c:a", "pcm_f32le",
                                   str(no_synth)]).returncode != 0:
                    fail("ffmpeg could not decide between the synth and the orchestra.")
                stop_clock()
                save(combine(rest, no_synth, work / "synth.wav", subtract=True), "Synth")
                folder = step(7, "Rest of the orchestra", ORCHESTRA, no_synth)
                save_unsorted(stem_file(folder, "Orchestra"))
                save(stem_file(folder, "No Orchestra"), "Other")

    if song_seconds > 0 and to is None:
        pace[pace_key] = round((time.time() - split_started) / (step_count * song_seconds), 3)
        try:
            timing_file.write_text(json.dumps(pace), encoding="utf-8")
        except OSError:
            pass

    # A stem above -30 dB for less than a second in total is folded into Other. So is one that
    # never gets going: even its loudest 5 seconds are more than 18 dB quieter than the song.
    full_song = next(p for p in out.iterdir() if p.name.startswith("# Full Song - "))
    stop_clock = start_clock("  Checking the stems")
    song_level = -20.0
    text = subprocess.run(["ffmpeg", "-hide_banner", "-nostats", "-i", str(full_song), "-af", "volumedetect",
                           "-f", "null", "-"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT
                          ).stdout.decode("utf-8", "replace")
    found_level = re.search(r"mean_volume: (-?[\d.]+) dB", text)
    if found_level:
        song_level = float(found_level.group(1))
    empty, faint = [], []
    for stem in STEM_ORDER:
        path = out / f"{base} ({stem}).wav"
        if stem == "Other" or not path.exists():
            continue
        if loud(path)[0] < 1.0:
            empty.append(stem)
        elif top_level(path) < song_level - 18:
            faint.append(stem)
    fold = empty + faint
    if fold:
        other = out / f"{base} (Other).wav"
        merged = out / f"{base} (Other).merging.wav"
        command = ["ffmpeg", "-v", "error", "-y", "-i", str(other)]
        for stem in fold:
            command += ["-i", str(out / f"{base} ({stem}).wav")]
        command += ["-filter_complex", f"amix=inputs={len(fold) + 1}:normalize=0", "-c:a", "pcm_f32le", str(merged)]
        if subprocess.run(command).returncode != 0:
            fail("ffmpeg could not fold the empty stems into Other.")
        os.replace(merged, other)
        for stem in fold:
            (out / f"{base} ({stem}).wav").unlink()
    stop_clock()
    if fold:
        if empty:
            print(f"  Nothing in: {', '.join(empty)} (folded into Other)")
        if faint:
            print(f"  Hardly any: {', '.join(faint)} (folded into Other)")

    present = [stem for stem in STEM_ORDER if (out / f"{base} ({stem}).wav").exists()]
    if to is not None:
        for stem in present:
            try:
                shutil.move(str(out / f"{base} ({stem}).wav"), str(to / f"{stem}.wav"))
            except OSError as error:
                fail(f"{stem}.wav could not be saved in '{to}': {error}")
        stage.cleanup()
        print(f"\nDone in {int(time.time() - started)} s. Stems saved to: {to}")
        return

    # Numbered so the folder sorts in a set order, with the orchestra last.
    for number, stem in enumerate(present, 1):
        os.replace(out / f"{base} ({stem}).wav", out / f"{number:0{len(str(len(present)))}d} {stem} - {base}.wav")

    print(f"\nDone in {int(time.time() - started)} s. Stems saved to: {out}")
    if not os.environ.get("STEMSPLIT_NOOPEN"):
        opener = {"darwin": "open", "win32": "explorer"}.get(sys.platform)
        if opener:
            subprocess.run([opener, str(out)])


HELP = """link2stems

  audiodownload <link>     save a YouTube link's audio as WAV
  videodownload <link>     save a YouTube link as MP4
  stemdownload <link>      download a song and split it into stems
  stemsplit [song name]    split a song you already downloaded (the newest one if no name)

Tags, added after the link or the song name. They can be combined.

  Orchestra:
  --orch         also split the orchestra into Strings, Brass and Woodwinds
  --strings      like --orch, when strings are the only section: all of the orchestra goes to Strings
  --brass        like --orch, when brass is the only section: all of the orchestra goes to Brass
  --woodwinds    like --orch, when woodwinds are the only section: all of it goes to Woodwinds
                 (two of these together keep those two sections)
  --orchonly     only the orchestra and the drums, for music with nothing else in it

  Other:
  --novocal      no Vocals stem, for songs without singing
  --nosynth      no Synth stem, for songs without synths (quicker, and nothing can be taken for a synth)
  --skipempty    cut the silence before the music starts

Example:  stemdownload <link> --brass --novocal

  link2stems uninstall     remove link2stems from this computer"""


def main():
    if len(sys.argv) < 2 or "--help" in sys.argv:
        print(HELP)
        return
    command = sys.argv[1]
    words = sys.argv[2:]
    # --to <folder>: for other programs that split songs with this one.
    to = None
    if "--to" in words:
        at = words.index("--to")
        to = "".join(words[at + 1:at + 2]).strip().strip('"')
        del words[at:at + 2]
    skip_empty = "--skipempty" in words
    no_vocal = "--novocal" in words
    no_synth = "--nosynth" in words
    orch_only = "--orchonly" in words
    # --strings, --brass, --woodwinds: the orchestra split, for a song with only those sections.
    only = [name for name in ("Strings", "Brass", "Woodwinds") if f"--{name.lower()}" in words]
    orch_split = orch_only or bool(only) or "--orch" in words
    switches = ("--orch", "--orchonly", "--strings", "--brass", "--woodwinds", "--novocal", "--nosynth", "--skipempty")
    tags = [switch for switch in switches if switch in words]
    unknown = [word for word in words if word.startswith("--") and word not in switches]
    if unknown:
        fail(f'The tag "{unknown[0]}" doesn\'t exist. Type link2stems --help to see the tags.')
    arg = " ".join(word for word in words if word not in switches).strip().strip('"')
    cfg = load_config()

    if command == "audio":
        get_audio(cfg, arg or ask_link())
    elif command == "video":
        get_video(cfg, arg or ask_link())
    elif command == "split":
        split_song(cfg, resolve_song(cfg, arg), skip_empty, no_vocal, orch_split, orch_only, only, tags, no_synth, to)
    elif command == "stemdownload":
        song = get_audio(cfg, arg or ask_link())
        if song is None or not song.is_file():
            fail("The download finished but its file could not be found, so nothing was split.")
        split_song(cfg, song, skip_empty, no_vocal, orch_split, orch_only, only, tags, no_synth, to)
    else:
        print(HELP)


if __name__ == "__main__":
    main()
