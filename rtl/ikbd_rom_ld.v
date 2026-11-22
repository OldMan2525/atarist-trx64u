// S4: copies the 4 KB IKBD firmware from the core's DDR2 window into the HD6301's built-in ROM
// (MCU_BIROM with EXT_LOAD = 1, written through ikbd_ld_*), and holds the IKBD in reset until it is done.
//
// Runs on ui_clk (the host's DDR2 user clock) next to st_mem: c_* is the same real-time port interface as in st_mem.
// The copier only needs the port while it runs. Arbitration (S9): while `busy` the copier owns c_*, otherwise st_mem does.
// It starts only when `st_idle` is high (st_mem.u_idle), and the ST machine's own memory traffic has to be quiet (it is
// in reset while TOS is loaded); this module never writes to DDR2.
//
// Start: after ui_rst goes low, and on every rising edge of `go` (cold reset / reload of the ROMs).
// Layout: IKBD_BASE = word address (c_addr unit, as BASE/TOS_BASE in st_mem) of the 4 KB image; file byte i is in
// c_rd_data[8*(i%16) +: 8] of line i/16 (the byte order the app's window writer produces, the same as TOS bytes).
// Default 0x0A30000 = byte 0x1460000, directly after the cartridge area (CART_BASE 0x0A20000 + 128 KB).
//
// Outputs:  hold = busy | err   to atarist_m65.ikbd_hold (IKBD stays in reset if the load did not work).
//           done      sticky from the end of a good load until the next start
//           err_blank the window holds no firmware: every byte 0x00 or every byte 0xFF (the app has not loaded it)
//           err_to    no read data within TIMEOUT ui_clk (DDR2 not calibrated / port not granted)
//           sum       16-bit sum of the 4096 bytes (for the register block / the overlay; a known image gives a known sum)
module ikbd_rom_ld #(
    parameter [26:0] IKBD_BASE = 27'h0A30000,
    parameter        TIMEOUT   = 1 << 20
) (
    input  wire        ui_clk,
    input  wire        ui_rst,
    input  wire        go,
    input  wire        st_idle,
    output wire        busy,
    output wire        hold,
    output reg         done = 1'b0,
    output reg         err_blank = 1'b0,
    output reg         err_to = 1'b0,
    output reg  [15:0] sum = 16'd0,
    // DDR2 real-time port, read only (cmd 001)
    output reg  [26:0] c_addr = 27'd0,
    output wire [2:0]  c_cmd,
    output reg         c_en = 1'b0,
    input  wire        c_rdy,
    input  wire [127:0] c_rd_data,
    input  wire        c_rd_valid,
    // MCU_BIROM write port (clock = ui_clk)
    output reg         ld_we = 1'b0,
    output reg  [11:0] ld_a = 12'd0,
    output reg   [7:0] ld_d = 8'd0
);
    localparam S_IDLE = 3'd0, S_WAIT = 3'd1, S_ISSUE = 3'd2, S_RD = 3'd3, S_PUSH = 3'd4, S_FIN = 3'd5;
    reg  [2:0]   st = S_IDLE;
    reg  [7:0]   line = 8'd0;          // 256 lines of 16 bytes
    reg  [3:0]   bi = 4'd0;
    reg  [127:0] buf_r = 128'd0;
    reg          go_d = 1'b0, start_pend = 1'b1;
    reg  [20:0]  tmo = 21'd0;
    reg          any_nz = 1'b0, any_nf = 1'b0;   // some byte != 0x00 / != 0xFF

    assign c_cmd = 3'b001;
    assign busy  = (st != S_IDLE);
    assign hold  = busy | err_blank | err_to | start_pend;   // start_pend: from reset until the first load has begun

    wire [7:0] cur = buf_r[8*bi +: 8];

    always @(posedge ui_clk) begin
        go_d  <= go;
        ld_we <= 1'b0;
        if (ui_rst) begin
            st <= S_IDLE; c_en <= 1'b0; start_pend <= 1'b1; done <= 1'b0; err_blank <= 1'b0; err_to <= 1'b0;
        end else begin
            if (go & ~go_d) start_pend <= 1'b1;
            case (st)
            S_IDLE: if (start_pend) begin
                st <= S_WAIT; start_pend <= 1'b0; done <= 1'b0; err_blank <= 1'b0; err_to <= 1'b0;
                line <= 8'd0; sum <= 16'd0; any_nz <= 1'b0; any_nf <= 1'b0; tmo <= 21'd0;
            end
            S_WAIT: begin tmo <= tmo + 1'b1; if (st_idle) begin st <= S_ISSUE; tmo <= 21'd0; end end
            S_ISSUE: begin
                c_en   <= 1'b1;
                c_addr <= IKBD_BASE + {16'd0, line, 3'd0};
                tmo    <= tmo + 1'b1;
                if (c_en && c_rdy) begin c_en <= 1'b0; tmo <= 21'd0; st <= S_RD; end
            end
            S_RD: begin
                tmo <= tmo + 1'b1;
                if (c_rd_valid) begin buf_r <= c_rd_data; bi <= 4'd0; st <= S_PUSH; end
            end
            S_PUSH: begin
                ld_we <= 1'b1; ld_a <= {line, bi}; ld_d <= cur;
                sum <= sum + {8'd0, cur};
                if (cur != 8'h00) any_nz <= 1'b1;
                if (cur != 8'hFF) any_nf <= 1'b1;
                bi <= bi + 1'b1;
                if (bi == 4'd15) begin
                    if (line == 8'd255) st <= S_FIN;
                    else begin line <= line + 1'b1; st <= S_ISSUE; end
                end
            end
            S_FIN: begin   // the last write has been issued one clock ago; the flags include the last byte now
                st <= S_IDLE;
                if (!any_nz || !any_nf) err_blank <= 1'b1; else done <= 1'b1;
            end
            default: st <= S_IDLE;
            endcase
            if ((st == S_WAIT || st == S_ISSUE || st == S_RD) && tmo == TIMEOUT - 1) begin
                st <= S_IDLE; c_en <= 1'b0; err_to <= 1'b1;
            end
        end
    end
endmodule
