#!/bin/bash
# StemTools setup for macOS
# =========================
# Sets up four Terminal commands:
#
#   audiodownload <link>   best audio from a YouTube link, as WAV
#   videodownload <link>   H.264 / AAC MP4 (up to 1080p)
#   stemsplit [name|path]  split a song into 8 stems (Drums, Bass, Vocals, Keys,
#                          Guitar, Orchestra, Synth, Other)
#   stemdownload <link>    audiodownload, then stemsplit
#
# What it installs if missing: yt-dlp, ffmpeg, deno and uv (through Homebrew),
# the Ultimate Vocal Remover 6 source code with its own Python environment, and
# five separation models (about 3 GB in total). Homebrew itself must already be
# installed. Nothing needs sudo.
#
# Run it by double-clicking, or in Terminal:
#   bash StemTools-Setup-Mac.command
# Options:
#   --dry-run   show what would be done without changing anything
#   --yes       accept the default folders without asking

set -euo pipefail

UVR_TAG="v6.0.1"   # the version this setup was written for
UVR_SOURCE="https://github.com/Anjok07/ultimatevocalremovergui/archive/refs/tags/${UVR_TAG}.tar.gz"
PYTHON_VERSION="3.12"

# File names are the ones UVR expects; links come from UVR's own Download Center lists.
MODEL_NAMES=(
  "model_scnet_ep_54_sdr_9.8051.ckpt"
  "xlance_key_mss.ckpt"
  "xlance_gtr_mss.ckpt"
  "xlance_orch_mss.ckpt"
  "xlance_syn_mss.ckpt"
)
MODEL_URLS=(
  "https://github.com/ZFTurbo/Music-Source-Separation-Training/releases/download/v1.0.13/model_scnet_ep_54_sdr_9.8051.ckpt"
  "https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/key_mss.pth"
  "https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/gtr_mss.pth"
  "https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/orch_mss.pth"
  "https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/syn_mss.pth"
)

DRY_RUN=0
ASSUME_YES=0
for option in "$@"; do
  case "$option" in
    --dry-run) DRY_RUN=1 ;;
    --yes)     ASSUME_YES=1 ;;
    *) echo "Unknown option: $option"; exit 2 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

say()  { printf '%s\n' "$*"; }
stop() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# Asks for a folder, offering a default; "~" is expanded.
ask() {
  local prompt="$1" default="$2" answer=""
  if [ "$ASSUME_YES" -eq 0 ]; then
    read -r -p "  $prompt [$default]: " answer || true
  fi
  answer="${answer:-$default}"
  printf '%s' "${answer/#\~/$HOME}"
}

if [ "$(uname -s)" != "Darwin" ] && [ "$DRY_RUN" -eq 0 ]; then
  stop "This setup is for macOS. On Windows use StemTools-Setup-Windows.cmd."
fi
[ -f "$SCRIPT_DIR/stemtools.py" ] || stop "stemtools.py must be in the same folder as this setup file."

say "StemTools setup for macOS"
[ "$DRY_RUN" -eq 1 ] && say "DRY RUN: nothing will be changed."
say ""
say "Where should things go? Press Return to keep the suggestion."
AUDIO_DIR="$(ask 'Downloaded audio' "$HOME/StemTools/audio")"
VIDEO_DIR="$(ask 'Downloaded video' "$HOME/StemTools/video")"
STEMS_DIR="$(ask 'Stems'            "$HOME/StemTools/stems")"
BIN_DIR="$(ask 'Commands'         "$HOME/StemTools/bin")"
ENGINE_DIR="$(ask 'Separation engine and models (about 3 GB)' "$HOME/StemTools/engine")"

SRC_DIR="$ENGINE_DIR/uvr6-src"
VENV_DIR="$ENGINE_DIR/venv"
MODELS_DIR="$ENGINE_DIR/models"
DATA_DIR="$ENGINE_DIR/user-data"
PYTHON="$VENV_DIR/bin/python"

say ""
say "Folders"
say "  audio    $AUDIO_DIR"
say "  video    $VIDEO_DIR"
say "  stems    $STEMS_DIR"
say "  commands $BIN_DIR"
say "  engine   $ENGINE_DIR"

# ---------------------------------------------------------------- Homebrew ---
say ""
say "Download tools"
if ! have brew; then
  for candidate in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$candidate" ]; then eval "$("$candidate" shellenv)"; break; fi
  done
fi
if ! have brew; then
  if [ "$DRY_RUN" -eq 1 ]; then
    say "  Homebrew: MISSING (the real setup would stop here and ask you to install it)"
  else
    stop "Homebrew is needed and was not found. Install it from https://brew.sh, then run this setup again."
  fi
fi

for tool in yt-dlp ffmpeg deno uv; do
  if have "$tool"; then
    say "  $tool: already installed"
  elif [ "$DRY_RUN" -eq 1 ]; then
    say "  $tool: MISSING, would run: brew install $tool"
  else
    say "  $tool: installing ..."
    brew install "$tool"
    have "$tool" || stop "$tool was still not found after 'brew install $tool'."
  fi
done

# --------------------------------------------------------- separation engine ---
say ""
say "Stem separator (Ultimate Vocal Remover $UVR_TAG, run from source)"
if [ -f "$SRC_DIR/.stemtools-tag" ] && [ "$(cat "$SRC_DIR/.stemtools-tag")" = "$UVR_TAG" ]; then
  say "  source: already there"
elif [ "$DRY_RUN" -eq 1 ]; then
  say "  source: MISSING, would download $UVR_SOURCE"
