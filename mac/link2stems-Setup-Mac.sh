#!/bin/bash
# link2stems setup for macOS
# ==========================
# Sets up four Terminal commands:
#
#   audiodownload <link>   best audio from a YouTube link, as WAV
#   videodownload <link>   H.264 / AAC MP4 (up to 1080p)
#   stemsplit [name|path]  split a song into 7 stems (Drums, Bass, Vocals, Keys,
#                          Guitar, Synth, Other)
#   stemdownload <link>    audiodownload, then stemsplit
#
# Everything it needs is downloaded into its own folder. Running it again
# updates an existing install.
#
# Run it in Terminal:
#   bash link2stems-Setup-Mac.sh
# Options:
#   --dry-run   show what would be done without changing anything
#   --yes       accept the default folders without asking

set -euo pipefail

UVR_TAG="v6.0.1"   # the version this setup was written for
UVR_SOURCE="https://github.com/Anjok07/ultimatevocalremovergui/archive/refs/tags/${UVR_TAG}.tar.gz"
PYTHON_VERSION="3.12"

MODEL_NAMES=(
  "model_scnet_ep_54_sdr_9.8051.ckpt"
  "xlance_key_mss.ckpt"
  "xlance_gtr_mss.ckpt"
  "xlance_orch_mss.ckpt"
  "xlance_orch_mss1.ckpt"
  "xlance_syn_mss1.ckpt"
)
MODEL_URLS=(
  "https://github.com/ZFTurbo/Music-Source-Separation-Training/releases/download/v1.0.13/model_scnet_ep_54_sdr_9.8051.ckpt"
  "https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/key_mss.pth"
  "https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/gtr_mss.pth"
  "https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/orch_mss.pth"
  "https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/orch_mss1.pth"
  "https://huggingface.co/chenxie95/xlance-msr-ckpt/resolve/main/syn_mss1.pth"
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

SCRIPT_DIR="$(cd "$(dirname -- "$0")" 2>/dev/null && pwd || true)"

say()  { printf '%s\n' "$*"; }
stop() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# Asks for a folder, offering a default; "~" is expanded.
ask() {
  local prompt="$1" default="$2" answer=""
  if [ "$ASSUME_YES" -eq 0 ]; then
    if [ -r /dev/tty ] && [ ! -t 0 ]; then
      read -r -p "  $prompt [$default]: " answer < /dev/tty || true
    else
      read -r -p "  $prompt [$default]: " answer || true
    fi
  fi
  answer="${answer:-$default}"
  printf '%s' "${answer/#\~/$HOME}"
}

# Where Ableton Live looks for the user's own samples. The User Library can be moved;
# the newest Live version's settings say where it is.
ableton_stems() {
  local settings name path library="$HOME/Music/Ableton/User Library"
  settings="$(ls -t "$HOME/Library/Preferences/Ableton"/Live*/Library.cfg 2>/dev/null | head -1)"
  if [ -n "$settings" ]; then
    name="$(sed -n '/<UserLibrary>/,/<\/UserLibrary>/s/.*<ProjectName Value="\([^"]*\)".*/\1/p' "$settings" | head -1)"
    path="$(sed -n '/<UserLibrary>/,/<\/UserLibrary>/s/.*<ProjectPath Value="\([^"]*\)".*/\1/p' "$settings" | head -1)"
    if [ -n "$name" ] && [ -n "$path" ]; then library="$path/$name"; fi
  fi
  printf '%s' "$library/Samples/Stems"
}

if [ "$(uname -s)" != "Darwin" ] && [ "$DRY_RUN" -eq 0 ]; then
  stop "This setup is for macOS. Use the Windows line from the README instead."
fi

# When the setup is run straight from the web, link2stems.py is downloaded.
RAW_BASE="https://raw.githubusercontent.com/KaiTownsend/link2stems/main/mac"
TOOL_SOURCE="$SCRIPT_DIR/link2stems.py"
FETCHED_DIR=""
if [ -z "$SCRIPT_DIR" ] || [ ! -f "$TOOL_SOURCE" ]; then
  FETCHED_DIR="$(mktemp -d)"
  trap 'rm -rf "$FETCHED_DIR"' EXIT
  TOOL_SOURCE="$FETCHED_DIR/link2stems.py"
  curl -fsSL -o "$TOOL_SOURCE" "$RAW_BASE/link2stems.py" || stop "link2stems.py is not beside this setup file and could not be downloaded."
fi

say "link2stems setup for macOS"
[ "$DRY_RUN" -eq 1 ] && say "DRY RUN: nothing will be changed."
say ""

# Updating: when link2stems is already set up, suggest the folders it uses now.
DEF_AUDIO="$HOME/link2stems/audio"
DEF_VIDEO="$HOME/link2stems/video"
DEF_STEMS="$HOME/link2stems/stems"
DEF_BIN="$HOME/link2stems/bin"
DEF_ENGINE="$HOME/link2stems/engine"
OLD_BIN="$DEF_BIN"
if have stemsplit; then OLD_BIN="$(dirname "$(command -v stemsplit)")"; fi
# Installs from before the rename keep their answers in stemtools.setup-answers.
OLD_ANSWERS="$OLD_BIN/link2stems.setup-answers"
[ -f "$OLD_ANSWERS" ] || OLD_ANSWERS="$OLD_BIN/stemtools.setup-answers"
if [ -f "$OLD_ANSWERS" ]; then
  say "link2stems is already set up here: updating it."
  # shellcheck disable=SC1090
  . "$OLD_ANSWERS"
  DEF_AUDIO="${SAVED_AUDIO:-$DEF_AUDIO}"
  DEF_VIDEO="${SAVED_VIDEO:-$DEF_VIDEO}"
  DEF_STEMS="${SAVED_STEMS:-$DEF_STEMS}"
  DEF_ENGINE="${SAVED_ENGINE:-$DEF_ENGINE}"
  DEF_BIN="$OLD_BIN"
fi
# The DAW decides the suggested stems folder, so the stems show up in its browser.
DEF_DAW="${SAVED_DAW:-3}"
if [ ! -f "$OLD_ANSWERS" ]; then
  if [ -d "$HOME/Library/Preferences/Ableton" ] || [ -d "$HOME/Music/Ableton" ]; then DEF_DAW=1
  elif ls -d /Applications/Logic\ Pro*.app >/dev/null 2>&1; then DEF_DAW=2
  fi
fi
say "Which DAW do you use? Type its number, or press Return to keep the suggestion."
say "  1  Ableton Live"
say "  2  Logic Pro"
say "  3  Other"
DAW="$(ask 'DAW' "$DEF_DAW")"
case "$DAW" in
  1) DAW_STEMS="$(ableton_stems)" ;;
  2) DAW_STEMS="$HOME/Music/Logic/Stems" ;;
  *) DAW=3; DAW_STEMS="$HOME/link2stems/stems" ;;
esac
# Updating with the same DAW as before keeps the stems folder in use.
if [ ! -f "$OLD_ANSWERS" ] || [ "$DAW" != "${SAVED_DAW:-3}" ]; then DEF_STEMS="$DAW_STEMS"; fi
say ""
say "Where should things go? Press Return to keep the suggestion."
AUDIO_DIR="$(ask 'Downloaded audio' "$DEF_AUDIO")"
VIDEO_DIR="$(ask 'Downloaded video' "$DEF_VIDEO")"
STEMS_DIR="$(ask 'Stems'            "$DEF_STEMS")"
BIN_DIR="$(ask 'Commands'         "$DEF_BIN")"
ENGINE_DIR="$(ask 'Separation engine and models (about 3 GB)' "$DEF_ENGINE")"

SRC_DIR="$ENGINE_DIR/uvr6-src"
VENV_DIR="$ENGINE_DIR/venv"
MODELS_DIR="$ENGINE_DIR/models"
DATA_DIR="$ENGINE_DIR/user-data"
PYTHON="$VENV_DIR/bin/python"
TOOLS_DIR="$ENGINE_DIR/tools"

case "$(uname -m)" in
  arm64|aarch64) ARCH="aarch64" ;;   # Apple Silicon
  *)             ARCH="x86_64"  ;;   # Intel
