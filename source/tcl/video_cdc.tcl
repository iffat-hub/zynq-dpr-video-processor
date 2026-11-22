# Applied to the synthesized design before implementation, when cells exist.
# Synthesis also names LUTs present_gray_reg[4]_i_2, etc. Select flip-flops
# explicitly: a name wildcard alone counts those combinational helper cells.
set source [get_cells -hier -quiet -filter {NAME =~ *present_gray_reg* && REF_NAME =~ FD*}]
set destination [get_cells -hier -quiet -filter {NAME =~ *gray_sync1_reg* && REF_NAME =~ FD*}]
puts "Presentation-counter CDC: [llength $source] source FFs, [llength $destination] destination FFs"
if {[llength $source] != 24 || [llength $destination] != 24} {
    puts "Source matches: $source"
    puts "Destination matches: $destination"
    error "Expected 24 source and 24 destination Gray-counter flip-flops; CDC constraints were not applied"
}
set_max_delay -datapath_only 10.0 -from $source -to $destination
set_bus_skew 10.0 -from $source -to $destination

# Independent status levels cross from the pixel clock to the PS clock through
# two-stage synchronizers. Bound only the paths into stage one; stage one to
# stage two remains subject to normal 100 MHz setup/hold analysis.
set flag_source [get_cells -hier -quiet -filter {REF_NAME =~ FD* && (NAME =~ */pending_reg || NAME =~ */front_valid_reg)}]
set flag_destination [get_cells -hier -quiet -filter {NAME =~ *flags_sync1_reg* && REF_NAME =~ FD*}]
puts "Status-flag CDC: [llength $flag_source] source FFs, [llength $flag_destination] destination FFs"
if {[llength $flag_source] != 2 || [llength $flag_destination] != 2} {
    puts "Flag source matches: $flag_source"
    puts "Flag destination matches: $flag_destination"
    error "Expected two source and two destination status-flag flip-flops; CDC constraints were not applied"
}
set_max_delay -datapath_only 10.0 -from $flag_source -to $flag_destination
