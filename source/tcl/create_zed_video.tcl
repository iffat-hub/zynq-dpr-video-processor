# ZedBoard (xc7z020clg484-1) version of the reconfigurable video design.
# Same PS/DMA/decoder/frame store/pixel_effect slot as create_pynq_video_dfx.tcl,
# with VGA output instead of HDMI and the built-in PS7 ZedBoard preset (as used
# by the ZedBoard audio project). Builds build/zed_video; implement it with
# build_pynq_video_dfx.tcl, which handles both boards.
#
# Usage: vivado -mode batch -source create_zed_video.tcl
set root [file normalize [file join [file dirname [info script]] ../..]]
set out [file join $root build zed_video]
# VIDEO_BUILD_DIR overrides the output folder (used for per-Vivado-version builds:
# a project made by a newer Vivado cannot be opened by an older one).
if {[info exists ::env(VIDEO_BUILD_DIR)] && $::env(VIDEO_BUILD_DIR) ne ""} { set out [file normalize $::env(VIDEO_BUILD_DIR)] }
set project [file join $out zed_video.xpr]
if {[file exists $project]} { puts "Using existing ZedBoard video project $project"; exit }
create_project zed_video $out -part xc7z020clg484-1
set_property target_language Verilog [current_project]
foreach file {v_decoder.sv hardware/rtl/video_frame_store.sv hardware/rtl/dfx/pixel_effect_bb.sv
    hardware/rtl/video_stream_display_dfx.sv hardware/rtl/video_stream_display_dfx_wrapper.v
    hardware/rtl/zed_vga_out.v} {
    add_files -norecurse [file join $root $file]
}
add_files -fileset constrs_1 [file join $root hardware constraints zedboard_vga.xdc]
update_compile_order -fileset sources_1
create_bd_design video_bd
proc ip {pattern name} {
    set defs [lsort -dictionary [get_ipdefs -all -quiet $pattern]]
    if {![llength $defs]} {error "Missing IP $pattern"}
    create_bd_cell -type ip -vlnv [lindex $defs end] $name
}
proc net {args} {
    set pins {}; foreach name $args {lappend pins [get_bd_pins $name]}
    connect_bd_net {*}$pins
}
proc port {name direction width pin} {
    if {$width>1} {set p [create_bd_port -dir $direction -from [expr {$width-1}] -to 0 $name]
    } else {set p [create_bd_port -dir $direction $name]}
    connect_bd_net $p [get_bd_pins $pin]
}

# PS: ZedBoard DDR/MIO preset (UART1 on MIO 48/49), GP0 master, HP0 for DMA.
ip xilinx.com:ip:processing_system7:* processing_system7_0
set_property CONFIG.preset {ZedBoard} [get_bd_cells processing_system7_0]
foreach interface {DDR FIXED_IO} {
    make_bd_intf_pins_external [get_bd_intf_pins processing_system7_0/$interface]
    set_property name $interface [get_bd_intf_ports ${interface}_0]
}
set_property -dict [list CONFIG.PCW_USE_M_AXI_GP0 {1} CONFIG.PCW_USE_S_AXI_HP0 {1} \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {100.000000} \
    CONFIG.PCW_EN_CLK0_PORT {1} CONFIG.PCW_EN_RST0_PORT {1}] [get_bd_cells processing_system7_0]

ip xilinx.com:ip:xlconstant:* one
set_property -dict {CONFIG.CONST_WIDTH 1 CONFIG.CONST_VAL 1} [get_bd_cells one]
ip xilinx.com:ip:xlconstant:* zero
set_property -dict {CONFIG.CONST_WIDTH 1 CONFIG.CONST_VAL 0} [get_bd_cells zero]

# 640x480@60 pixel clock from the 100 MHz GCLK oscillator (Y9).
ip xilinx.com:ip:clk_wiz:* pixel_clock
set_property -dict [list CONFIG.PRIM_IN_FREQ {100.000} CONFIG.PRIMITIVE {MMCM} \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {25.200} CONFIG.USE_RESET {true} \
    CONFIG.RESET_TYPE {ACTIVE_HIGH} CONFIG.USE_LOCKED {true}] [get_bd_cells pixel_clock]
set p [create_bd_port -dir I -type clk sys_clk]
set_property CONFIG.FREQ_HZ 100000000 $p
connect_bd_net $p [get_bd_pins pixel_clock/clk_in1]
net zero/dout pixel_clock/reset

foreach {name clock auxiliary} {
    reset_system processing_system7_0/FCLK_CLK0 pixel_clock/locked
    reset_pixel pixel_clock/clk_out1 pixel_clock/locked
} {
    ip xilinx.com:ip:proc_sys_reset:* $name
    set_property -dict {CONFIG.C_EXT_RESET_HIGH 0 CONFIG.C_AUX_RESET_HIGH 0} [get_bd_cells $name]
    net $clock $name/slowest_sync_clk
    net processing_system7_0/FCLK_RESET0_N $name/ext_reset_in
    net $auxiliary $name/aux_reset_in
    net one/dout $name/dcm_locked
    net zero/dout $name/mb_debug_sys_rst
}

