#!/usr/bin/env bash
# Drive the reconfigurable video demo over the USB/JTAG cable with XSDB.
# BOARD=pynq (default, HDMI) or BOARD=zed (VGA; tools/zed_video.sh sets it).
# DFX_BUILD=<build folder> selects another build (e.g. from tools/build_dfx.sh);
# AMD_INSTALL_DIR selects the install whose xsdb is used.
#   run [ELF]                 program full_fx_mono.bit, init PS, start video ELF
#   swap mono|invert          DFX: partially reconfigure the effect while video plays
#   switch mono|invert [ELF]  full-bitstream mode: reprogram the whole FPGA with
#                             that effect and restart the video (no DPR license)
#   status                    read the video status word
set -eo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
install_dir=${AMD_INSTALL_DIR:-/home/kaushikv/Desktop/2026.1}
board=${BOARD:-pynq}
case "$board" in
    pynq) bits="$root/build/pynq_video_dfx/dfx/bitstreams"
          default_elf="$root/build/pynq_video_ddr_fixed/video_playback/build/video_playback.elf"
          builder=tools/build_pynq_dfx.sh ;;
    zed)  bits="$root/build/zed_video/dfx/bitstreams"
          default_elf="$root/build/zed_video/video_playback.elf"
          builder=tools/build_zed_video.sh ;;
    *) echo "BOARD must be pynq or zed" >&2; exit 2 ;;
esac
if [[ -n "${DFX_BUILD:-}" ]]; then
    bits="$(realpath -- "$DFX_BUILD")/dfx/bitstreams"; builder=tools/build_dfx.sh
fi
usage() { sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
# xsdb ships with both Vitis and Vivado; use whichever this install has.
xsdb=""
for tool in Vitis Vivado; do
    if [[ -x "$install_dir/$tool/bin/xsdb" ]]; then
        source "$install_dir/$tool/settings64.sh" >/dev/null
        xsdb="$install_dir/$tool/bin/xsdb"; break
    fi
done
[[ -n "$xsdb" ]] || xsdb=$(command -v xsdb || true)
[[ -n "$xsdb" ]] || { echo "xsdb not found under $install_dir; set AMD_INSTALL_DIR" >&2; exit 1; }
mode=$(cat "$bits/MODE" 2>/dev/null || echo unknown)
start() {  # start <full.bit> [ELF]
    local elf; elf=$(realpath -- "${2:-$default_elf}")
    echo "Board: $board  bitstream: $(basename "$1")  ELF: $elf"
    for f in "$1" "$bits/ps7_init.tcl" "$elf"; do
        [[ -s "$f" ]] || { echo "Missing $f (run $builder)" >&2; exit 1; }
    done
    "$xsdb" "$root/tools/dfx/run_video.tcl" "$1" "$bits/ps7_init.tcl" "$elf"
}
case "${1:-}" in
    run) start "$bits/full_fx_mono.bit" "${2:-}" ;;
    switch)
        effect=${2:-}; [[ -n "$effect" ]] || usage
        echo "Full reconfiguration ($mode build): whole FPGA reprogrammed, video restarts."
        start "$bits/full_fx_${effect}.bit" "${3:-}" ;;
    swap)
        effect=${2:-}; [[ -n "$effect" ]] || usage
        if [[ "$mode" != dfx ]]; then
            echo "This build is '$mode' mode (no partial bitstreams; DFX license missing?)." >&2
            echo "Use the switch command instead: switch $effect" >&2
            exit 1
        fi
        partial="$bits/fx_${effect}_partial.bit"
        [[ -s "$partial" ]] || { echo "No partial bitstream $partial" >&2; ls "$bits" >&2; exit 1; }
        "$xsdb" "$root/tools/dfx/swap_effect.tcl" "$partial" ;;
    status)
        "$xsdb" "$root/tools/dfx/swap_effect.tcl" --status ;;
    *) usage ;;
esac
