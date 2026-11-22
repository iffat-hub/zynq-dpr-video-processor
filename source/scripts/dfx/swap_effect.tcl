# XSDB: swap the pixel_effect partition while the static design keeps running.
# Usage: xsdb swap_effect.tcl fx_<name>_partial.bit | --status
#
# 0x41200000  status: [31:8] frames presented, [3] board switch, [2] effect decoupled,
#             [1] page pending, [0] frame valid
# 0x41200008  GPIO channel 2: write 1 = decouple effect, 0 = re-couple
#             (re-coupling takes effect at the next vertical sync)
set STATUS 0x41200000
set DECOUPLE 0x41200008
proc status_word {} { return [lindex [mrd -force -value $::STATUS] 0] }
proc show {} {
    set s [status_word]
    puts [format "status=0x%08x presented=%d switch=%d decoupled=%d pending=%d valid=%d" \
        $s [expr {$s >> 8}] [expr {($s >> 3) & 1}] [expr {($s >> 2) & 1}] [expr {($s >> 1) & 1}] [expr {$s & 1}]]
}
proc wait_decoupled {want} {
    for {set i 0} {$i < 100} {incr i} {
        if {(([status_word] >> 2) & 1) == $want} { return 1 }
        after 5
    }
    return 0
}
connect
targets -set -nocase -filter {name =~ "APU*"}
if {[lindex $argv 0] eq "--status"} { show; disconnect; exit }
set partial [lindex $argv 0]
set coupled_ok 1
if {[catch {
    mwr -force $DECOUPLE 1
    if {![wait_decoupled 1]} { error "status bit 2 did not report decoupled" }
} message]} {
    puts "WARNING: could not decouple through the PS ($message)."
    puts "         Continuing; the screen may glitch for a frame during the swap."
    set coupled_ok 0
}
set before [status_word]
set t0 [clock milliseconds]
puts "Loading partial bitstream [file tail $partial]"
fpga -partial -file $partial
set t1 [clock milliseconds]
if {$coupled_ok} {
    mwr -force $DECOUPLE 0
    if {![wait_decoupled 0]} { puts "WARNING: effect did not re-couple" }
}
puts "Partial reconfiguration took [expr {$t1 - $t0}] ms over JTAG"
set after_word [status_word]
puts [format "Frames presented during swap: %d" [expr {($after_word >> 8) - ($before >> 8)}]]
show
disconnect
