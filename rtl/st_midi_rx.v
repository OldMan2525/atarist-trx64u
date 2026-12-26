// S20: the ST's MIDI OUT -> the application (USB MIDI). The line of atarist_m65's MIDI ACIA (midi_txd, 31250 baud 8N1) is read in MACHINE time:
// the bit counter runs on the machine's clock enable (`ce`, st_ce), a bit is 1024 machine clocks (acia.v: 32 MHz / 64 / 16). So a memory stall, the
// catch-up after it or a Freeze in the middle of a byte moves the receiver with the sender and never damages a byte.
// The bytes cross into cpu_clk through a FIFO of 2^AW bytes (one RAMB18 at AW = 11: 650 ms of a full MIDI stream while the application is busy).
// A byte that finds the FIFO full is lost and sets `ovf` (until ovf_clr_tgl changes). A byte with a bad stop bit is dropped. Written for this project.
`timescale 1ns / 1ps
module st_midi_rx #(
    parameter integer AW = 11
) (
    input  wire        clk,                          // the base clock
    input  wire        rst,
    input  wire        ce,                           // this base edge is a machine edge
    input  wire        rxd,                          // midi_txd (a flop of the machine clock = the base clock's net)
    input  wire        rclk,                         // cpu_clk
    input  wire        rrst,
    input  wire        pop,                          // rclk: take the byte `data` out
    input  wire        ovf_clr_tgl,                  // rclk: a change clears ovf
    output wire [7:0]  data,
    output wire        empty,
    output reg         ovf = 1'b0                    // clk, quasi static
);
    reg         rx_q = 1'b1;
    reg         run = 1'b0;
    reg [9:0]   cnt = 10'd0;                         // machine clocks left in this bit
    reg [3:0]   n = 4'd0;                            // 0 start bit, 1..8 data, 9 stop bit
    reg [7:0]   sh = 8'd0;
    reg         wr = 1'b0;
    wire        full;
    (* ASYNC_REG = "TRUE" *) reg [2:0] oc = 3'b000;
    always @(posedge clk) begin
        wr <= 1'b0;
        oc <= {oc[1:0], ovf_clr_tgl};
        if (rst) begin rx_q <= 1'b1; run <= 1'b0; ovf <= 1'b0; end
        else begin
            if (ce) begin
                rx_q <= rxd;
                if (!run) begin
                    if (!rx_q) begin run <= 1'b1; cnt <= 10'd511; n <= 4'd0; end      // the middle of the start bit is half a bit away
                end else if (cnt != 10'd0) cnt <= cnt - 10'd1;
                else begin
                    cnt <= 10'd1023;
                    n <= n + 4'd1;
                    if (n == 4'd0) begin if (rx_q) run <= 1'b0; end                   // no start bit: a glitch
                    else if (n != 4'd9) sh <= {rx_q, sh[7:1]};
                    else begin run <= 1'b0; wr <= rx_q; end
                end
            end
            if (wr & full) ovf <= 1'b1;
            else if (oc[2] ^ oc[1]) ovf <= 1'b0;
        end
    end
    st_afifo_rr #(.W(8), .AW(AW)) u_ff (.wclk(clk), .wrst(rst), .wr(wr), .wdata(sh), .full(full), .afull(),
        .rclk(rclk), .rrst(rrst), .rd(pop), .rdata(data), .empty(empty));
endmodule
