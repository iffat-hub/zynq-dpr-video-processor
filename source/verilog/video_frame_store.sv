`default_nettype none
// Both BRAM ports and page ownership run on pixel_clk. Frames are published
// only at VBLANK. The AXIS clock crossing precedes the decoder, in vendor IP.
module video_frame_store #(
    parameter integer WIDTH=640, HEIGHT=480,
    parameter integer H_FRONT=16, H_SYNC=96, H_BACK=48,
    parameter integer V_FRONT=10, V_SYNC=2, V_BACK=33,
    parameter integer REPEAT=6
) (
    input wire pixel_clk, resetn,
    input wire pixel, pixel_valid,
    output wire pixel_ready,
    input wire status_clk, status_resetn,
    input wire hdmi_hpd,
    output wire [31:0] status,
    output wire [3:0] leds,
    output wire [23:0] rgb,
    output logic active_video, hsync, vsync
);
    localparam integer SIZE=WIDTH*HEIGHT;
    localparam integer AW=$clog2(2*SIZE);
    localparam integer HT=WIDTH+H_FRONT+H_SYNC+H_BACK;
    localparam integer VT=HEIGHT+V_FRONT+V_SYNC+V_BACK;
    localparam integer CW=$clog2(HT), YW=$clog2(VT);
    localparam integer RW=REPEAT>1 ? $clog2(REPEAT) : 1;
    (* ram_style="block" *) logic [0:0] memory [0:2*SIZE-1];
    logic [CW-1:0] x;
    logic [YW-1:0] y;
    logic [AW-1:0] write_offset, read_offset;
    logic front_page, write_page, pending, front_valid;
    logic [RW-1:0] repeats;
    logic read_pixel;
    logic [23:0] presented;
    // Preserve all source Gray registers (including the MSB, logically equal
    // to the binary MSB) so the implementation CDC constraints cover 24 bits.
    (* DONT_TOUCH="TRUE" *) logic [23:0] present_gray;
    wire raw_active = x < CW'(WIDTH) && y < YW'(HEIGHT);
    wire [AW-1:0] write_address = write_offset + (write_page ? AW'(SIZE) : AW'(0));
    wire [AW-1:0] read_address = read_offset + (front_page ? AW'(SIZE) : AW'(0));
    assign pixel_ready = resetn && !pending;
    assign rgb = {24{active_video && read_pixel}};
    always_ff @(posedge pixel_clk) begin
        if (pixel_valid && pixel_ready) memory[write_address] <= pixel;
        if (raw_active) read_pixel <= memory[read_address];
    end
    always_ff @(posedge pixel_clk) begin
        if (!resetn) begin
            x<=0; y<=0; write_offset<=0; read_offset<=0;
            front_page<=0; write_page<=1; pending<=0; front_valid<=0;
            repeats<=0; presented<=0; present_gray<=0;
            active_video<=0; hsync<=1; vsync<=1;
        end else begin
            active_video <= raw_active && front_valid;
            hsync <= !(x >= CW'(WIDTH+H_FRONT) && x < CW'(WIDTH+H_FRONT+H_SYNC));
            vsync <= !(y >= YW'(HEIGHT+V_FRONT) && y < YW'(HEIGHT+V_FRONT+V_SYNC));
            if (x == CW'(HT-1)) begin
                x<=0;
                y<= y == YW'(VT-1) ? YW'(0) : y+1'b1;
            end else x<=x+1'b1;
            if (raw_active)
                read_offset <= read_offset == AW'(SIZE-1) ? AW'(0) : read_offset+1'b1;
            if (pixel_valid && pixel_ready) begin
                if (write_offset == AW'(SIZE-1)) begin write_offset<=0; pending<=1; end
                else write_offset<=write_offset+1'b1;
            end
            if (x == 0 && y == YW'(HEIGHT)) begin
                if (pending && (!front_valid || repeats == RW'(REPEAT-1))) begin
                    front_page<=write_page; write_page<=front_page;
                    front_valid<=1; pending<=0; repeats<=0;
                    presented<=presented+1'b1;
                    present_gray <= ((presented+24'd1)>>1) ^ (presented+24'd1);
                end else if (front_valid && repeats < RW'(REPEAT-1)) repeats<=repeats+1'b1;
            end
        end
    end
    (* ASYNC_REG="TRUE" *) logic [23:0] gray_sync1, gray_sync2;
    (* ASYNC_REG="TRUE" *) logic [1:0] flags_sync1, flags_sync2;
    logic [23:0] presented_status;
    always_ff @(posedge status_clk) begin
        if (!status_resetn) begin
            gray_sync1<=0; gray_sync2<=0; flags_sync1<=0; flags_sync2<=0;
        end else begin
            gray_sync1<=present_gray; gray_sync2<=gray_sync1;
            flags_sync1<={pending,front_valid}; flags_sync2<=flags_sync1;
        end
    end
    for (genvar i=0;i<24;i++) begin : gray_to_binary
        assign presented_status[i]=^gray_sync2[23:i];
    end
    assign status = {presented_status,6'd0,flags_sync2};
    (* ASYNC_REG="TRUE" *) logic [1:0] hpd_sync=0;
    always_ff @(posedge pixel_clk) hpd_sync<={hpd_sync[0],hdmi_hpd};
    assign leds = {presented[4],pending,hpd_sync[1],front_valid};
endmodule
`default_nettype wire