esac
UV_URL="https://github.com/astral-sh/uv/releases/latest/download/uv-${ARCH}-apple-darwin.tar.gz"
DENO_URL="https://github.com/denoland/deno/releases/latest/download/deno-${ARCH}-apple-darwin.zip"

say ""
say "Folders"
say "  audio    $AUDIO_DIR"
say "  video    $VIDEO_DIR"
say "  stems    $STEMS_DIR"
say "  commands $BIN_DIR"
say "  engine   $ENGINE_DIR"

# ------------------------------------------------------------------- tools ---
# Each tool is downloaded from its publisher into the engine folder; the
# commands put that folder on their own PATH.
say ""
say "Tools"
export PATH="$TOOLS_DIR:$PATH"

# The setup's own copy of uv keeps downloads in two folders in the home folder.
# They are only this setup's to remove later if they were not there before it.
OWN_UV="${SAVED_OWN_UV:-0}"
if have uv; then
  say "  uv: already there"
elif [ "$DRY_RUN" -eq 1 ]; then
  say "  uv: MISSING, would download $UV_URL"
else
  say "  uv: downloading ..."
  if [ ! -e "$HOME/.cache/uv" ] && [ ! -e "$HOME/.local/share/uv" ]; then OWN_UV=1; fi
  mkdir -p "$TOOLS_DIR"
  curl -L --fail -sS "$UV_URL" | tar -xz -C "$TOOLS_DIR" --strip-components=1
  have uv || stop "uv did not unpack as expected."
