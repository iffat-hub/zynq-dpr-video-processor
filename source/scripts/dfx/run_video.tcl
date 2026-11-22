# XSDB: full configuration + PS init + start the video application.
# Usage: xsdb run_video.tcl full.bit ps7_init.tcl app.elf
lassign $argv bit ps7 elf
connect
targets -set -nocase -filter {name =~ "APU*"}
rst -system
after 1000
targets -set -nocase -filter {name =~ "APU*"}
puts "Programming full bitstream $bit"
fpga -file $bit
source $ps7
ps7_init
# Older ps7_init.tcl files call the post step ps7_post_init; 2026.1 calls it
# ps7_post_config. It enables the PS-PL level shifters, so it must run after
# the FPGA is configured.
if {[llength [info commands ps7_post_config]]} {
    ps7_post_config
} elseif {[llength [info commands ps7_post_init]]} {
    ps7_post_init
} else {
    error "ps7_init.tcl defines neither ps7_post_config nor ps7_post_init"
}
targets -set -nocase -filter {name =~ "*A9*#0"}
rst -processor
puts "Downloading $elf"
dow $elf
con
puts "Video application running. Swap with: bash tools/pynq_dfx.sh swap invert"
disconnect
