# Dynamic Function eXchange (partial reconfiguration) build for the video design.
# Works for both boards: PYNQ-Z2 HDMI (create_pynq_video_dfx.tcl, xc7z020clg400-1)
# and ZedBoard VGA (create_zed_video.tcl, xc7z020clg484-1). Same die, so the
# default partition rectangle is valid for both.
#
# Usage: vivado -mode batch -source build_pynq_video_dfx.tcl \
#            -tclargs build/pynq_video_dfx/pynq_video_dfx.xpr ?jobs?
#
# 1. Out-of-context synthesis of each reconfigurable module (fx_*.sv).
# 2. Project mode: refresh the block design, export a pre-implementation XSA
#    (for ps7_init / firmware), synthesize the static design with pixel_effect
#    as a black box, and open it with all project constraints applied.
# 3. DFX: implement static + fx_mono, lock static routing, then implement
#    fx_invert in the same partition and verify compatibility (pr_verify).
#
# Outputs in build/pynq_video_dfx/dfx/bitstreams:
#   full_fx_mono.bit           complete device image (static + mono), JTAG
#   full_fx_invert.bit         complete device image (static + invert)
#   fx_<name>_partial.bit/.bin partial images for the effect partition only
#
# The partition rectangle can be overridden with DFX_PBLOCK_SLICES.
#
# DFX_MODE=auto (default) | dfx | full
#   auto: try DFX; if the Vivado license does not cover DFX (BASIC tier), fall
#         back to full mode instead of failing.
#   full: no partial reconfiguration. Each effect is merged into the static
#         netlist and implemented as an ordinary design, giving
#         full_fx_<name>.bit per effect (switch = reprogram + restart video).
# The mode actually built is written to bitstreams/MODE.
if {[llength $argv] < 1} { error "Usage: build_pynq_video_dfx.tcl project.xpr ?jobs?" }
set root [file normalize [file join [file dirname [info script]] ../..]]
set jobs 4
if {[llength $argv] > 1} { set jobs [lindex $argv 1] }
set effects {fx_mono fx_invert}
# Top clock-region row (Y100-Y149) on the right half of the fabric. Snapping
# aligns it to reconfigurable-frame boundaries; BRAM/DSP columns inside the
# rectangle are added automatically so the partition has no holes.
set pblock_slices SLICE_X82Y100:SLICE_X97Y149
if {[info exists ::env(DFX_PBLOCK_SLICES)]} { set pblock_slices $::env(DFX_PBLOCK_SLICES) }
set mode auto
if {[info exists ::env(DFX_MODE)]} { set mode $::env(DFX_MODE) }
if {$mode ni {auto dfx full}} { error "DFX_MODE must be auto, dfx or full" }

set xpr [file normalize [lindex $argv 0]]
# The part is needed before the project is opened (module synthesis comes first).
set h [open $xpr r]; set xpr_text [read $h]; close $h
if {![regexp {<Option Name="Part" Val="([^"]+)"} $xpr_text -> part]} { error "No part in $xpr" }
if {![string match xc7z020* $part]} { error "Unsupported part $part (expected xc7z020 PYNQ-Z2/ZedBoard)" }
puts "Target part: $part, Vivado [version -short], DFX_MODE=$mode"
set out [file dirname $xpr]
set dfx [file join $out dfx]
set reports [file join $dfx reports]
set bitdir [file join $dfx bitstreams]
file delete -force [file join $out build.pass] $bitdir $reports
file mkdir $dfx $reports $bitdir

# ---------------------------------------------------------------- 1. module synthesis
# Done first: only one project can be open, and the static design below stays
# open inside its project so Vivado applies the implementation constraints.
foreach fx $effects {
    create_project -in_memory -part $part
    read_verilog -sv [file join $root hardware rtl dfx $fx.sv]
    synth_design -mode out_of_context -top pixel_effect -part $part
    write_checkpoint -force [file join $dfx rm_$fx.dcp]
    report_utilization -file [file join $reports rm_${fx}_utilization.rpt]
    close_project
}

# ---------------------------------------------------------------- 2. static synthesis
open_project $xpr
if {[get_property PART [current_project]] ne $part} { error "Project part changed while reading $xpr" }
foreach bd [get_files -quiet *.bd] {
    open_bd_design $bd
    foreach cell [get_bd_cells -hier -filter {TYPE == module}] {update_module_reference $cell}
    source [file join $root hardware tcl video_dma_address.tcl]
    validate_bd_design
    save_bd_design
    set_property synth_checkpoint_mode None $bd
    generate_target all $bd
}
update_compile_order -fileset sources_1
# Pre-implementation hardware handoff: PS configuration, address map, ps7_init.
write_hw_platform -fixed -force -file [file join $out video_dfx.xsa]
reset_runs synth_1
launch_runs synth_1 -jobs $jobs
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} { error "Static synthesis failed" }
# Open the synthesized static netlist through the project: unlike opening the
# run's .dcp directly, this applies the board XDC and every IP constraint file
# (PS7, clocking wizards, FIFO, rgb2dvi), exactly as the project impl_1 would.
# Save it with those constraints and close the project, so module checkpoints
# are never added to the project's sources.
open_run synth_1 -name static
write_checkpoint -force [file join $dfx static_synth.dcp]
close_project