fi

# On some Macs ~/.cache or ~/.local belongs to the administrator (left by a command run
# with sudo), so uv cannot write there. It then keeps its downloads in the engine folder.
can_write() {
  local folder="$1"
  while [ ! -e "$folder" ]; do folder="$(dirname "$folder")"; done
  [ -d "$folder" ] && [ -w "$folder" ]
}
if ! can_write "$HOME/.cache/uv" || ! can_write "$HOME/.local/share/uv"; then
  export UV_CACHE_DIR="$TOOLS_DIR/uv-cache" UV_PYTHON_INSTALL_DIR="$TOOLS_DIR/uv-python"
  OWN_UV=0
fi

if have deno; then
  say "  deno: already there"
elif [ "$DRY_RUN" -eq 1 ]; then
  say "  deno: MISSING, would download $DENO_URL"
else
  say "  deno: downloading ..."
  mkdir -p "$TOOLS_DIR"
  curl -L --fail -sS -o "$TOOLS_DIR/deno.zip" "$DENO_URL"
  unzip -o -q "$TOOLS_DIR/deno.zip" -d "$TOOLS_DIR"
  rm -f "$TOOLS_DIR/deno.zip"
  have deno || stop "deno did not unpack as expected."
fi

# --------------------------------------------------------- separation engine ---
say ""
say "Stem separator (Ultimate Vocal Remover $UVR_TAG, run from source)"
if [ "$(cat "$SRC_DIR/.link2stems-tag" "$SRC_DIR/.stemtools-tag" 2>/dev/null | head -n 1)" = "$UVR_TAG" ]; then
  say "  source: already there"
elif [ "$DRY_RUN" -eq 1 ]; then
  say "  source: MISSING, would download $UVR_SOURCE"
else
  say "  source: downloading ..."
  rm -rf "$SRC_DIR"
  mkdir -p "$SRC_DIR"
  curl -L --fail -sS "$UVR_SOURCE" | tar -xz -C "$SRC_DIR" --strip-components=1
  [ -d "$SRC_DIR/uvr6" ] || stop "The UVR source did not unpack as expected."
  printf '%s' "$UVR_TAG" > "$SRC_DIR/.link2stems-tag"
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

