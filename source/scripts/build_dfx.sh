#!/usr/bin/env bash
# Partial-reconfiguration (DFX) build of the video design with a chosen Vivado
# install, e.g. 2025.2: static design + fx_mono (original) / fx_invert partials.
#
#   bash tools/build_dfx.sh --vivado /path/to/2025.2 [--board pynq|zed] [--mode dfx|auto|full]
#
# --vivado  folder holding Vivado/settings64.sh (or the Vivado folder itself);
#           defaults to $AMD_INSTALL_DIR, then common 2025.2 locations.
# --board   pynq (HDMI, default) or zed (VGA).
# --mode    dfx (default: stop if the license refuses DFX), auto (fall back to
#           full bitstreams), full.
# Output: build/<board>_video_dfx_<version>/dfx/bitstreams, separate from the
# 2026.1 builds because projects are not backward compatible.
set -eo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
board=pynq; mode=dfx; vivado_dir=${AMD_INSTALL_DIR:-}
jobs=${JOBS:-4}
while (($#)); do
    case "$1" in
        --vivado) vivado_dir=${2:?Provide the Vivado install folder}; shift 2 ;;
        --board) board=${2:?pynq or zed}; shift 2 ;;
        --mode) mode=${2:?dfx, auto or full}; shift 2 ;;
        -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown argument: $1" >&2; exit 2 ;;
    esac
done
[[ "$board" == pynq || "$board" == zed ]] || { echo '--board must be pynq or zed' >&2; exit 2; }
[[ "$mode" == dfx || "$mode" == auto || "$mode" == full ]] || { echo '--mode must be dfx, auto or full' >&2; exit 2; }
if [[ -z "$vivado_dir" ]]; then
    for d in "$HOME/Desktop/2025.2" /tools/Xilinx/2025.2 /opt/Xilinx/2025.2 "$HOME/Xilinx/2025.2" \
             /tools/Xilinx/Vivado/2025.2 /opt/Xilinx/Vivado/2025.2; do
        [[ -d "$d" ]] && { vivado_dir=$d; break; }
    done
fi
[[ -n "$vivado_dir" ]] || { echo 'Vivado 2025.2 not found; pass --vivado /path/to/2025.2' >&2; exit 1; }
settings=""
for s in "$vivado_dir/Vivado/settings64.sh" "$vivado_dir/settings64.sh"; do
    [[ -f "$s" ]] && { settings=$s; break; }
done
[[ -n "$settings" ]] || { echo "No settings64.sh under $vivado_dir" >&2; exit 1; }
source "$settings"
command -v vivado >/dev/null || { echo "vivado not on PATH after sourcing $settings" >&2; exit 1; }
version=$(vivado -version | sed -n 's/.*v\([0-9]\{4\}\.[0-9]\+\(\.[0-9]\+\)\?\).*/\1/p' | head -1)
[[ -n "$version" ]] || { echo 'Could not read the Vivado version' >&2; exit 1; }
out="$root/build/${board}_video_dfx_$version"
echo "Vivado $version, board $board, mode $mode -> $out"
cd "$root"
if [[ "$board" == pynq ]]; then
    repo=${DIGILENT_IP_REPO:-$root/build/deps/vivado-library/ip}
    board_repo=${PYNQ_BOARD_REPO:-/home/kaushikv/Documents/backup2/pynq-z2}
    [[ -f "$repo/rgb2dvi/component.xml" ]] || { echo "Digilent rgb2dvi IP missing in $repo; set DIGILENT_IP_REPO." >&2; exit 1; }
    [[ -d "$board_repo" ]] || { echo "PYNQ-Z2 board files missing in $board_repo; set PYNQ_BOARD_REPO." >&2; exit 1; }
    create=(hardware/tcl/create_pynq_video_dfx.tcl -tclargs "$repo" "$board_repo"); xpr=pynq_video_dfx.xpr
else
    create=(hardware/tcl/create_zed_video.tcl); xpr=zed_video.xpr
fi
if [[ -f "$out/$xpr" && ! -f "$out/create.pass" ]]; then
    mv "$out" "${out}_incomplete_$(date +%Y%m%d_%H%M%S)"
fi
mkdir -p "$out"
export VIDEO_BUILD_DIR="$out" DFX_MODE="$mode"
vivado -mode batch -nojournal -log "$out/create.log" -source "${create[@]}"
vivado -mode batch -nojournal -log "$out/build_dfx.log" \
    -source hardware/tcl/build_pynq_video_dfx.tcl -tclargs "$out/$xpr" "$jobs"
[[ -s "$out/build.pass" ]] || { echo "Build did not pass; see $out/build_dfx.log" >&2; exit 1; }
python3 -I - "$out/video_dfx.xsa" "$out/dfx/bitstreams/ps7_init.tcl" <<'PY'
import sys, zipfile
xsa, dest = sys.argv[1:]
with zipfile.ZipFile(xsa) as z:
    name = next(n for n in z.namelist() if n.endswith('ps7_init.tcl'))
    open(dest, 'wb').write(z.read(name))
PY
built=$(cat "$out/dfx/bitstreams/MODE")
echo
echo "Build complete ($built mode): $out/dfx/bitstreams"
ls -l "$out/dfx/bitstreams"
run="BOARD=$board DFX_BUILD=$out AMD_INSTALL_DIR=$vivado_dir bash tools/pynq_dfx.sh"
echo
echo "Start the video (original colours):"
echo "  $run run"
if [[ "$built" == dfx ]]; then
    echo "Swap while it plays (partial reconfiguration):"
    echo "  $run swap invert"
    echo "  $run swap mono"
else
    echo "Switch (full reconfiguration, video restarts):"
    echo "  $run switch invert"
fi
