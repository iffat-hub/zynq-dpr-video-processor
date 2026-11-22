`default_nettype none
module video_stream_display_dfx_wrapper (
    (* X_INTERFACE_INFO="xilinx.com:signal:clock:1.0 pixel_clk CLK" *)
    (* X_INTERFACE_PARAMETER="XIL_INTERFACENAME pixel_clk, ASSOCIATED_BUSIF s_axis, ASSOCIATED_RESET pixel_resetn, FREQ_HZ 25200000" *)
    input wire pixel_clk,
    (* X_INTERFACE_INFO="xilinx.com:signal:reset:1.0 pixel_resetn RST" *)
    (* X_INTERFACE_PARAMETER="XIL_INTERFACENAME pixel_resetn, POLARITY ACTIVE_LOW" *)
    input wire pixel_resetn,
    (* X_INTERFACE_INFO="xilinx.com:signal:clock:1.0 status_clk CLK" *)
    (* X_INTERFACE_PARAMETER="XIL_INTERFACENAME status_clk, ASSOCIATED_RESET status_resetn, FREQ_HZ 100000000" *)
    input wire status_clk,
    (* X_INTERFACE_INFO="xilinx.com:signal:reset:1.0 status_resetn RST" *)
    (* X_INTERFACE_PARAMETER="XIL_INTERFACENAME status_resetn, POLARITY ACTIVE_LOW" *)
    input wire status_resetn,
    (* X_INTERFACE_INFO="xilinx.com:interface:axis:1.0 s_axis TDATA" *)
    (* X_INTERFACE_PARAMETER="XIL_INTERFACENAME s_axis, TDATA_NUM_BYTES 4, HAS_TREADY 1, HAS_TLAST 1, HAS_TKEEP 0, HAS_TSTRB 0" *)
    input wire [31:0] s_axis_tdata,
    (* X_INTERFACE_INFO="xilinx.com:interface:axis:1.0 s_axis TVALID" *) input wire s_axis_tvalid,
    (* X_INTERFACE_INFO="xilinx.com:interface:axis:1.0 s_axis TLAST" *) input wire s_axis_tlast,
    (* X_INTERFACE_INFO="xilinx.com:interface:axis:1.0 s_axis TREADY" *) output wire s_axis_tready,
    input wire hdmi_hpd,
    input wire fx_decouple,  // from AXI GPIO channel 2 (status_clk domain)
    input wire user_switch,  // asynchronous slide switch, read back in status[3]
    output wire [31:0] status,
    output wire [3:0] leds,
    output wire [23:0] rgb,
    output wire active_video, hsync, vsync
);
    video_stream_display_dfx display (
        .pixel_clk(pixel_clk), .pixel_resetn(pixel_resetn),
        .status_clk(status_clk), .status_resetn(status_resetn),
        .s_axis_tdata(s_axis_tdata), .s_axis_tvalid(s_axis_tvalid),
        .s_axis_tlast(s_axis_tlast), .s_axis_tready(s_axis_tready),
        .hdmi_hpd(hdmi_hpd), .fx_decouple(fx_decouple), .user_switch(user_switch), .status(status), .leds(leds),
        .rgb(rgb), .active_video(active_video), .hsync(hsync), .vsync(vsync)
    );
endmodule
`default_nettype wire