if [ -x "$TOOLS_DIR/yt-dlp" ] && "$PYTHON" -c "import yt_dlp" >/dev/null 2>&1; then
  say "  yt-dlp: already there"
elif [ "$DRY_RUN" -eq 1 ]; then
  say "  yt-dlp: MISSING, would install it into the Python environment"
else
  say "  yt-dlp: installing ..."
  uv pip install --python "$PYTHON" "yt-dlp[default]"
  ln -sf "$VENV_DIR/bin/yt-dlp" "$TOOLS_DIR/yt-dlp"
fi

if have ffmpeg; then
  say "  ffmpeg: already there"
elif [ "$DRY_RUN" -eq 1 ]; then
  say "  ffmpeg: MISSING, would install it into the Python environment"
else
  say "  ffmpeg: installing ..."
  uv pip install --python "$PYTHON" imageio-ffmpeg
  ln -sf "$("$PYTHON" -c 'import imageio_ffmpeg; print(imageio_ffmpeg.get_ffmpeg_exe())')" "$TOOLS_DIR/ffmpeg"
  have ffmpeg || stop "ffmpeg was not found after installing it."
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
cp "$TOOL_SOURCE" "$BIN_DIR/link2stems.py"
# Files from before the rename.
if [ -f "$BIN_DIR/stemtools.timing.json" ] && [ ! -f "$BIN_DIR/link2stems.timing.json" ]; then
  mv "$BIN_DIR/stemtools.timing.json" "$BIN_DIR/link2stems.timing.json"
fi
rm -f "$BIN_DIR/stemtools.py" "$BIN_DIR/stemtools.config.json" "$BIN_DIR/stemtools.setup-answers" "$BIN_DIR/stemtools.timing.json"
printf 'SAVED_AUDIO=%q\nSAVED_VIDEO=%q\nSAVED_STEMS=%q\nSAVED_ENGINE=%q\nSAVED_OWN_UV=%q\nSAVED_DAW=%q\n' \
  "$AUDIO_DIR" "$VIDEO_DIR" "$STEMS_DIR" "$ENGINE_DIR" "$OWN_UV" "$DAW" > "$BIN_DIR/link2stems.setup-answers"

# Written with Python so that any character in a folder name is escaped correctly.
AUDIO_DIR="$AUDIO_DIR" VIDEO_DIR="$VIDEO_DIR" STEMS_DIR="$STEMS_DIR" SRC_DIR="$SRC_DIR" \
MODELS_DIR="$MODELS_DIR" DATA_DIR="$DATA_DIR" CONFIG="$BIN_DIR/link2stems.config.json" \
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

write_command() {   # write_command <command name> <link2stems.py subcommand>
  local file="$BIN_DIR/$1"
  {
    printf '#!/bin/bash\n'
    printf 'export PATH=%q:"$PATH"\n' "$TOOLS_DIR"
    printf 'exec %q %q %q "$@"\n' "$PYTHON" "$BIN_DIR/link2stems.py" "$2"
  } > "$file"
  chmod +x "$file"
}
write_command audiodownload audio
write_command videodownload video
write_command stemsplit     split
write_command stemdownload  stemdownload

