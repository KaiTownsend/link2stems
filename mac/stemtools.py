#!/usr/bin/env python3
"""StemTools for macOS: audiodownload / videodownload / stemsplit / stemdownload.

Installed by StemTools-Setup-Mac.sh. Folders are read from
stemtools.config.json beside this file. Uses only the standard library; the
separation itself is done by Ultimate Vocal Remover 6 run from source
(python -m uvr6.cli) in the environment this script is started with.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
AUDIO_EXT = {".wav", ".flac", ".mp3", ".m4a", ".aiff", ".aif", ".ogg", ".opus"}

# The separation chain: a 4-stem model takes out Drums, Bass and Vocals, then each
# model below pulls one instrument out of what is left. Every step keeps its
# remainder, so the eight stems still add up to the original mix.
FOUR_STEM = "4S-SCNet-XL-ZFTurbo"
# (model, name of our stem, UVR's name for the stem, UVR's name for the remainder)
STEPS = [
    ("xlance_key_mss.ckpt", "Keys", "Keys", "No Keys"),
    ("xlance_gtr_mss.ckpt", "Guitar", "Guitar", "No Guitar"),
    ("xlance_orch_mss.ckpt", "Orchestra", "Orchestra", "No Orchestra"),
    ("xlance_syn_mss.ckpt", "Synth", "Synthesizer", "No Synthesizer"),
]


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
    path = HERE / "stemtools.config.json"
    if not path.is_file():
        fail(f"Missing {path}. Run the StemTools setup again.")
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def run_ytdlp(args):
    if not shutil.which("yt-dlp"):
        fail("yt-dlp was not found. Run the StemTools setup again.")
    if subprocess.run(["yt-dlp", "--no-playlist", "--no-mtime", *args]).returncode != 0:
        fail("Download failed.")


def get_audio(cfg, url):
    out = Path(cfg["audioDir"])
    out.mkdir(parents=True, exist_ok=True)
    # yt-dlp writes the saved file's path here, so stemdownload splits this song
    # even when it was downloaded before and is not the newest file in the folder.
    with tempfile.TemporaryDirectory(prefix="stemtools-") as tmp:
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
    result = subprocess.run(command, cwd=cfg["engineDir"], env=env,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if result.returncode != 0:
        tail = result.stdout.decode("utf-8", "replace").strip().splitlines()[-15:]
        fail(f"Model '{model}' failed:\n" + "\n".join(tail))


def stem_file(folder, stem):
    matches = [p for p in Path(folder).iterdir() if p.is_file() and p.name.endswith(f"_({stem}).wav")]
    if len(matches) != 1:
        fail(f"Expected one '{stem}' file in {folder}, found {len(matches)}.")
    return matches[0]


def split_song(cfg, song):
    if not Path(cfg["engineDir"], "uvr6").is_dir():
        fail(f"The separation engine was not found in {cfg['engineDir']}. Run the StemTools setup again.")
    base = song.stem
    out = Path(cfg["stemsDir"]) / base
    out.mkdir(parents=True, exist_ok=True)
    started = time.time()

    def save(path, stem):
        shutil.move(str(path), str(out / f"{base} ({stem}).wav"))

    total = len(STEPS) + 1
    with tempfile.TemporaryDirectory(prefix="stemsplit-") as work:
        print(f"Splitting: {song.name}")
        print(f"  1/{total}  Drums, Bass, Vocals", flush=True)
        first = Path(work) / "step1"
        run_model(cfg, FOUR_STEM, song, first)
        for stem in ("Drums", "Bass", "Vocals"):
            save(stem_file(first, stem), stem)
        remainder = stem_file(first, "Other")

        for number, (model, stem, uvr_stem, uvr_rest) in enumerate(STEPS, start=2):
            print(f"  {number}/{total}  {stem}", flush=True)
            folder = Path(work) / f"step{number}"
            run_model(cfg, model, remainder, folder)
            save(stem_file(folder, uvr_stem), stem)
            remainder = stem_file(folder, uvr_rest)
        save(remainder, "Other")

    print(f"\nDone in {int(time.time() - started)} s. Stems saved to: {out}")
    if not os.environ.get("STEMSPLIT_NOOPEN"):
        opener = {"darwin": "open", "win32": "explorer"}.get(sys.platform)
        if opener:
            subprocess.run([opener, str(out)])


def main():
    if len(sys.argv) < 2:
        fail("Commands: audiodownload, videodownload, stemsplit, stemdownload")
    command = sys.argv[1]
    arg = " ".join(sys.argv[2:]).strip().strip('"')
    cfg = load_config()

    if command == "audio":
        get_audio(cfg, arg or ask_link())
    elif command == "video":
        get_video(cfg, arg or ask_link())
    elif command == "split":
        split_song(cfg, resolve_song(cfg, arg))
    elif command == "stemdownload":
        song = get_audio(cfg, arg or ask_link())
        if song is None or not song.is_file():
            fail("The download finished but its file could not be found, so nothing was split.")
        split_song(cfg, song)
    else:
        fail("Commands: audiodownload, videodownload, stemsplit, stemdownload")


if __name__ == "__main__":
    main()
