// S4 check 1: ikbd_rom_ld + MCU_BIROM (EXT_LOAD = 1) against a reference image.
// Random DDR2 read latency, random c_rdy, a busy st_idle, a free-running clk_2 (unrelated to ui_clk).
// Cases: (1) load of image A after reset, every ROM byte read back through the CPU side (AD/DO on clk_2);
//        (2) `go` reloads image B (different bytes), read back again; (3) blank window (all 0xFF) -> err_blank, hold stays;
//        (4) the port never answers -> err_to, hold stays; (5) st_idle low: no c_en before it rises;
//        (6) hold covers the whole load (hold falls only after the last ld_we).
// No firmware in the bench: the images are random bytes.
`timescale 1ns / 1ps
module tb_ikbd_ld;
    reg ui_clk = 0, clk_2 = 0, ui_rst = 1, go = 0, st_idle = 0;
    always #6.667 ui_clk = ~ui_clk;       // 75 MHz
    always #249 clk_2 = ~clk_2;           // 2.005 MHz, unrelated phase

    wire busy, hold, done, err_blank, err_to;
    wire [15:0] sum;
    wire [26:0] c_addr; wire [2:0] c_cmd; wire c_en; reg c_rdy = 0; reg [127:0] c_rd_data = 0; reg c_rd_valid = 0;
    wire ld_we; wire [11:0] ld_a; wire [7:0] ld_d;
    localparam [26:0] BASE = 27'h0A30000;

    ikbd_rom_ld #(.IKBD_BASE(BASE), .TIMEOUT(2000)) dut (.ui_clk(ui_clk), .ui_rst(ui_rst), .go(go), .st_idle(st_idle),
        .busy(busy), .hold(hold), .done(done), .err_blank(err_blank), .err_to(err_to), .sum(sum),
        .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid),
        .ld_we(ld_we), .ld_a(ld_a), .ld_d(ld_d));

    reg [11:0] ad = 0; wire [7:0] do_;
    MCU_BIROM #(.EXT_LOAD(1)) rom (.CLK(clk_2), .AD(ad), .DO(do_), .LD_CLK(ui_clk), .LD_WE(ld_we), .LD_A(ld_a), .LD_D(ld_d));

    // the "DDR2": 4 KB image at BASE, random latency, random ready, never answers when `mute`
    reg [7:0] img [0:4095];
    reg mute = 0;
    integer seed = 32'h1badcafe;
    function integer rnd(input integer n); begin seed = seed * 1103515245 + 12345; rnd = ((seed >>> 8) & 32'h7fffff) % n; end endfunction
    integer errors = 0;

    reg [127:0] line_now;
    integer j, lat, pend = 0, wr_after_hold_fall = 0, ld_writes = 0, last_write_t = 0, hold_fall_t = 0;
    reg hold_d = 1;
    reg [26:0] pend_addr;
    integer lines_read = 0;
    always @(posedge ui_clk) begin
        c_rdy <= (rnd(4) != 0);
        c_rd_valid <= 0;
        if (c_en && c_rdy && !pend && !mute) begin
            // address check: must be BASE + 8*k
            if (c_addr < BASE || c_addr >= BASE + 27'd2048 || ((c_addr - BASE) & 7) != 0) begin errors = errors + 1; $display("FAIL: bad c_addr %h", c_addr); end
            pend_addr = c_addr; pend = 1 + rnd(12); lines_read = lines_read + 1;
        end else if (pend) begin
            pend = pend - 1;
            if (pend == 0) begin
                for (j = 0; j < 16; j = j + 1) line_now[8*j +: 8] = img[((pend_addr - BASE) >> 3) * 16 + j];
                c_rd_data <= line_now; c_rd_valid <= 1;
            end
        end
        if (c_cmd != 3'b001) begin errors = errors + 1; $display("FAIL: c_cmd %b", c_cmd); end
        // (5) no request while st_idle is low
        if (dut.st == 3'd0) idle_seen = 0;
        if (dut.st == 3'd1 && st_idle) idle_seen = 1;
        if (c_en && !idle_seen) begin errors = errors + 1; $display("FAIL: c_en before st_idle was seen high"); end
        // (6) hold falls only after the last write
        if (ld_we) begin ld_writes = ld_writes + 1; last_write_t = $time; end
        hold_d <= hold;
        if (hold_d && !hold) begin hold_fall_t = $time; if (ld_we) ; end
        if (!hold && ld_we) begin errors = errors + 1; $display("FAIL: ld_we while hold low"); end
    end
    // random st_idle
    // st_idle is low for random stretches while the copier waits for it, and is not looked at later (the copier owns the port)
    reg idle_seen = 0;
    always @(posedge ui_clk) st_idle <= (dut.st > 3'd1) ? 1'b1 : (rnd(5) == 0);

    task fill(input integer mode);   // 0 random, 1 all FF, 2 all 00
        integer k;
        begin for (k = 0; k < 4096; k = k + 1) img[k] = (mode == 0) ? rnd(256) : (mode == 1) ? 8'hFF : 8'h00; end
    endtask
    task readback(input [255:0] tag);
        integer k, e; reg [15:0] s;
        begin
            e = 0; s = 0;
            for (k = 0; k < 4096; k = k + 1) begin
                ad = k; @(posedge clk_2); @(posedge clk_2); #1;
                if (do_ !== img[k]) begin e = e + 1; if (e < 5) $display("FAIL %0s: rom[%0d] = %h, want %h", tag, k, do_, img[k]); end
                s = s + img[k];
            end
            if (sum !== s) begin e = e + 1; $display("FAIL %0s: sum %h, want %h", tag, sum, s); end
            errors = errors + e;
            $display("%0s: 4096 bytes read back, %0d mismatches, sum %h, %0d lines read", tag, e, sum, lines_read);
        end
    endtask
    task wait_idle_or_done; integer t; begin t = 0; while (hold && t < 200000) begin @(posedge ui_clk); t = t + 1; end end endtask

    integer w0;
    initial begin
        fill(0);
        repeat (10) @(posedge ui_clk);
        ui_rst = 0;
        // (6) hold is high from reset until the load is over
        repeat (5) @(posedge ui_clk);
        if (!hold) begin errors = errors + 1; $display("FAIL: hold low right after reset"); end
        ld_writes = 0; lines_read = 0;
        wait_idle_or_done;
        if (!done || err_blank || err_to || busy) begin errors = errors + 1; $display("FAIL: case 1 flags done=%b blank=%b to=%b", done, err_blank, err_to); end
        if (ld_writes != 4096) begin errors = errors + 1; $display("FAIL: %0d writes, want 4096", ld_writes); end
        readback("case1 load A");
        // (2) reload with another image on `go`
        fill(0); ld_writes = 0; lines_read = 0;
        @(posedge ui_clk); go = 1; @(posedge ui_clk); @(posedge ui_clk); go = 0;
        @(posedge ui_clk); if (!hold) begin errors = errors + 1; $display("FAIL: hold low after go"); end
        wait_idle_or_done;
        if (!done || ld_writes != 4096) begin errors = errors + 1; $display("FAIL: case 2 done=%b writes=%0d", done, ld_writes); end
        readback("case2 reload B");
        // (3) blank window (all 0xFF), then all 0x00
        fill(1); @(posedge ui_clk); go = 1; @(posedge ui_clk); @(posedge ui_clk); go = 0; wait_idle_or_done;
        repeat (20) @(posedge ui_clk);
        if (!err_blank || !hold || done) begin errors = errors + 1; $display("FAIL: case 3 FF: blank=%b hold=%b done=%b", err_blank, hold, done); end
        else $display("case3 all 0xFF: err_blank, hold stays high: OK");
        fill(2); @(posedge ui_clk); go = 1; @(posedge ui_clk); @(posedge ui_clk); go = 0; wait_idle_or_done;
        repeat (20) @(posedge ui_clk);
        if (!err_blank || !hold || done) begin errors = errors + 1; $display("FAIL: case 3 00: blank=%b hold=%b done=%b", err_blank, hold, done); end
        else $display("case3 all 0x00: err_blank, hold stays high: OK");
        // a good image clears the error again
        fill(0); @(posedge ui_clk); go = 1; @(posedge ui_clk); @(posedge ui_clk); go = 0; wait_idle_or_done;
        if (!done || err_blank || hold) begin errors = errors + 1; $display("FAIL: recovery after blank"); end
        else $display("case3 recovery: good image clears err_blank: OK");
        // (4) the port never answers
        mute = 1; @(posedge ui_clk); go = 1; @(posedge ui_clk); @(posedge ui_clk); go = 0;
        w0 = 0; while (!err_to && w0 < 20000) begin @(posedge ui_clk); w0 = w0 + 1; end
        repeat (5) @(posedge ui_clk);
        if (!err_to || !hold || busy || c_en) begin errors = errors + 1; $display("FAIL: case 4 to=%b hold=%b busy=%b c_en=%b", err_to, hold, busy, c_en); end
        else $display("case4 no answer: err_to after %0d clocks, hold stays high, port released: OK", w0);
        mute = 0; @(posedge ui_clk); go = 1; @(posedge ui_clk); @(posedge ui_clk); go = 0; wait_idle_or_done;
        if (!done || err_to) begin errors = errors + 1; $display("FAIL: recovery after timeout"); end
        else $display("case4 recovery: next go loads again: OK");
        if (errors == 0) $display("S4 ikbd_rom_ld: PASS"); else $display("S4 ikbd_rom_ld: FAIL (%0d)", errors);
        $finish;
    end
    initial begin #50000000; $display("FAIL: bench timeout"); $finish; end
endmodule
