// S9: the general DDR2 port e_* (ui_clk) of the ST core, shared by the frame writer st_pixw (client A, its own e_ command
// signals, writes only) and the floppy sector server st_fdd (client B, amiga_sdc style b_* handshake, reads and writes).
// One command at a time: a command that has been started is finished before the other client gets the port. The host's
// arbiter serves e_ after the real-time port c_ (st_mem first), see PLAN risk 7.
// e_* is a MIG-style command port: a command is taken in the clock where e_en and e_rdy are both high; a write carries its
// data with the command (wren = en & write); reads come back in order with e_rd_valid, the data on the shared read bus.
// Written for this project; the B side is the amiga_eport.v pattern.
`timescale 1ns / 1ps
module st_eport (
    input  wire         ui_clk,
    input  wire         ui_rst,
    // client A: st_pixw's e_ signals (it holds address and data until the command is taken)
    input  wire [26:0]  a_addr,
    input  wire [2:0]   a_cmd,
    input  wire         a_en,
    input  wire [127:0] a_data,
    output wire         a_rdy,
    // client B: st_fdd
    input  wire         b_valid,
    input  wire         b_we,
    input  wire [26:0]  b_addr,
    input  wire [127:0] b_data,
    output reg          b_ready = 1'b0,         // one clock: a write was taken / a read's data is in b_rdata
    output reg  [127:0] b_rdata = 128'd0,
    // the host
    output wire [26:0]  e_addr,
    output wire [2:0]   e_cmd,
    output wire         e_en,
    input  wire         e_rdy,
    output wire [127:0] e_wdf_data,
    output wire [15:0]  e_wdf_mask,
    output wire         e_wdf_wren,
    input  wire         e_rd_valid,
    input  wire [127:0] rd_data
);
    localparam P_IDLE = 2'd0, P_ISSUE = 2'd1, P_READ = 2'd2, P_GAP = 2'd3;
    reg  [1:0]   p = P_IDLE;                      // client B's state; B owns the port while p != P_IDLE
    reg  [26:0]  b_a = 27'd0;
    reg  [2:0]   b_c = 3'd0;
    reg  [127:0] b_d = 128'd0;
    wire         ownb = (p != P_IDLE);
    wire         b_en = (p == P_ISSUE);
    assign e_addr     = ownb ? b_a : a_addr;
    assign e_cmd      = ownb ? b_c : a_cmd;
    assign e_en       = ownb ? b_en : a_en;
    assign e_wdf_data = ownb ? b_d : a_data;
    assign e_wdf_mask = 16'h0000;
    assign e_wdf_wren = e_en & (e_cmd == 3'b000);
    assign a_rdy      = ~ownb & e_rdy;

    always @(posedge ui_clk) begin
        b_ready <= 1'b0;
        if (ui_rst) begin
            p <= P_IDLE;
        end else case (p)
        P_IDLE: begin
            // B only starts while A has no command up; a command of A that is up now is finished first
            if (b_valid & ~a_en) begin
                b_a <= b_addr; b_c <= b_we ? 3'b000 : 3'b001; b_d <= b_data; p <= P_ISSUE;
            end
        end
        P_ISSUE: if (e_rdy) begin
            if (b_c == 3'b000) begin b_ready <= 1'b1; p <= P_GAP; end
            else p <= P_READ;
        end
        P_READ: if (e_rd_valid) begin
            b_rdata <= rd_data; b_ready <= 1'b1; p <= P_GAP;
        end
        P_GAP: p <= P_IDLE;                      // the client sees its ready pulse and drops valid
        default: p <= P_IDLE;
        endcase
    end
endmodule
