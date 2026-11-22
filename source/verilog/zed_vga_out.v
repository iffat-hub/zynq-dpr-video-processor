`default_nettype none
// ZedBoard VGA: 4-bit resistor DACs per colour. The display's 24-bit rgb uses
// the rgb2dvi channel order ([23:16] red, [15:8] blue, [7:0] green) so effects
// show identical colours on the PYNQ-Z2 HDMI and ZedBoard VGA builds.
// Inputs are already registered and black during blanking.
module zed_vga_out (
    input  wire [23:0] rgb,
    output wire [3:0]  vga_r,
    output wire [3:0]  vga_g,
    output wire [3:0]  vga_b
);
    assign vga_r = rgb[23:20];
    assign vga_b = rgb[15:12];
    assign vga_g = rgb[7:4];
endmodule
`default_nettype wire
