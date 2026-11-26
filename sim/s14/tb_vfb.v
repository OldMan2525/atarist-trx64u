// S14 (Opus): st_vfb, the Viking card's picture into the DDR2 frame buffer. Written for this project.
// clk 34.48 MHz (29 ns), ui_clk 12 ns. N writes (word and byte, random offsets, some beyond the visible 160 KB, some with no byte) at
// machine-like gaps (4-12 clocks); a frame-writer-like requester on port p_ asks all the time (bursts of single beats); the port answers o_rdy
// after a random 0-6 clocks. A model memory takes every o_ write (16-bit units). PASS: every visible byte's 8 pixels are in the model where
// the raster puts them (VB + off * 16 + (low byte ? 8 : 0)), white / black right; the p_ writes all arrive at their own addresses; no drops.
// CTL=1 (negative control): the bench's reference puts the low byte first; the pixel check must fail.
`timescale 1ns / 1ps
module tb_vfb;
    parameter integer N = 3000;
    parameter integer CTL = 0;
    parameter integer SEED = 3;
    localparam [26:0] VB = 27'h0D00000;
    reg clk = 0;    always #14.5 clk = ~clk;
    reg ui_clk = 0; always #6 ui_clk = ~ui_clk;
    reg rst = 1, ui_rst = 1;
    reg w = 0; reg [1:0] ds = 0; reg [16:0] off = 0; reg [15:0] din = 0;
    wire [15:0] drops; wire [31:0] writes;
    // the frame-writer-like requester
    reg [26:0] p_addr = 0; reg p_en = 0; reg [127:0] p_data = 0; wire p_rdy;
    wire [26:0] o_addr; wire [2:0] o_cmd; wire o_en; wire [127:0] o_data; reg o_rdy = 0;
    st_vfb #(.VB(VB)) dut (.clk(clk), .rst(rst), .w(w), .ds(ds), .off(off), .din(din), .drops(drops), .writes(writes),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .p_addr(p_addr), .p_cmd(3'b000), .p_en(p_en), .p_data(p_data), .p_rdy(p_rdy),
        .o_addr(o_addr), .o_cmd(o_cmd), .o_en(o_en), .o_data(o_data), .o_rdy(o_rdy));

    integer seed = SEED;
    // the port: o_rdy after 0-6 clocks of o_en; one write per rdy
    integer lat = 0;
    reg [127:0] mem_v [0:163839];                     // the card's frame: 81920 words * 2 beats (index = (addr - VB) / 8)
    reg [127:0] mem_p [0:1023];                       // the frame writer's region (addr < VB): index addr / 8 mod 1024
    integer nv = 0, np = 0, bad_addr = 0;
    always @(posedge ui_clk) begin
        o_rdy <= 1'b0;
        if (o_en && !o_rdy) begin
            if (lat == 0) begin
                o_rdy <= 1'b1;
                lat = {$random(seed)} % 7;
                if (o_addr >= VB) begin
                    if (o_addr >= VB + 27'd1310720 || o_addr[2:0] != 3'd0) bad_addr = bad_addr + 1;
                    else begin mem_v[(o_addr - VB) >> 3] = o_data; nv = nv + 1; end
                end else begin mem_p[(o_addr >> 3) % 1024] = o_data; np = np + 1; end
            end else lat = lat - 1;
        end
    end
    // the frame-writer-like requester: one beat after another, address i * 8, data = i
    integer pi = 0;
    always @(posedge ui_clk) begin
        if (ui_rst) p_en <= 1'b0;
        else if (p_en && p_rdy) begin p_en <= 1'b0; pi = pi + 1; end
        else if (!p_en && pi < 1024 && ($random(seed) & 3) != 0) begin p_addr <= pi * 8; p_data <= pi; p_en <= 1'b1; end
    end

    // the reference: the bytes written last (per visible word)
    reg [7:0]  ref_hi [0:81919];
    reg [7:0]  ref_lo [0:81919];
    reg        has_hi [0:81919];
    reg        has_lo [0:81919];
    function [127:0] px8(input [7:0] b);
        integer i;
        begin for (i = 0; i < 8; i = i + 1) px8[16 * i +: 16] = b[7 - i] ? 16'h0000 : 16'hFFFF; end
    endfunction
    integer k, errs = 0, checks = 0, gap;
    reg [16:0] o; reg [1:0] d; reg [15:0] v;
    initial begin
        for (k = 0; k < 81920; k = k + 1) begin has_hi[k] = 0; has_lo[k] = 0; end
        repeat (10) @(posedge clk); rst = 0;
        repeat (3) @(posedge ui_clk); ui_rst = 0;
        repeat (20) @(posedge clk);
        for (k = 0; k < N; k = k + 1) begin
            // offsets: mostly a small area (rewrites), some anywhere, some beyond the visible raster
            case ({$random(seed)} % 8)
            0:       o = 17'd81920 + ({$random(seed)} % 49152);
            1, 2:    o = {$random(seed)} % 81920;
            default: o = {$random(seed)} % 64;
            endcase
            case ({$random(seed)} % 6) 0: d = 2'b10; 1: d = 2'b01; 2: d = 2'b00; default: d = 2'b11; endcase
            v = $random(seed);
            @(posedge clk); #1 w = 1; ds = d; off = o; din = v;
            @(posedge clk); #1 w = 0;
            if (o < 17'd81920) begin
                if (d[1]) begin ref_hi[o] = v[15:8]; has_hi[o] = 1; end
                if (d[0]) begin ref_lo[o] = v[7:0];  has_lo[o] = 1; end
            end
            gap = 2 + {$random(seed)} % 10;
            repeat (gap) @(posedge clk);
        end
        repeat (2000) @(posedge ui_clk);
        for (k = 0; k < 81920; k = k + 1) begin
            if (has_hi[k]) begin checks = checks + 1;
                if (mem_v[2 * k + (CTL ? 1 : 0)] !== px8(ref_hi[k])) begin errs = errs + 1; if (errs < 6) $display("  FAIL word %0d high byte", k); end end
            if (has_lo[k]) begin checks = checks + 1;
                if (mem_v[2 * k + (CTL ? 0 : 1)] !== px8(ref_lo[k])) begin errs = errs + 1; if (errs < 6) $display("  FAIL word %0d low byte", k); end end
        end
        for (k = 0; k < 1024; k = k + 1) begin checks = checks + 1; if (mem_p[k] !== k) begin errs = errs + 1; if (errs < 6) $display("  FAIL frame writer beat %0d", k); end end
        if (drops != 0 || bad_addr != 0) errs = errs + 1;
        $display("S14 vfb bench (CTL=%0d): %0d writes, %0d mirrored, %0d card beats, %0d frame-writer beats, %0d checks, drops %0d, bad addresses %0d, %0d errors: %0s",
                 CTL, N, writes, nv, np, checks, drops, bad_addr, errs, errs == 0 ? "PASS" : "FAIL");
        $finish;
    end
endmodule
