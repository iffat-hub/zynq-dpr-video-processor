# The MM2S master needs its own DDR mapping, separate from the CPU's
# AXI-Lite register mappings. Without it SmartConnect returns DECERR.
set video_ddr_segment [get_bd_addr_segs -quiet processing_system7_0/S_AXI_HP0/HP0_DDR_LOWOCM]
set video_dma_space [get_bd_addr_spaces -quiet axi_dma_0/Data_MM2S]
if {[llength $video_ddr_segment] != 1 || [llength $video_dma_space] != 1} {
    error "Expected the video DMA MM2S address space and PS HP0 DDR segment"
}
assign_bd_address -offset 0x00000000 -range 512M -target_address_space \
    $video_dma_space $video_ddr_segment -force
puts "Video DMA: mapped 512 MiB DDR through PS HP0"