# ---------------------------------------------------------------- 3. DFX implementation
proc site_xy {site} {
    if {![regexp {^(.*)_X(\d+)Y(\d+)$} $site -> prefix x y]} { error "Unexpected site name $site" }
    return [list $prefix $x $y]
}
proc pblock_ranges {slice_range} {
    lassign [split $slice_range :] first last
    set gx {}; set gy {}
    foreach site [list $first $last] {
        set tile [get_tiles -of_objects [get_sites $site]]
        lappend gx [get_property GRID_POINT_X $tile]
        lappend gy [get_property GRID_POINT_Y $tile]
    }
    set gx [lsort -integer $gx]; set gy [lsort -integer $gy]
    set ranges [list $slice_range]
    foreach type {RAMB18 RAMB36 DSP48} {
        set xs {}; set ys {}; set prefix ""
        # Match on site name: SITE_TYPE differs (RAMB36_* sites are RAMBFIFO36E1,
        # every other RAMB18_* site is FIFO18E1), which left gaps (DRC HDPR-45).
        foreach site [get_sites -quiet -filter "NAME =~ ${type}_X*"] {
            set tile [get_tiles -of_objects $site]
            set tx [get_property GRID_POINT_X $tile]; set ty [get_property GRID_POINT_Y $tile]
            if {$tx < [lindex $gx 0] || $tx > [lindex $gx 1] || $ty < [lindex $gy 0] || $ty > [lindex $gy 1]} continue
            lassign [site_xy $site] prefix x y
            lappend xs $x; lappend ys $y
        }
        if {[llength $xs]} {
            set xs [lsort -integer $xs]; set ys [lsort -integer $ys]
            lappend ranges "${prefix}_X[lindex $xs 0]Y[lindex $ys 0]:${prefix}_X[lindex $xs end]Y[lindex $ys end]"
        }
    }
    return $ranges
}
proc check_and_report {name reports} {
    report_timing_summary -file [file join $reports ${name}_timing_summary.rpt]
    report_utilization -file [file join $reports ${name}_utilization.rpt]
    if {[llength [get_pblocks -quiet pblock_fx]]} {
        report_utilization -pblocks [get_pblocks pblock_fx] -file [file join $reports ${name}_pblock_utilization.rpt]
    }
    report_drc -file [file join $reports ${name}_drc.rpt]
    report_cdc -file [file join $reports ${name}_cdc.rpt]
    report_clocks -file [file join $reports ${name}_clocks.rpt]
    check_timing -verbose -file [file join $reports ${name}_check_timing.rpt]
    set skew_file [file join $reports ${name}_bus_skew.rpt]
    report_bus_skew -warn_on_violation -file $skew_file
    set h [open $skew_file r]; set skew [read $h]; close $h
    if {[regexp {VIOLATED} $skew]} { error "$name: bus skew failed" }
    if {[llength [get_timing_paths -quiet -delay_type min_max -slack_lesser_than 0 -max_paths 1]]} {
        error "$name: timing failed; see [file join $reports ${name}_timing_summary.rpt]"
    }
}
proc implement {name reports} {
    opt_design
    place_design
    phys_opt_design
    route_design
    check_and_report $name $reports
}
proc write_config {name rp dfx bitdir} {
    write_checkpoint -force [file join $dfx config_${name}_routed.dcp]
    set base [file join $dfx config_$name]
    write_bitstream -force -bin_file $base
    file copy -force $base.bit [file join $bitdir full_$name.bit]
    set partial [glob -nocomplain ${base}_pblock_fx_partial.bit]
    if {[llength $partial] != 1} { error "$name: partial bitstream not written" }
    file copy -force [lindex $partial 0] [file join $bitdir ${name}_partial.bit]
    set partial_bin [glob -nocomplain ${base}_pblock_fx_partial.bin]
    if {[llength $partial_bin] == 1} {
        file copy -force [lindex $partial_bin 0] [file join $bitdir ${name}_partial.bin]
    }
}