# link2stems --help and link2stems uninstall. It runs as one function, so it can delete its own file.
cat > "$BIN_DIR/link2stems" <<'UNINSTALL'
#!/bin/bash
main() {
  local bin; bin="$(cd "$(dirname -- "$0")" && pwd)" || exit 1
  if [ "${1:-}" != "uninstall" ]; then exec "$bin/stemsplit" --help; fi
  local answers="$bin/link2stems.setup-answers"
  [ -f "$answers" ] || answers="$bin/stemtools.setup-answers"
  if [ ! -f "$answers" ]; then echo "link2stems was not found in $bin."; exit 1; fi
  # shellcheck disable=SC1090
  . "$answers"
  local engine="${SAVED_ENGINE:-}" keep=("${SAVED_AUDIO:-}" "${SAVED_VIDEO:-}" "${SAVED_STEMS:-}")
  case "$engine" in /*) ;; *) echo "The engine folder is not known, so nothing was removed."; exit 1 ;; esac

  # Only folders the setup made itself, and none that holds downloads or stems.
  local folders=() d k safe
  local candidates=("$engine/uvr6-src" "$engine/venv" "$engine/models" "$engine/user-data" "$engine/tools")
  if [ "${SAVED_OWN_UV:-0}" = "1" ]; then candidates+=("$HOME/.cache/uv" "$HOME/.local/share/uv"); fi
  for d in "${candidates[@]}"; do
    [ -d "$d" ] || continue
    safe=1
    for k in "${keep[@]}"; do
      [ -n "$k" ] || continue
      case "${k%/}/" in "${d%/}/"*) safe=0 ;; esac
    done
    [ "$safe" -eq 1 ] && folders+=("$d")
  done

  echo "This removes link2stems from this Mac:"
  echo "  the commands in $bin"
  [ "${#folders[@]}" -gt 0 ] && printf '  %s\n' "${folders[@]}"
  echo "Your downloads and stems stay where they are:"
  printf '  %s\n' "${keep[@]}"
  echo ""
  if [ "${2:-}" != "--yes" ]; then
    local answer=""
    read -r -p "Type y and press Return to go ahead: " answer || true
    if [ "$answer" != "y" ]; then echo "Nothing was removed."; exit 0; fi
  fi

  [ "${#folders[@]}" -gt 0 ] && rm -rf -- "${folders[@]}"
  local name
  for name in audiodownload videodownload stemsplit stemdownload link2stems link2stems.py \
              link2stems.config.json link2stems.timing.json link2stems.setup-answers \
              stemtools.py stemtools.config.json stemtools.timing.json stemtools.setup-answers; do
    rm -f -- "$bin/$name"
  done

  local zshrc="$HOME/.zshrc"
  if [ -f "$zshrc" ] && grep -q -E '# >>> (link2stems|StemTools) >>>' "$zshrc"; then
    awk '/# >>> (link2stems|StemTools) >>>/{skip=1} !skip{print} /# <<< (link2stems|StemTools) <<</{skip=0}' "$zshrc" > "$zshrc.link2stems-tmp" \
      && mv "$zshrc.link2stems-tmp" "$zshrc"
  fi

  # rmdir only removes a folder that is empty.
  cd / || exit 1
  for d in "$engine" "$bin" "${keep[@]}" "$HOME/link2stems" "$HOME/StemTools"; do
    [ -n "$d" ] && [ -d "$d" ] || continue
    rm -f -- "$d/.DS_Store"
    rmdir -- "$d" 2>/dev/null || true
  done
  echo "link2stems is uninstalled."
}
main "$@"; exit
UNINSTALL
chmod +x "$BIN_DIR/link2stems"
say "  written to $BIN_DIR"

# zsh treats the "?" in a YouTube link as a wildcard, so the link commands are
# aliased with "noglob"; the block is replaced if the setup is run again.
ZSHRC="$HOME/.zshrc"
touch "$ZSHRC"
if grep -q -E '# >>> (link2stems|StemTools) >>>' "$ZSHRC"; then
  awk '/# >>> (link2stems|StemTools) >>>/{skip=1} !skip{print} /# <<< (link2stems|StemTools) <<</{skip=0}' "$ZSHRC" > "$ZSHRC.link2stems-tmp"
  mv "$ZSHRC.link2stems-tmp" "$ZSHRC"
fi
{
  printf '%s\n' '# >>> link2stems >>>'
  printf 'export PATH=%q:"$PATH"\n' "$BIN_DIR"
  printf '%s\n' "alias audiodownload='noglob audiodownload'"
  printf '%s\n' "alias videodownload='noglob videodownload'"
  printf '%s\n' "alias stemdownload='noglob stemdownload'"
  printf '%s\n' '# <<< link2stems <<<'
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
say "  all models recognised"

say ""
say "All done. Open a NEW Terminal window and try:  stemdownload <link>"
