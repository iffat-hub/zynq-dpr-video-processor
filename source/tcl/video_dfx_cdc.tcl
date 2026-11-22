# Targeted CDC constraints for the two single-bit DFX control synchronizers.
# Sourced by build_pynq_video_dfx.tcl after video_cdc.tcl. Like video_cdc.tcl,
# this bounds only the crossing into stage one; stage one to stage two keeps
# normal setup/hold analysis. No asynchronous clock groups are declared.

# PS GPIO channel 2 (100 MHz) -> fx_dec_sync (pixel clock)
set dec_dst [get_cells -hier -quiet -filter {NAME =~ *fx_dec_sync_reg* && REF_NAME =~ FD*}]
set dec_d [get_pins -quiet -of_objects $dec_dst -filter {REF_PIN_NAME == D}]
set dec_src [get_cells -quiet -of_objects [all_fanin -quiet -flat -startpoints_only $dec_d] \
    -filter {NAME !~ *fx_dec_sync_reg* && REF_NAME =~ FD*}]
puts "DFX decouple CDC: [llength $dec_src] source FFs, [llength $dec_dst] synchronizer FFs"
if {[llength $dec_src] != 1 || [llength $dec_dst] != 2} {
    puts "Source matches: $dec_src"
    puts "Destination matches: $dec_dst"
    error "Expected one GPIO source and two decouple synchronizer flip-flops"
}
set_max_delay -datapath_only 10.0 -from $dec_src -to $dec_dst

# fx_decoupled (pixel clock) -> fx_state_sync (100 MHz) for status[2]
set state_src [get_cells -hier -quiet -filter {NAME =~ *fx_decoupled_reg && REF_NAME =~ FD*}]
set state_dst [get_cells -hier -quiet -filter {NAME =~ *fx_state_sync_reg* && REF_NAME =~ FD*}]
puts "DFX state CDC: [llength $state_src] source FFs, [llength $state_dst] synchronizer FFs"
if {[llength $state_src] != 1 || [llength $state_dst] != 2} {
    puts "Source matches: $state_src"
    puts "Destination matches: $state_dst"
    error "Expected one decoupled-state source and two status synchronizer flip-flops"
}
set_max_delay -datapath_only 10.0 -from $state_src -to $state_dst
