// S17: two b_* clients (st_fdd = A, st_hdd = B) on st_eport's one b_* port (ui_clk). Each client holds b_valid (and its command) until b_ready;
// one command at a time: the owner is chosen while no command is open and keeps the port until its b_ready. A first when both ask.
// Written for this project.
`timescale 1ns / 1ps
module st_bmux (
    input  wire         clk,
    input  wire         rst,
    input  wire         a_valid, input wire a_we, input wire [26:0] a_addr, input wire [127:0] a_data, output wire a_ready,
    input  wire         b_valid, input wire b_we, input wire [26:0] b_addr, input wire [127:0] b_data, output wire b_ready,
    output wire         o_valid, output wire o_we, output wire [26:0] o_addr, output wire [127:0] o_data, input wire o_ready
);
    reg busy = 1'b0, own = 1'b0;                      // own: 0 = A, 1 = B
    wire sel = busy ? own : !a_valid;                 // free: A if it asks, else B
    assign o_valid = sel ? b_valid : a_valid;
    assign o_we    = sel ? b_we    : a_we;
    assign o_addr  = sel ? b_addr  : a_addr;
    assign o_data  = sel ? b_data  : a_data;
    assign a_ready = o_ready & !sel;
    assign b_ready = o_ready &  sel;
    always @(posedge clk) begin
        if (rst) busy <= 1'b0;
        else if (o_ready) busy <= 1'b0;               // the open command is done
        else if (!busy && o_valid) begin busy <= 1'b1; own <= sel; end
    end
endmodule