ip xilinx.com:ip:axi_dma:* axi_dma_0
set_property -dict [list CONFIG.c_include_sg {0} CONFIG.c_include_mm2s {1} CONFIG.c_include_s2mm {0} \
    CONFIG.c_m_axi_mm2s_data_width {32} CONFIG.c_m_axis_mm2s_tdata_width {32} \
    CONFIG.c_include_mm2s_dre {0} CONFIG.c_sg_length_width {23}] [get_bd_cells axi_dma_0]
# Channel 1: status input. Channel 2 (0x41200008): effect decouple output.
ip xilinx.com:ip:axi_gpio:* video_status
set_property -dict {CONFIG.C_GPIO_WIDTH 32 CONFIG.C_ALL_INPUTS 1 CONFIG.C_IS_DUAL 1
    CONFIG.C_GPIO2_WIDTH 1 CONFIG.C_ALL_OUTPUTS_2 1 CONFIG.C_DOUT_DEFAULT_2 0x00000000} [get_bd_cells video_status]
ip xilinx.com:ip:smartconnect:* control_interconnect
set_property -dict {CONFIG.NUM_SI 1 CONFIG.NUM_MI 2} [get_bd_cells control_interconnect]
ip xilinx.com:ip:smartconnect:* memory_interconnect
set_property -dict {CONFIG.NUM_SI 1 CONFIG.NUM_MI 1} [get_bd_cells memory_interconnect]
foreach {source sink} {
    processing_system7_0/M_AXI_GP0 control_interconnect/S00_AXI
    control_interconnect/M00_AXI axi_dma_0/S_AXI_LITE
    control_interconnect/M01_AXI video_status/S_AXI
    axi_dma_0/M_AXI_MM2S memory_interconnect/S00_AXI
    memory_interconnect/M00_AXI processing_system7_0/S_AXI_HP0
} {connect_bd_intf_net [get_bd_intf_pins $source] [get_bd_intf_pins $sink]}
foreach cell {control_interconnect memory_interconnect} {
    net processing_system7_0/FCLK_CLK0 $cell/aclk
    net reset_system/interconnect_aresetn $cell/aresetn
}
net processing_system7_0/FCLK_CLK0 processing_system7_0/M_AXI_GP0_ACLK processing_system7_0/S_AXI_HP0_ACLK \
    axi_dma_0/s_axi_lite_aclk axi_dma_0/m_axi_mm2s_aclk video_status/s_axi_aclk
net reset_system/peripheral_aresetn axi_dma_0/axi_resetn video_status/s_axi_aresetn

ip xilinx.com:ip:axis_data_fifo:* stream_fifo
set_property -dict [list CONFIG.TDATA_NUM_BYTES {4} CONFIG.FIFO_DEPTH {1024} \
    CONFIG.IS_ACLK_ASYNC {1} CONFIG.HAS_TLAST {1} CONFIG.HAS_TKEEP {0} \
    CONFIG.HAS_TSTRB {0} CONFIG.FIFO_MODE {1}] [get_bd_cells stream_fifo]
create_bd_cell -type module -reference video_stream_display_dfx_wrapper video_display
connect_bd_intf_net [get_bd_intf_pins axi_dma_0/M_AXIS_MM2S] [get_bd_intf_pins stream_fifo/S_AXIS]
connect_bd_intf_net [get_bd_intf_pins stream_fifo/M_AXIS] [get_bd_intf_pins video_display/s_axis]
net processing_system7_0/FCLK_CLK0 stream_fifo/s_axis_aclk video_display/status_clk
net reset_system/peripheral_aresetn stream_fifo/s_axis_aresetn video_display/status_resetn
net pixel_clock/clk_out1 stream_fifo/m_axis_aclk video_display/pixel_clk
net reset_pixel/peripheral_aresetn video_display/pixel_resetn
net video_display/status video_status/gpio_io_i
net video_status/gpio2_io_o video_display/fx_decouple
# Slide switch SW0 selects the effect (firmware reads it in status bit 3).
port sw0 I 1 video_display/user_switch
# VGA has no hot-plug detect; report "connected" so LD1 stays lit.
net one/dout video_display/hdmi_hpd

create_bd_cell -type module -reference zed_vga_out vga_out
net video_display/rgb vga_out/rgb
port vga_r O 4 vga_out/vga_r
port vga_g O 4 vga_out/vga_g
port vga_b O 4 vga_out/vga_b
port vga_hsync O 1 video_display/hsync
port vga_vsync O 1 video_display/vsync
port leds O 4 video_display/leds

assign_bd_address -offset 0x40400000 -range 64K -target_address_space \
    [get_bd_addr_spaces processing_system7_0/Data] [get_bd_addr_segs axi_dma_0/S_AXI_LITE/Reg] -force
assign_bd_address -offset 0x41200000 -range 64K -target_address_space \
    [get_bd_addr_spaces processing_system7_0/Data] [get_bd_addr_segs video_status/S_AXI/Reg] -force
source [file join $root hardware tcl video_dma_address.tcl]
validate_bd_design
save_bd_design
set bd [get_files */video_bd.bd]
set_property synth_checkpoint_mode None $bd
generate_target all $bd
add_files -norecurse [make_wrapper -files $bd -top]
set_property top video_bd_wrapper [current_fileset]
update_compile_order -fileset sources_1
set h [open [file join $out create.pass] w]; puts $h "PASS video_bd zedboard"; close $h
close_project
