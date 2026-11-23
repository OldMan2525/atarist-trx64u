// S9 bench for rtl/st_eport.v: client A (st_pixw style: holds en/addr/data until taken, writes only) and client B (st_fdd style:
// valid/we/addr/data -> ready/rdata) against a host port model with a random e_rdy and a random read latency. Checks: every
// command of each client reaches the host exactly once and intact (a scoreboard of the commands by address), the port signals
// stay stable while a command waits, a read returns its own data, wren = en & write, and the two clients never mix.
`timescale 1ns / 1ps
module tb_eport;
    reg ui_clk = 1'b0, ui_rst = 1'b1;
    always #6.667 ui_clk = ~ui_clk;
    // client A
    reg  [26:0] a_addr = 27'd0; reg [2:0] a_cmd = 3'd0; reg a_en = 1'b0; reg [127:0] a_data = 128'd0;
    wire a_rdy;
    // client B
    reg  b_valid = 1'b0, b_we = 1'b0; reg [26:0] b_addr = 27'd0; reg [127:0] b_data = 128'd0;
    wire b_ready; wire [127:0] b_rdata;
    // host
    wire [26:0] e_addr; wire [2:0] e_cmd; wire e_en; reg e_rdy = 1'b0; wire [127:0] e_wdf_data; wire [15:0] e_wdf_mask; wire e_wdf_wren;
    reg  e_rd_valid = 1'b0; reg [127:0] rd_data = 128'd0;
    st_eport dut (.ui_clk(ui_clk), .ui_rst(ui_rst), .a_addr(a_addr), .a_cmd(a_cmd), .a_en(a_en), .a_data(a_data), .a_rdy(a_rdy),
        .b_valid(b_valid), .b_we(b_we), .b_addr(b_addr), .b_data(b_data), .b_ready(b_ready), .b_rdata(b_rdata),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask),
        .e_wdf_wren(e_wdf_wren), .e_rd_valid(e_rd_valid), .rd_data(rd_data));

    function [127:0] pat(input [26:0] a);
        pat = {5{a[24:0], 3'b101}} ^ {a, 101'd0} ^ 128'h0123456789abcdef_fedcba9876543210;
    endfunction
    reg [31:0] seed = 32'h1234abcd;
    function [31:0] rnd(input [31:0] x);
        reg [31:0] y;
        begin y = x; y = y ^ (y << 13); y = y ^ (y >> 17); y = y ^ (y << 5); rnd = y; end
    endfunction
    integer NA = 2000, NB = 2000;
    integer errors = 0, a_sent = 0, b_sent = 0, a_seen = 0, b_seen = 0, b_rd_ok = 0;
    reg [26:0] a_ids [0:4095];
    reg [26:0] b_ids [0:4095];
    reg [0:0]  a_hit [0:4095];
    reg [0:0]  b_hit [0:4095];
    integer i;
    initial begin for (i = 0; i < 4096; i = i + 1) begin a_hit[i] = 0; b_hit[i] = 0; end end

    // host model
    reg        pend_rd = 1'b0; integer rd_wait = 0; reg [26:0] rd_addr = 27'd0;
    reg        w_en_d = 1'b0, w_rdy_d = 1'b0; reg [26:0] w_addr_d; reg [2:0] w_cmd_d; reg [127:0] w_data_d;
    reg [3:0]  mode = 4'd0;
    always @(posedge ui_clk) begin
        seed <= rnd(seed);
        e_rdy <= (mode == 0) ? seed[3] : (mode == 1) ? 1'b1 : (seed[7:4] == 0);
        e_rd_valid <= 1'b0;
        // stability: a command that was up and not taken must be unchanged
        if (!ui_rst && w_en_d && !w_rdy_d) begin
            if (!e_en || e_addr !== w_addr_d || e_cmd !== w_cmd_d || (w_cmd_d == 0 && e_wdf_data !== w_data_d)) begin
                errors = errors + 1; $display("FAIL: command changed before it was taken at %0t", $time);
            end
        end
        w_en_d <= e_en; w_rdy_d <= e_rdy; w_addr_d <= e_addr; w_cmd_d <= e_cmd; w_data_d <= e_wdf_data;
        if (e_wdf_wren !== (e_en & (e_cmd == 3'b000))) begin errors = errors + 1; $display("FAIL: wren at %0t", $time); end
        if (!ui_rst && e_en && e_rdy) begin
            if (e_cmd == 3'b000) begin
                if (e_addr[26]) begin   // B write: id in the low bits
                    if (e_wdf_data !== pat(e_addr)) begin errors = errors + 1; $display("FAIL: B write data at %0t", $time); end
                    b_hit[e_addr[11:0]] = b_hit[e_addr[11:0]] + 1'b1; b_seen = b_seen + 1;
                end else begin
                    if (e_wdf_data !== pat(e_addr)) begin errors = errors + 1; $display("FAIL: A write data at %0t", $time); end
                    a_hit[e_addr[11:0]] = a_hit[e_addr[11:0]] + 1'b1; a_seen = a_seen + 1;
                end
            end else if (e_cmd == 3'b001) begin
                if (!e_addr[26]) begin errors = errors + 1; $display("FAIL: a read from client A at %0t", $time); end
                b_hit[e_addr[11:0]] = b_hit[e_addr[11:0]] + 1'b1; b_seen = b_seen + 1;
                pend_rd <= 1'b1; rd_addr <= e_addr; rd_wait <= 1 + (seed[10:8]);
            end else begin errors = errors + 1; $display("FAIL: bad cmd %0d", e_cmd); end
        end
        if (pend_rd) begin
            if (rd_wait == 0) begin e_rd_valid <= 1'b1; rd_data <= pat(rd_addr); pend_rd <= 1'b0; end
            else rd_wait <= rd_wait - 1;
        end
    end

    // client A: holds a command until a_rdy (the clock in which e_en and e_rdy are both high, owned by A)
    integer ai = 0, bi = 0, gapa, gapb;
    initial begin
        repeat (6) @(posedge ui_clk); ui_rst <= 1'b0;
        gapa = 0;
        while (ai < NA) begin
            repeat (gapa) @(posedge ui_clk);
            a_addr <= {15'd0, ai[11:0]};
            a_cmd  <= 3'b000; a_data <= pat({15'd0, ai[11:0]}); a_en <= 1'b1;
            @(posedge ui_clk);
            while (!a_rdy) @(posedge ui_clk);
            a_en <= 1'b0; a_sent = a_sent + 1; ai = ai + 1;
            gapa = (rnd(seed) % 5 == 0) ? 0 : (seed[6:4]);
            if (ai % 700 == 0) mode = mode + 1;
        end
    end
    // client B: valid until ready; reads check the data
    reg [26:0] baddr;
    initial begin
        wait (!ui_rst); repeat (3) @(posedge ui_clk);
        gapb = 0;
        while (bi < NB) begin
            repeat (gapb) @(posedge ui_clk);
            baddr = {1'b1, 13'd0, 1'b0, bi[11:0]};
            b_addr <= baddr; b_we <= seed[9]; b_data <= pat(baddr); b_valid <= 1'b1;
            @(posedge ui_clk);
            while (!b_ready) @(posedge ui_clk);
            if (!b_we && b_rdata !== pat(baddr)) begin errors = errors + 1; $display("FAIL: B read data at %0t", $time); end
            else if (!b_we) b_rd_ok = b_rd_ok + 1;
            b_valid <= 1'b0; bi = bi + 1; b_sent = b_sent + 1;
            @(posedge ui_clk);
            gapb = (seed[12:10]);
        end
    end
    integer k, ea, eb;
    initial begin
        wait (a_sent == NA && b_sent == NB);
        repeat (50) @(posedge ui_clk);
        ea = 0; eb = 0;
        for (k = 0; k < NA; k = k + 1) if (a_hit[k] !== 1'b1) ea = ea + 1;
        for (k = 0; k < NB; k = k + 1) if (b_hit[k] !== 1'b1) eb = eb + 1;
        if (ea || eb) begin errors = errors + 1; $display("FAIL: commands lost or doubled: A %0d, B %0d", ea, eb); end
        $display("S9 st_eport: A %0d commands (%0d at the host), B %0d (%0d at the host, %0d reads checked), errors %0d", a_sent, a_seen, b_sent, b_seen, b_rd_ok, errors);
        if (errors == 0 && a_seen == NA && b_seen == NB) $display("S9 st_eport: PASS"); else $display("S9 st_eport: FAIL");
        $finish;
    end
    initial begin #50000000; $display("S9 st_eport: FAIL (timeout)"); $finish; end
endmodule
