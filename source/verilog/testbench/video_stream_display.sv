`default_nettype none
module video_stream_display #(
    parameter integer WIDTH=640, HEIGHT=480,
    parameter integer H_FRONT=16,H_SYNC=96,H_BACK=48,
    parameter integer V_FRONT=10,V_SYNC=2,V_BACK=33,REPEAT=6
) (
    input wire pixel_clk, pixel_resetn, status_clk, status_resetn,
    input wire [31:0] s_axis_tdata,
    input wire s_axis_tvalid, s_axis_tlast,
    output wire s_axis_tready,
    input wire hdmi_hpd,
    output wire [31:0] status,
    output wire [3:0] leds,
    output wire [23:0] rgb,
    output wire active_video, hsync, vsync
);
    wire [31:0] decoded;
    wire valid, ready, unused_last;
    v_decoder decoder (
        .clk(pixel_clk),.rst(!pixel_resetn),
        .s_axis_tdata(s_axis_tdata),.s_axis_tvalid(s_axis_tvalid),
        .s_axis_tlast(s_axis_tlast),.s_axis_tready(s_axis_tready),
        .m_axis_tdata(decoded),.m_axis_tvalid(valid),.m_axis_tready(ready),
        .m_axis_tlast(unused_last)
    );
    video_frame_store #(.WIDTH(WIDTH),.HEIGHT(HEIGHT),
        .H_FRONT(H_FRONT),.H_SYNC(H_SYNC),.H_BACK(H_BACK),
        .V_FRONT(V_FRONT),.V_SYNC(V_SYNC),.V_BACK(V_BACK),.REPEAT(REPEAT)) store (
        .pixel_clk(pixel_clk),.resetn(pixel_resetn),
        .pixel(decoded[0]),.pixel_valid(valid),.pixel_ready(ready),
        .status_clk(status_clk),.status_resetn(status_resetn),.hdmi_hpd(hdmi_hpd),
        .status(status),.leds(leds),.rgb(rgb),.active_video(active_video),.hsync(hsync),.vsync(vsync)
    );
endmodule
`default_nettype wire
