`default_nettype none
// Reconfigurable module: swaps black and white inside the visible area.
// Blanking stays black so the HDMI sink sees normal blanking levels.
module pixel_effect (
    input  wire        clk,
    input  wire        pixel,
    input  wire        active_video,
    input  wire [9:0]  x,
    input  wire [9:0]  y,
    input  wire [7:0]  frame,
    output wire [23:0] rgb
);
    assign rgb = {24{active_video & ~pixel}};
endmodule
`default_nettype wire