else
  say "  source: downloading ..."
  rm -rf "$SRC_DIR"
  mkdir -p "$SRC_DIR"
  curl -L --fail -sS "$UVR_SOURCE" | tar -xz -C "$SRC_DIR" --strip-components=1
  [ -d "$SRC_DIR/uvr6" ] || stop "The UVR source did not unpack as expected."
  printf '%s' "$UVR_TAG" > "$SRC_DIR/.stemtools-tag"
fi

if [ -x "$PYTHON" ] && "$PYTHON" -c "import torch, yaml, einops" >/dev/null 2>&1; then
  say "  Python environment: already there"
elif [ "$DRY_RUN" -eq 1 ]; then
  say "  Python environment: MISSING, would create it with uv (Python $PYTHON_VERSION, torch and UVR's requirements)"
else
  say "  Python environment: creating (downloads about 1.5 GB) ..."
  uv venv --python "$PYTHON_VERSION" "$VENV_DIR"
  uv pip install --python "$PYTHON" -r "$SRC_DIR/requirements/base.txt" -r "$SRC_DIR/requirements/macos.txt"
fi

for i in "${!MODEL_NAMES[@]}"; do
  name="${MODEL_NAMES[$i]}"
  target="$MODELS_DIR/MDX_Net_Models/$name"
  if [ -f "$target" ]; then
    say "  model $name: already there"
  elif [ "$DRY_RUN" -eq 1 ]; then
    say "  model $name: MISSING, would download"
  else
    say "  model $name: downloading ..."
    mkdir -p "$MODELS_DIR/MDX_Net_Models"
    curl -L --fail -sS -o "$target.part" "${MODEL_URLS[$i]}"
    mv "$target.part" "$target"
  fi
done

# ---------------------------------------------------------------- commands ---
say ""
say "Commands"
if [ "$DRY_RUN" -eq 1 ]; then
  say "  would write audiodownload, videodownload, stemsplit and stemdownload to $BIN_DIR"
  say "  would add $BIN_DIR to PATH in ~/.zshrc"
  say ""
  say "Dry run finished."
  exit 0
fi

mkdir -p "$AUDIO_DIR" "$VIDEO_DIR" "$STEMS_DIR" "$BIN_DIR" "$DATA_DIR"
cp "$SCRIPT_DIR/stemtools.py" "$BIN_DIR/stemtools.py"

# Written with Python so that any character in a folder name is escaped correctly.
AUDIO_DIR="$AUDIO_DIR" VIDEO_DIR="$VIDEO_DIR" STEMS_DIR="$STEMS_DIR" SRC_DIR="$SRC_DIR" \
MODELS_DIR="$MODELS_DIR" DATA_DIR="$DATA_DIR" CONFIG="$BIN_DIR/stemtools.config.json" \
"$PYTHON" - <<'PY'
import json, os
config = {
    "audioDir": os.environ["AUDIO_DIR"],
    "videoDir": os.environ["VIDEO_DIR"],
    "stemsDir": os.environ["STEMS_DIR"],
    "engineDir": os.environ["SRC_DIR"],
    "modelsDir": os.environ["MODELS_DIR"],
    "userDataDir": os.environ["DATA_DIR"],
}
with open(os.environ["CONFIG"], "w", encoding="utf-8") as f:
    json.dump(config, f, indent=2)
PY

write_command() {   # write_command <command name> <stemtools.py subcommand>
  local file="$BIN_DIR/$1"
  {
    printf '#!/bin/bash\n'
    printf 'exec %q %q %q "$@"\n' "$PYTHON" "$BIN_DIR/stemtools.py" "$2"
  } > "$file"
  chmod +x "$file"
}
write_command audiodownload audio
write_command videodownload video
write_command stemsplit     split
write_command stemdownload  stemdownload
say "  written to $BIN_DIR"

# zsh treats the "?" in a YouTube link as a wildcard, so the link commands are
# aliased with "noglob"; the block is replaced if the setup is run again.
ZSHRC="$HOME/.zshrc"
touch "$ZSHRC"
if grep -q '# >>> StemTools >>>' "$ZSHRC"; then
  awk '/# >>> StemTools >>>/{skip=1} !skip{print} /# <<< StemTools <<</{skip=0}' "$ZSHRC" > "$ZSHRC.stemtools-tmp"
  mv "$ZSHRC.stemtools-tmp" "$ZSHRC"
fi
{
  printf '%s\n' '# >>> StemTools >>>'
  printf 'export PATH=%q:"$PATH"\n' "$BIN_DIR"
  printf '%s\n' "alias audiodownload='noglob audiodownload'"
  printf '%s\n' "alias videodownload='noglob videodownload'"
  printf '%s\n' "alias stemdownload='noglob stemdownload'"
  printf '%s\n' '# <<< StemTools <<<'
} >> "$ZSHRC"
say "  PATH and link aliases added to ~/.zshrc"

# ------------------------------------------------------------------- check ---
say ""
say "Checking the separator"
( cd "$SRC_DIR" && "$PYTHON" -m uvr6.cli --models-dir "$MODELS_DIR" --user-data-dir "$DATA_DIR" devices ) || \
  stop "The separator did not start. See the message above."
MODEL_LIST="$( cd "$SRC_DIR" && "$PYTHON" -m uvr6.cli --models-dir "$MODELS_DIR" --user-data-dir "$DATA_DIR" list-models )"
if printf '%s\n' "$MODEL_LIST" | grep -q 'needs setup'; then
  say "$MODEL_LIST"
  stop "UVR does not recognise one of the models (marked 'needs setup' above). Its file may have changed upstream."
fi
say "  all five models recognised"

say ""
say "All done. Open a NEW Terminal window and try:  stemdownload <link>"
