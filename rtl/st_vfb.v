// S14 (Opus): the Viking / SM194 card's picture (1280 x 1024, 1 bit per pixel) into a frame buffer in the DDR2 for the host's pixel
// layer, RGB565. Written for this project.
//
// MegaST's card (viking.v) reads its picture from the RAM over the SDRAM's 64-bit path at 96 MHz; this core has no such path (BRAM_MEM = 2,
// st_mem). Instead every write to the card's RAM that st_mem takes is mirrored: the RAM at $C00000 is the picture, word o = pixels
// 16 * o .. 16 * o + 15 of the 1280 x 1024 raster (80 words a line, leftmost pixel in bit 15, a set bit = black as on the SM124 / viking.v).
// One written byte = 8 pixels = 16 bytes RGB565 = ONE 128-bit DDR2 write; the high byte (ds[1]) is pixels 0-7 at +0, the low byte pixels 8-15
// at +16 bytes. Word o lands at VB + o * 32 bytes (80 * 32 = 2560 = 1280 * 2: the lines follow each other with no gap). No shadow copy is
// needed, byte writes included. Only the first 81920 words (160 KB, the visible raster) are mirrored.
//
// The writes cross into ui_clk through st_afifo_rr (32 entries; the CPU writes at most every 4 machine clocks, the drain takes 2-3 ui clocks
// per beat plus the DDR2's answer). S20: no write can be lost any more: with 8 entries or fewer left `stall` holds the machine clock (st_ce, the
// ticks are owed and caught up), so a DDR2 that is busy for long (HDMI and the A/V port reading 1280 pixels a line) makes the machine wait
// a few microseconds instead of leaving wrong pixels on the screen. `drops` still counts (a control: it must stay 0).
// The frame writer's DDR2 port (st_eport port A) is shared with st_pixw: per write, the owner keeps the port while its `en` is up; when the
// owner's `en` is down for a clock and the other one asks, the port changes owner. Both write single 128-bit beats with en / rdy.
`timescale 1ns / 1ps
module st_vfb #(
    parameter [26:0] VB = 27'h0D00000                 // DDR2 address (16-bit units) of pixel 0: byte 0x1A00000 = window 0xA00000
) (
    input  wire         clk,                          // the base clock (st_mem's)
    input  wire         rst,
    input  wire         w,                            // st_mem takes a write to the card's RAM ($C00000-$C3FFFF) at this clock
    input  wire [1:0]   ds,                           // {high byte, low byte}
    input  wire [16:0]  off,                          // word offset in the card's RAM
    input  wire [15:0]  din,
    output reg  [15:0]  drops = 16'd0,                // clk: writes lost to a full FIFO
    output reg  [31:0]  writes = 32'd0,               // clk: visible writes mirrored
    output wire         stall,                        // clk (a flop): no further machine edge, please
    // ui_clk side
    input  wire         ui_clk,
    input  wire         ui_rst,
    input  wire [26:0]  p_addr,                       // st_pixw's port A request
    input  wire [2:0]   p_cmd,
    input  wire         p_en,
    input  wire [127:0] p_data,
    output wire         p_rdy,
    output wire [26:0]  o_addr,                       // to st_eport port A
    output wire [2:0]   o_cmd,
    output wire         o_en,
    output wire [127:0] o_data,
    input  wire         o_rdy
);
    // ---------------------------------------------------------------- clk: mirror the visible writes
    wire vis = w & (off < 17'd81920) & (ds != 2'b00);
    wire ff_full, ff_empty;
    wire [34:0] ff_q;
    reg  ff_rd = 1'b0;
    st_afifo_rr #(.W(35), .AW(5), .AFREE(8)) u_ff (.wclk(clk), .wrst(rst), .wr(vis), .wdata({ds, off, din}), .full(ff_full), .afull(stall),
        .rclk(ui_clk), .rrst(ui_rst), .rd(ff_rd), .rdata(ff_q), .empty(ff_empty));
    always @(posedge clk) begin
        if (rst) begin drops <= 16'd0; writes <= 32'd0; end
        else if (vis) begin
            if (ff_full) begin if (drops != 16'hFFFF) drops <= drops + 16'd1; end
            else writes <= writes + 32'd1;
        end
    end

    // ---------------------------------------------------------------- ui_clk: one beat per written byte
    function [127:0] px8(input [7:0] b);              // 8 pixels, pixel 0 (bit 7) at [15:0]; set = black
        integer i;
        begin
            for (i = 0; i < 8; i = i + 1) px8[16 * i +: 16] = b[7 - i] ? 16'h0000 : 16'hFFFF;
        end
    endfunction
    localparam V_IDLE = 2'd0, V_BEAT = 2'd1, V_WAIT = 2'd2;
    reg [1:0]   vs = V_IDLE;
    reg [1:0]   v_be = 2'b00;                         // beats left: b1 high byte, b0 low byte
    reg [16:0]  v_off = 17'd0;
    reg [15:0]  v_din = 16'd0;
    reg         v_en = 1'b0;
    reg [26:0]  v_addr = 27'd0;
    reg [127:0] v_data = 128'd0;
    wire        v_rdy;
    always @(posedge ui_clk) begin
        ff_rd <= 1'b0;
        if (ui_rst) begin
            vs <= V_IDLE; v_en <= 1'b0; v_be <= 2'b00;
        end else case (vs)
        V_IDLE: if (!ff_empty && !ff_rd) begin
            {v_be, v_off, v_din} <= ff_q; ff_rd <= 1'b1; vs <= V_BEAT;
        end
        V_BEAT: begin
            if (v_be[1]) begin
                v_addr <= VB + {6'd0, v_off, 4'd0};
                v_data <= px8(v_din[15:8]);
            end else begin
                v_addr <= VB + {6'd0, v_off, 4'd0} + 27'd8;
                v_data <= px8(v_din[7:0]);
            end
            v_en <= 1'b1; vs <= V_WAIT;
        end
        V_WAIT: if (v_rdy) begin
            v_en <= 1'b0;
            if (v_be[1]) v_be[1] <= 1'b0; else v_be[0] <= 1'b0;
            vs <= (v_be == 2'b11) ? V_BEAT : V_IDLE;
        end
        default: vs <= V_IDLE;
        endcase
    end

    // ---------------------------------------------------------------- port A arbiter (per write)
    reg g = 1'b0;                                     // 0 st_pixw, 1 the card
    wire cur_en = g ? v_en : p_en;
    always @(posedge ui_clk) begin
        if (ui_rst) g <= 1'b0;
        else if (!cur_en && (g ? p_en : v_en)) g <= ~g;
    end
    assign o_en   = cur_en;
    assign o_addr = g ? v_addr : p_addr;
    assign o_cmd  = g ? 3'b000 : p_cmd;
    assign o_data = g ? v_data : p_data;
    assign p_rdy  = ~g & o_rdy;
    assign v_rdy  = g & o_rdy;
endmodule
