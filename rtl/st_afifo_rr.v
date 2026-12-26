// S8: asynchronous FIFO with a registered read (block RAM friendly), a copy of cores/amiga1200/rtl/trx_afifo_rr.v of the TRX tree
// under another name (one flat design has one module namespace; st_mem.v's st_afifo is the combinational-read copy of trx_afifo).
// `rdata` is a register that equals mem[rptr] whenever the FIFO is not empty (the only time a consumer looks at it); it follows a pop
// one clock later: after `rd` is seen, wait two rclk before trusting `rdata` / `empty` again (st_fdd does).
// Why q is valid when empty falls: the word is written on wclk before its gray pointer is, the pointer takes two rclk edges through the
// synchroniser, and q is reloaded on each of them, so the last reload sees the word. Not a drop-in for consumers that read rdata while empty.
`timescale 1ns / 1ps
module st_afifo_rr #(
    parameter W  = 8,
    parameter AW = 3,
    parameter AFREE = 1                             // see afull
) (
    input  wire         wclk,
    input  wire         wrst,
    input  wire         wr,
    input  wire [W-1:0] wdata,
    output wire         full,
    output reg          afull = 1'b0,               // S20 (wclk): AFREE entries or fewer are free (counted with the reader's position of a few clocks ago: early, never late)
    input  wire         rclk,
    input  wire         rrst,
    input  wire         rd,
    output wire [W-1:0] rdata,
    output wire         empty
);
    (* ram_style = "block" *) reg [W-1:0] mem [0:(1<<AW)-1];
    reg [AW:0] wptr = 0, rptr = 0;                  // binary
    reg [AW:0] wg = 0, rg = 0;                      // gray
    (* ASYNC_REG = "TRUE" *) reg [AW:0] rg_w0 = 0, rg_w1 = 0;     // rg in the write domain
    (* ASYNC_REG = "TRUE" *) reg [AW:0] wg_r0 = 0, wg_r1 = 0;     // wg in the read domain
    reg [W-1:0] q = 0;

    wire [AW:0] wnext = wptr + 1'b1;
    wire [AW:0] rnext = rptr + 1'b1;
    wire [AW:0] wnext_g = wnext ^ (wnext >> 1);
    wire [AW:0] rnext_g = rnext ^ (rnext >> 1);

    assign full  = (wg == {~rg_w1[AW:AW-1], rg_w1[AW-2:0]});
    assign empty = (rg == wg_r1);
    assign rdata = q;

    // the reader's position in binary, and the fill level it gives
    function [AW:0] g2b(input [AW:0] g);
        integer i;
        begin g2b = g; for (i = 1; i <= AW; i = i + 1) g2b = g2b ^ (g >> i); end
    endfunction
    wire [AW:0] rb = g2b(rg_w1);
    wire [AW:0] lvl = wptr - rb;
    always @(posedge wclk) afull <= !wrst && (lvl >= (1 << AW) - AFREE);

    wire pop = rd && !empty;
    wire [AW-1:0] raddr = pop ? rnext[AW-1:0] : rptr[AW-1:0];

    always @(posedge wclk) begin
        rg_w0 <= rg; rg_w1 <= rg_w0;
        if (wrst) begin wptr <= 0; wg <= 0; end
        else if (wr && !full) begin
            wptr <= wnext; wg <= wnext_g;
        end
        if (!wrst && wr && !full) mem[wptr[AW-1:0]] <= wdata;
    end
    always @(posedge rclk) begin
        wg_r0 <= wg; wg_r1 <= wg_r0;
        if (rrst) begin rptr <= 0; rg <= 0; end
        else if (pop) begin
            rptr <= rnext; rg <= rnext_g;
        end
        q <= mem[raddr];
    end
endmodule
