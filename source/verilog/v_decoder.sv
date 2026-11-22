`default_nettype none
// Input TLAST ignored; output TLAST marks a RUN boundary, not a frame.
module v_decoder (
    input wire clk, rst,
    input wire [31:0] s_axis_tdata,
    input wire s_axis_tvalid, s_axis_tlast,
    output wire s_axis_tready,
    input wire m_axis_tready,
    output wire m_axis_tlast, m_axis_tvalid,
    output wire [31:0] m_axis_tdata
);
    logic [30:0] remaining;
    logic colour;
    assign s_axis_tready = !rst && remaining == 0;
    assign m_axis_tvalid = !rst && remaining != 0;
    assign m_axis_tdata = {31'd0, colour};
    assign m_axis_tlast = m_axis_tvalid && remaining == 1;
    always_ff @(posedge clk) begin
        if (rst) begin remaining <= 0; colour <= 0; end
        else if (s_axis_tvalid && s_axis_tready) begin
            remaining <= s_axis_tdata[30:0];
            colour <= s_axis_tdata[31];
        end else if (m_axis_tvalid && m_axis_tready) remaining <= remaining - 1'b1;
    end
endmodule
`default_nettype wire
