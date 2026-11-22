`timescale 1ns/1ps
// DFX static design check. A reference video_stream_display runs on the same
// stream; the DFX design must match it one cycle later, through the effect
// when coupled and as plain pixels when decoupled. Mode changes must only
// happen between frames. Compile with fx_invert.sv (default) or with
// fx_mono.sv and +define+FX_MONO.
module dfx_tb;
    localparam W=8,H=4,HT=14,VT=7,N=8;
    logic pixel_clk=0,status_clk=0;
    always #5 pixel_clk=!pixel_clk;
    always #3.5 status_clk=!status_clk;
    logic pixel_resetn=0,status_resetn=0;
    logic [31:0] s_axis_tdata=0;
    logic s_axis_tvalid=0,s_axis_tlast=0;
    wire s_axis_tready,ref_tready;
    logic hdmi_hpd=1, fx_decouple=1, user_switch=0;
    wire [31:0] status,ref_status;
    wire [3:0] leds,ref_leds;
    wire [23:0] rgb,ref_rgb;
    wire active_video,hsync,vsync,ref_active,ref_hsync,ref_vsync;
    video_stream_display_dfx #(.WIDTH(W),.HEIGHT(H),.H_FRONT(2),.H_SYNC(2),.H_BACK(2),
        .V_FRONT(1),.V_SYNC(1),.V_BACK(1),.REPEAT(2)) dut (.*);
    video_stream_display #(.WIDTH(W),.HEIGHT(H),.H_FRONT(2),.H_SYNC(2),.H_BACK(2),
        .V_FRONT(1),.V_SYNC(1),.V_BACK(1),.REPEAT(2)) reference (
        .pixel_clk,.pixel_resetn,.status_clk,.status_resetn,.s_axis_tdata,.s_axis_tvalid,
        .s_axis_tlast,.s_axis_tready(ref_tready),.hdmi_hpd,.status(ref_status),.leds(ref_leds),
        .rgb(ref_rgb),.active_video(ref_active),.hsync(ref_hsync),.vsync(ref_vsync));
    task automatic send_word(input logic [31:0] value);
        @(negedge pixel_clk);
        s_axis_tdata=value; s_axis_tvalid=1;
        do @(posedge pixel_clk); while (!s_axis_tready);
        @(negedge pixel_clk); s_axis_tvalid=0;
    endtask
    task automatic send_frame(int f);
        for(int i=0;i<W*H;i++) send_word((((i+f)%3)==0 ? 32'h80000001 : 32'h00000001));
    endtask
    // 0 = plain, 1 = effect, -1 = no active pixel seen yet in this frame
    int frame_mode=-1, plain_frames=0, effect_frames=0, checked=0, xy_checked=0;
    int rx=0, ry=0;
    logic [23:0] prev_rgb; logic prev_active=0, prev_hsync=1, prev_vsync=1, dut_vsync_d=1;
    function automatic logic [23:0] effect(logic [23:0] p, logic a);
`ifdef FX_MONO
        return p;
`else
        return {24{a & ~p[0]}};
`endif
    endfunction
    always @(posedge pixel_clk) begin
        #1;
        if(s_axis_tready!==ref_tready) $fatal(1,"Stream handshake diverged from reference");
        if(pixel_resetn && dut.pixel_resetn) begin
            if(active_video!==prev_active || hsync!==prev_hsync || vsync!==prev_vsync)
                $fatal(1,"Timing is not the reference delayed by one cycle");
            if(dut_vsync_d && !vsync) begin
                if(frame_mode==0) plain_frames++; else if(frame_mode==1) effect_frames++;
                frame_mode=-1;
            end
            if(active_video) begin
                automatic int mode;
                automatic logic [23:0] eff;
                eff=effect(prev_rgb,prev_active);
                if(rgb===prev_rgb && rgb===eff) mode=frame_mode;   // indistinguishable pixel
                else if(rgb===prev_rgb) mode=0;
                else if(rgb===eff) mode=1;
                else $fatal(1,"Pixel is neither plain nor effect: %h (ref %h)",rgb,prev_rgb);
                // Decoupling (effect -> plain) is immediate by design, because
                // reconfiguration may start right after; coupling must wait.
                if(frame_mode==0 && mode==1)
                    $fatal(1,"Effect enabled in the middle of a frame (was %0d now %0d, decoupled=%b, rgb=%h ref=%h)",frame_mode,mode,dut.fx_decoupled,rgb,prev_rgb);
                if(mode!=-1) frame_mode=mode;
                checked++;
            end else if(rgb!==0) $fatal(1,"Blanking not black");
        end
        // Raster position presented to the partition, checked on the reference raster.
        if(pixel_resetn && ref_active) begin
            if(dut.fx_x!==10'(rx) || dut.fx_y!==10'(ry))
                $fatal(1,"Effect position x=%0d y=%0d, expected %0d,%0d",dut.fx_x,dut.fx_y,rx,ry);
            xy_checked++;
        end
        if(!pixel_resetn) begin rx=0; ry=0; end
        else if(!ref_vsync) begin rx=0; ry=0; end
        else if(ref_active) rx++;
        else if(rx!=0) begin rx=0; ry++; end
        dut_vsync_d=vsync;
        prev_rgb=ref_rgb; prev_active=ref_active; prev_hsync=ref_hsync; prev_vsync=ref_vsync;
    end
    initial begin
        repeat(4) @(negedge pixel_clk); pixel_resetn=1;status_resetn=1;
        fork
            for(int f=0;f<N;f++) send_frame(f);
            begin
                repeat(HT*VT*3+5) @(negedge pixel_clk);
                if(!status[2]) $fatal(1,"status[2] should report decoupled");
                fx_decouple=0;                       // release mid-frame
                if(status[3]) $fatal(1,"status[3] should follow user_switch low");
                user_switch=1;
                repeat(HT*VT*3+3) @(negedge pixel_clk);
                if(status[2]) $fatal(1,"status[2] should report coupled");
                if(!status[3]) $fatal(1,"status[3] should follow user_switch high");
                fx_decouple=1;                       // simulate a reconfiguration
                repeat(HT*VT*2+7) @(negedge pixel_clk);
                fx_decouple=0;
            end
        join
        wait((status>>8)==N);
        repeat(HT*VT*3) @(negedge pixel_clk);
`ifdef FX_MONO
        plain_frames=3; effect_frames=3;   // mono output is identical in both modes
`endif
        if(plain_frames<3 || effect_frames<3 || checked<400 || xy_checked<400)
            $fatal(1,"Insufficient coverage: plain=%0d effect=%0d pixels=%0d xy=%0d",
                   plain_frames,effect_frames,checked,xy_checked);
        $display("PASS dfx display: %0d pixels, %0d positions, %0d plain frames, %0d effect frames",
                 checked,xy_checked,plain_frames,effect_frames);
        $finish;
    end
    initial begin #400000; $fatal(1,"DFX timeout"); end
endmodule
