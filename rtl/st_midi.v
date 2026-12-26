// S16: USB MIDI keyboard -> the ST's MIDI IN. The application writes MIDI bytes (from the host's USB-MIDI driver) into a FIFO through
// the register MIDI_TX (st_regs 1D0); this block sends them as a 31250 baud 8N1 serial line, the line that atarist_m65's MIDI ACIA
// (midi_rxd) reads, exactly as a MIDI cable into a real ST would. MIDI_TX read = free FIFO slots, so the application never overfills it.
// S21: a bit is DIV ticks of the MACHINE's time (st_core: `tick` = one cpu_clk every 32 machine edges, so a bit is 1024 machine edges, exactly the
// ACIA's 31250 baud). Before it was timed by cpu_clk: while the machine caught up after heavy memory work its ACIA ran 7.5 % fast and damaged bytes, and
// a byte on the line when the menu opened was lost.
// Written for this project.
`timescale 1ns / 1ps
module st_midi #(
    parameter integer DIV    = 32,                 // ticks per bit
    parameter integer AW     = 6                   // FIFO 2^AW bytes
) (
    input  wire          clk,
    input  wire          rst,
    input  wire          tick,                     // one clock wide: machine time
    input  wire          we,                       // one clock per byte
    input  wire [7:0]    d,
    output wire [AW:0]   free,
    output reg           txd = 1'b1                // idle high (MIDI current loop off)
);
    reg [7:0]  mem [0:(1<<AW)-1];
    reg [AW:0] wp = 0, rp = 0;
    wire [AW:0] used = wp - rp;
    assign free = (1 << AW) - used;

    reg [15:0] cnt = 0;
    reg [3:0]  bitn = 0;                            // 0 idle, 1 start, 2..9 data, 10 stop
    reg [7:0]  sh = 0;

    always @(posedge clk) begin
        if (rst) begin
            wp <= 0; rp <= 0; bitn <= 0; cnt <= 0; txd <= 1'b1;
        end else begin
            if (we && used != (1 << AW)) begin
                mem[wp[AW-1:0]] <= d;
                wp <= wp + 1'b1;
            end
            if (tick) begin if (bitn == 0) begin
                txd <= 1'b1;
                if (used != 0) begin
                    sh <= mem[rp[AW-1:0]];
                    rp <= rp + 1'b1;
                    bitn <= 4'd1;
                    cnt <= DIV - 1;
                    txd <= 1'b0;                     // start bit
                end
            end else if (cnt != 0) begin
                cnt <= cnt - 1'b1;
            end else begin
                cnt <= DIV - 1;
                if (bitn == 4'd10) begin
                    bitn <= 0;                       // stop bit done (txd already 1)
                end else if (bitn == 4'd9) begin
                    txd <= 1'b1;                     // stop bit
                    bitn <= 4'd10;
                end else begin
                    txd <= sh[0];                    // data, LSB first
                    sh <= {1'b0, sh[7:1]};
                    bitn <= bitn + 1'b1;
                end
            end end
        end
    end
endmodule
