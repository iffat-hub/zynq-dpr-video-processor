`default_nettype none
// Static side of the DFX video design: identical decoder and frame store to
// video_stream_display, followed by a reconfigurable pixel_effect partition.
//
// Decoupling: while fx_decouple (PS GPIO, status_clk domain) is high, the
// static mux shows the plain frame-store pixel and ignores the partition's
// outputs, which are undefined during partial reconfiguration. Decoupling
// takes effect immediately; it is released only at the start of vertical
// sync, so a frame is never shown half by the old and half by the new path.
// status[2] reports the pixel-domain decoupled state back to the PS.
// status[3] is the synchronized user_switch input (board slide switch), which
// firmware can use to choose the effect; tie it low when unused.
module video_stream_display_dfx #(
    parameter integer WIDTH=640, HEIGHT=480,
    parameter integer H_FRONT=16,H_SYNC=96,H_BACK=48,
    parameter integer V_FRONT=10,V_SYNC=2,V_BACK=33,REPEAT=6
) (
    input wire pixel_clk, pixel_resetn, status_clk, status_resetn,
    input wire [31:0] s_axis_tdata,
    input wire s_axis_tvalid, s_axis_tlast,
    output wire s_axis_tready,
    input wire hdmi_hpd,
    input wire fx_decouple,
    input wire user_switch,
    output wire [31:0] status,
    output wire [3:0] leds,
    output logic [23:0] rgb,
    output logic active_video, hsync, vsync
);
    wire [31:0] decoded, store_status;
    wire valid, ready, unused_last;
    wire [23:0] store_rgb;
    wire store_active, store_hsync, store_vsync;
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
        .status(store_status),.leds(leds),.rgb(store_rgb),
        .active_video(store_active),.hsync(store_hsync),.vsync(store_vsync)
    );

    // Raster position for the effect, derived from the aligned store outputs.
    logic [9:0] fx_x, fx_y;
    logic [7:0] fx_frame;
    logic store_active_d, store_vsync_d;
    wire frame_start = store_vsync_d && !store_vsync;   // vsync is active low
    always_ff @(posedge pixel_clk) begin
        if (!pixel_resetn) begin
            fx_x<=0; fx_y<=0; fx_frame<=0; store_active_d<=0; store_vsync_d<=1;
        end else begin
            store_active_d <= store_active;
            store_vsync_d <= store_vsync;
            fx_x <= store_active ? fx_x+1'b1 : 10'd0;
            if (frame_start) begin fx_y<=0; fx_frame<=fx_frame+1'b1; end
            else if (store_active_d && !store_active) fx_y<=fx_y+1'b1;
        end
    end

    wire [23:0] fx_rgb;
    pixel_effect effect (
        .clk(pixel_clk), .pixel(store_rgb[0]), .active_video(store_active),
        .x(fx_x), .y(fx_y), .frame(fx_frame), .rgb(fx_rgb)
    );

    (* ASYNC_REG="TRUE" *) logic [1:0] fx_dec_sync = 2'b11;
    logic fx_decoupled;
    always_ff @(posedge pixel_clk) begin
        fx_dec_sync <= {fx_dec_sync[0], fx_decouple};
        if (!pixel_resetn) fx_decoupled <= 1'b1;
        else if (fx_dec_sync[1]) fx_decoupled <= 1'b1;
        else if (frame_start) fx_decoupled <= 1'b0;
    end

    // One register stage after the partition; syncs are delayed to match.
    always_ff @(posedge pixel_clk) begin
        if (!pixel_resetn) begin
            rgb<=0; active_video<=0; hsync<=1; vsync<=1;
        end else begin
            rgb <= fx_decoupled ? store_rgb : fx_rgb;
            active_video <= store_active;
            hsync <= store_hsync;
            vsync <= store_vsync;
        end
    end

    (* ASYNC_REG="TRUE" *) logic [1:0] fx_state_sync;
    always_ff @(posedge status_clk) begin
        if (!status_resetn) fx_state_sync <= 2'b11;
        else fx_state_sync <= {fx_state_sync[0], fx_decoupled};
    end
    // Asynchronous board input; two flops are enough for a slow slide switch
    // (firmware additionally requires it to be stable across polls).
    (* ASYNC_REG="TRUE" *) logic [1:0] user_sw_sync;
    always_ff @(posedge status_clk) begin
        if (!status_resetn) user_sw_sync <= 2'b00;
        else user_sw_sync <= {user_sw_sync[0], user_switch};
    end
    assign status = {store_status[31:4], user_sw_sync[1], fx_state_sync[1], store_status[1:0]};
endmodule
`default_nettype wire
