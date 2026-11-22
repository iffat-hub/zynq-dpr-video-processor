`default_nettype none
// Reconfigurable partition (RP) declaration for the static DFX build.
// Every reconfigurable module (fx_*.sv) defines `module pixel_effect` with
// exactly these ports. The static design keeps this cell as a black box;
// build_pynq_video_dfx.tcl fills it with each synthesized module in turn.
//
// Contract: rgb is combinational from the inputs (static registers it).
// Inputs are registered in static logic and aligned with each other:
//   pixel        1-bit frame-store pixel, already 0 outside the active area
//   active_video high for the 640x480 visible area
//   x, y         position of the current visible pixel (0-based)
//   frame        increments once per displayed 60 Hz frame
(* black_box *) module pixel_effect (
    input  wire        clk,
    input  wire        pixel,
    input  wire        active_video,
    input  wire [9:0]  x,
    input  wire [9:0]  y,
    input  wire [7:0]  frame,
    output wire [23:0] rgb
);
endmodule
`default_nettype wire
