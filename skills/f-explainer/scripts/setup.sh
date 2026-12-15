#!/usr/bin/env bash
# Idempotent: check required tools, then install (first run) and verify local
# CPU speech (Kokoro + mono MP3 encoder) by synthesizing real audio every run.
# Installs uv and Python under $EXPLAINER_TTS_DIR only; never uses sudo itself.
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

case "${1:-}" in
    -h|--help) printf 'Usage: setup.sh\nTTS location: %s (override with EXPLAINER_TTS_DIR)\n' "$tts_dir"; exit 0 ;;
    '') ;;
    *) fail "unexpected argument: $1" ;;
esac

ensure_tool jq jq jq
ensure_tool curl curl curl
ensure_tool git git git

mkdir -p "$tts_dir"
tts_dir=$(cd "$tts_dir" && pwd)
# mkdir is portable to macOS's Bash 3.2; no flock dependency. Never break a
# possibly active lock automatically. EXIT also releases after failed setup.
lock="$tts_dir/.setup-lock"
waited=0
until mkdir "$lock" 2>/dev/null; do
    [[ $waited -lt 120 ]] || fail "TTS setup is locked: $lock (remove only if its owner has stopped)"
    sleep 2
    waited=$((waited + 2))
done
trap 'rmdir "$lock" 2>/dev/null || true' EXIT

fetch() {
    curl --fail --location --retry 3 --connect-timeout 20 --max-time 600 "$1" -o "$2.part" >&2
    mv "$2.part" "$2"
}
# Keep managed Python and package downloads alongside the local model.
export UV_PYTHON_INSTALL_DIR="$tts_dir/python"
export UV_CACHE_DIR="$tts_dir/cache"
python="$tts_dir/venv/bin/python"
if ! "$python" -c 'import kokoro_onnx, lameenc, numpy; from importlib.metadata import version; assert version("kokoro-onnx") == "0.6.1" and version("lameenc") == "1.9.0"' >/dev/null 2>&1; then
    info "Installing local TTS runtime into $tts_dir"
    uv_bin=$(command -v uv || true)
    if [[ -z "$uv_bin" && -x "$tts_dir/bin/uv" ]]; then uv_bin="$tts_dir/bin/uv"; fi
    if [[ -z "$uv_bin" ]]; then
        fetch https://astral.sh/uv/install.sh "$tts_dir/uv-install.sh"
        UV_INSTALL_DIR="$tts_dir/bin" UV_NO_MODIFY_PATH=1 sh "$tts_dir/uv-install.sh" >&2
        uv_bin="$tts_dir/bin/uv"
    fi
    "$uv_bin" venv --python 3.12 --managed-python --allow-existing "$tts_dir/venv" >&2
    "$uv_bin" pip install --python "$python" 'kokoro-onnx==0.6.1' 'lameenc==1.9.0' >&2
fi
base=https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.1
for asset in kokoro-v1.0.onnx voices-v1.0.bin; do
    [[ -s "$tts_dir/$asset" ]] || fetch "$base/$asset" "$tts_dir/$asset"
done
# If an asset is corrupt, redownload the matched pair once and retry; never
# pretend success.
if ! "$python" "$scripts_dir/tts.py" check "$tts_dir" >&2; then
    info 'Repairing TTS model/voice assets and retrying once.'
    for asset in kokoro-v1.0.onnx voices-v1.0.bin; do fetch "$base/$asset" "$tts_dir/$asset"; done
    "$python" "$scripts_dir/tts.py" check "$tts_dir" >&2
fi
printf 'TTS ready: %s\n' "$tts_dir"
