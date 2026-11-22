#!/usr/bin/env bash
# ZedBoard partial-reconfiguration demo: slide switch SW0 swaps the pixel
# effect (down = original colours, up = inverted) while the VGA video plays.
#
#   bash tools/zed_dfx.sh build [--frames N | --full] [--firmware-only]
#   bash tools/zed_dfx.sh run        program the board over JTAG and start
#   bash tools/zed_dfx.sh status     read the status word
#
# Hardware uses Vivado 2025.2 (DFX is refused by the 2026.1 BASIC license);
# firmware uses Vitis 2026.1 (the 2025.2 Vitis install here is incomplete).
# Override with VIVADO_DFX_DIR and VITIS_DIR (folder containing Vitis/).
set -eo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
install_dir=${VIVADO_DFX_DIR:-/home/kaushikv/Desktop/2025.2}
[[ -f "$install_dir/Vivado/settings64.sh" ]] || { echo "No Vivado under $install_dir; set VIVADO_DFX_DIR" >&2; exit 1; }
vitis_dir=${VITIS_DIR:-/home/kaushikv/Desktop/2026.1}
version=$(basename "$install_dir")
out="$root/build/zed_video_dfx_$version"
bits="$out/dfx/bitstreams"
elf="$out/video_dfx.elf"
cmd=${1:-}; shift || true
case "$cmd" in
build)
    frames=100; hardware=1
    while (($#)); do
        case "$1" in
            --full) frames=0; shift ;;
            --frames) frames=${2:?Provide a positive frame count}; shift 2 ;;
            --firmware-only) hardware=0; shift ;;
            *) echo "Unknown argument: $1" >&2; exit 2 ;;
        esac
    done
    cd "$root"
    if ((hardware)); then
        bash tools/build_dfx.sh --vivado "$install_dir" --board zed --mode dfx
    fi
    [[ "$(cat "$bits/MODE" 2>/dev/null)" == dfx && -s "$bits/fx_invert_partial.bin" && -s "$out/video_dfx.xsa" ]] || {
        echo "No DFX hardware build in $out; run 'build' without --firmware-only." >&2; exit 1; }
    [[ -s build/bad_apple_video.bin && -s build/bad_apple_video.bin.json ]] || {
        echo 'Run tools/encode_video.py to prepare build/bad_apple_video.bin first.' >&2; exit 1; }
    [[ -f "$vitis_dir/Vitis/settings64.sh" ]] || { echo "No Vitis under $vitis_dir; set VITIS_DIR" >&2; exit 1; }
    workspace="$out/vitis_$(date +%Y%m%d_%H%M%S)"
    mkdir -p "$workspace"
    source "$vitis_dir/Vitis/settings64.sh"
    VIDEO_ROOT="$root" VIDEO_WORKSPACE="$workspace" VIDEO_FRAME_LIMIT="$frames" \
    VIDEO_XSA="$out/video_dfx.xsa" VIDEO_FIRMWARE_DIR="$root/firmware/video_dfx" \
    VIDEO_PARTIALS="$bits" PYTHONUNBUFFERED=1 \
        "$vitis_dir/Vitis/bin/vitis" -s "$root/tools/build_video_vitis.py" 2>&1 | tee "$workspace/build_firmware.log"
    built="$workspace/video_playback/build/video_playback.elf"
    [[ -s "$built" ]] || { echo "Firmware build failed; see $workspace/build_firmware.log" >&2; exit 1; }
    ln -sfn "$built" "$elf"
    echo
    echo "ZedBoard DFX build complete."
    echo "  bitstream: $bits/full_fx_mono.bit"
    echo "  firmware:  $(readlink -f "$elf")"
    echo "Next: bash tools/zed_dfx.sh run   (then flip SW0)" ;;
run)
    [[ -e "$elf" ]] || { echo "No firmware; run: bash tools/zed_dfx.sh build" >&2; exit 1; }
    BOARD=zed DFX_BUILD="$out" AMD_INSTALL_DIR="$install_dir" bash "$root/tools/pynq_dfx.sh" run "$elf"
    echo "Flip SW0 (rightmost slide switch): up = inverted, down = original." ;;
status)
    BOARD=zed DFX_BUILD="$out" AMD_INSTALL_DIR="$install_dir" bash "$root/tools/pynq_dfx.sh" status ;;
*) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