set rp_name ""
proc find_partition {} {
    # Once found, look the cell up by its saved path: an emptied (black-boxed)
    # partition in a routed checkpoint no longer reports REF_NAME pixel_effect.
    if {$::rp_name ne ""} {
        set rp [get_cells -quiet $::rp_name]
    } else {
        set rp [get_cells -hier -quiet -filter {REF_NAME == pixel_effect || ORIG_REF_NAME == pixel_effect}]
    }
    if {[llength $rp] != 1} { error "Expected one pixel_effect partition cell ($::rp_name), found: $rp" }
    set ::rp_name [get_property NAME $rp]
    return $rp
}
proc open_static {} {
    open_checkpoint [file join $::dfx static_synth.dcp]
    set clocks [get_clocks -quiet]
    puts "Static design clocks: $clocks"
    if {[llength $clocks] < 3} { error "Implementation constraints were not loaded (clocks: $clocks)" }
    if {![llength [get_ports -quiet sys_clk]]} { error "Missing sys_clk port" }
    set unplaced [get_ports -quiet -filter {PACKAGE_PIN == ""}]
    if {[llength $unplaced]} { error "Pin constraints missing for: $unplaced" }
}
proc source_cdc {root} {
    # Targeted CDC constraints (the project flow applied video_cdc.tcl as an
    # opt_design pre-hook; here the netlist is already linked, so source directly).
    source [file join $root hardware tcl video_cdc.tcl]
    source [file join $root hardware tcl video_dfx_cdc.tcl]
}
proc finish {out bitdir built_mode effects} {
    set h [open [file join $bitdir MODE] w]; puts $h $built_mode; close $h
    set h [open [file join $out build.pass] w]
    puts $h "PASS $built_mode video: [join $effects {, }]"
    close $h
    puts "Build passed in $built_mode mode. Bitstreams: $bitdir"
    foreach f [lsort [glob -directory $bitdir *]] { puts "  [file tail $f]  [file size $f] bytes" }
}

open_static
set rp [find_partition]
puts "Reconfigurable partition: $rp"
if {$mode ne "full"} {
    if {[catch {set_property HD.RECONFIGURABLE true $rp} message]} {
        if {$mode eq "dfx"} { error $message }
        puts "WARNING: DFX is not available with this Vivado license:"
        puts "WARNING:   $message"
        puts "WARNING: Falling back to full-bitstream mode (no partial reconfiguration)."
        set mode full
    } else {
        set mode dfx
    }
}

if {$mode eq "full"} {
    close_design
    foreach fx $effects {
        open_static
        set rp [find_partition]
        # open_run can hand back the in-memory netlist with the previous effect
        # still inserted; empty the slot again before filling it.
        if {![get_property IS_BLACKBOX $rp]} { update_design -cell $rp -black_box }
        read_checkpoint -cell $rp [file join $dfx rm_$fx.dcp]
        source_cdc $root
        implement $fx $reports
        write_checkpoint -force [file join $dfx full_${fx}_routed.dcp]
        write_bitstream -force [file join $bitdir full_$fx.bit]
        close_design
    }
    finish $out $bitdir full $effects
    return
}

read_checkpoint -cell $rp [file join $dfx rm_[lindex $effects 0].dcp]
# Loading a module replaces the cell's contents and invalidates the old handle
# (using it crashed Vivado 2025.2), so look the cell up again after each change.
set rp [find_partition]

create_pblock pblock_fx
add_cells_to_pblock [get_pblocks pblock_fx] $rp
set ranges [pblock_ranges $pblock_slices]
puts "Effect partition ranges: $ranges"
resize_pblock [get_pblocks pblock_fx] -add $ranges
set_property SNAPPING_MODE ON [get_pblocks pblock_fx]
source_cdc $root

set first [lindex $effects 0]
implement $first $reports
write_config $first $rp $dfx $bitdir

# Keep the routed static design, remove the module, lock static placement and routing.
update_design -cell [find_partition] -black_box
lock_design -level routing
write_checkpoint -force [file join $dfx static_routed.dcp]
close_design

set configs [list [file join $dfx config_${first}_routed.dcp]]
foreach fx [lrange $effects 1 end] {
    open_checkpoint [file join $dfx static_routed.dcp]
    set rp [find_partition]
    read_checkpoint -cell $rp [file join $dfx rm_$fx.dcp]
    implement $fx $reports
    write_config $fx $rp $dfx $bitdir
    lappend configs [file join $dfx config_${fx}_routed.dcp]
    close_design
}

# Every configuration must share identical static logic and partition pins.
# The report wording differs between Vivado versions, so fail only on an
# explicit mismatch (or on pr_verify itself raising an error).
pr_verify -full_check -initial [lindex $configs 0] -additional [lrange $configs 1 end] \
    -file [file join $reports pr_verify.rpt]
set h [open [file join $reports pr_verify.rpt] r]; set verify [read $h]; close $h
puts $verify
if {[regexp -nocase {incompatible|not compatible|mismatch|FAIL} $verify]} {
    error "pr_verify failed; see [file join $reports pr_verify.rpt]"
}
finish $out $bitdir dfx $effects
