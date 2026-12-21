// S17 bench: st_hdd + st_bmux against models of acsi_ctrl's SD interface (as acsi_ctrl.sv: request held until ack, buffer written while ack,
// registered buffer read), of the base's sector mailbox (sectors.cc: serve one request, answer with done) and of DDR2 behind st_eport's b_* port
// (a few clocks of latency). Two images (unit 0 and 1) in arrays; reads and writes of random sectors on both units are checked word by word;
// the announcement (img_mounted with img_size = SIZE, size_sel around it) is checked for both units.
`timescale 1ns / 1ps
module tb_hdd;
    reg clk = 0, ui_clk = 0, cpu = 0;
    always #15 clk = ~clk;          // ~32 MHz base
    always #5  ui_clk = ~ui_clk;    // 100 MHz
    always #5  cpu = ~cpu;
    reg rst = 1, ui_rst = 1;
    // machine edges: about every second base clock, irregular
    reg m_edge = 0;
    always @(posedge clk) m_edge <= ($random & 3) != 0;

    // ---- DUT
    wire [1:0] img_mounted, sd_ack; wire [31:0] img_size; wire size_sel;
    reg  [1:0] sd_rd = 0, sd_wr = 0; reg [31:0] sd_lba = 0;
    wire [7:0] baddr; wire [15:0] bdout; wire bwr; reg [15:0] bdin = 0;
    reg  [1:0] mount_tgl = 0, present = 0; reg [31:0] size0 = 0, size1 = 0;
    wire req_tgl, req_wr, req_unit; wire [31:0] req_lba; reg done_tgl = 0;
    wire hv, hwe; wire [26:0] ha; wire [127:0] hd; wire hr;
    wire ov, owe; wire [26:0] oa; wire [127:0] od; reg orr = 0; reg [127:0] ord = 0;
    wire busy;
    st_hdd #(.STAGE_W(27'h0CC0000)) dut (.clk(clk), .rst(rst), .m_edge(m_edge), .flush(1'b0),
        .img_mounted(img_mounted), .img_size(img_size), .size_sel(size_sel), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_lba(sd_lba),
        .sd_ack(sd_ack), .sd_buff_addr(baddr), .sd_buff_dout(bdout), .sd_buff_wr(bwr), .sd_buff_din(bdin),
        .mount_tgl(mount_tgl), .present(present), .size0(size0), .size1(size1),
        .req_tgl(req_tgl), .req_wr(req_wr), .req_unit(req_unit), .req_lba(req_lba), .done_tgl(done_tgl),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .b_valid(hv), .b_we(hwe), .b_addr(ha), .b_data(hd), .b_ready(hr), .b_rdata(ord), .busy(busy));
    st_bmux mux (.clk(ui_clk), .rst(ui_rst), .a_valid(1'b0), .a_we(1'b0), .a_addr(27'd0), .a_data(128'd0), .a_ready(),
        .b_valid(hv), .b_we(hwe), .b_addr(ha), .b_data(hd), .b_ready(hr),
        .o_valid(ov), .o_we(owe), .o_addr(oa), .o_data(od), .o_ready(orr));

    // ---- DDR2 model: the staging sector only (32 bursts), 3..6 clocks per command
    reg [127:0] stage [0:31];
    integer lat = 0;
    always @(posedge ui_clk) begin
        orr <= 1'b0;
        if (ov && !orr) begin
            if (lat == 0) lat <= 3 + ($random & 3);
            else if (lat == 1) begin
                lat <= 0; orr <= 1'b1;
                if (oa < 27'h0CC0000 || oa >= 27'h0CC0100 || oa[2:0] != 0) begin $display("FAIL: DDR2 address %h outside the stage", oa); $finish; end
                if (owe) stage[(oa - 27'h0CC0000) >> 3] <= od; else ord <= stage[(oa - 27'h0CC0000) >> 3];
            end else lat <= lat - 1;
        end
    end

    // ---- images and the mailbox model (cpu clock): serve each request after a random delay
    reg [15:0] img0 [0:255*64-1];      // 64 sectors each
    reg [15:0] img1 [0:255*64-1];
    reg [2:0] rq_s = 0;
    integer d, x, served = 0;
    always @(posedge cpu) begin
        rq_s <= {rq_s[1:0], req_tgl};
        if (rq_s[2] != rq_s[1]) begin
            repeat (20 + ($random & 255)) @(posedge cpu);
            for (x = 0; x < 32; x = x + 1) for (d = 0; d < 8; d = d + 1)
                if (req_wr) begin
                    if (req_unit) img1[req_lba*256 + x*8 + d] = stage[x][16*d +: 16]; else img0[req_lba*256 + x*8 + d] = stage[x][16*d +: 16];
                end else
                    stage[x][16*d +: 16] = req_unit ? img1[req_lba*256 + x*8 + d] : img0[req_lba*256 + x*8 + d];
            served = served + 1;
            done_tgl <= rq_s[1];
        end
    end

    // ---- acsi_ctrl model
    reg [15:0] sbuf [0:255];
    always @(posedge clk) begin
        if (m_edge) begin
            if (bwr & |sd_ack) sbuf[baddr] <= bdout;
            bdin <= sbuf[baddr];
        end
    end
    integer fails = 0, n, t, s, wv;
    reg [1:0] ackd;
    task xfer(input integer tgt, input integer lba, input integer wrt);
        integer k;
        begin
            @(posedge clk); while (!m_edge) @(posedge clk);
            sd_lba <= lba;
            if (wrt) begin
                for (k = 0; k < 256; k = k + 1) sbuf[k] = $random;
                sd_wr[tgt] <= 1'b1;
            end else sd_rd[tgt] <= 1'b1;
            while (!sd_ack[tgt]) @(posedge clk);
            @(posedge clk) begin sd_rd <= 0; sd_wr <= 0; end
            while (sd_ack[tgt]) @(posedge clk);
            // check
            for (k = 0; k < 256; k = k + 1) begin
                wv = tgt ? img1[lba*256 + k] : img0[lba*256 + k];
                if (sbuf[k] !== wv[15:0]) begin
                    if (fails < 5) $display("FAIL: unit %0d lba %0d %s word %0d: buffer %h image %h", tgt, lba, wrt ? "write" : "read", k, sbuf[k], wv[15:0]);
                    fails = fails + 1;
                end
            end
        end
    endtask

    integer ann_ok = 0;
    always @(posedge clk) if (img_mounted != 0) begin
        if (!size_sel) begin $display("FAIL: img_mounted without size_sel"); fails = fails + 1; end
        if (img_mounted[0] && img_size == 32'd32768) ann_ok = ann_ok | 1;
        if (img_mounted[1] && img_size == 32'd65536) ann_ok = ann_ok | 2;
    end

    initial begin
        for (n = 0; n < 255*64; n = n + 1) begin img0[n] = $random; img1[n] = $random; end
        repeat (10) @(posedge clk); rst = 0; ui_rst = 0;
        repeat (10) @(posedge clk);
        size0 = 32768; present[0] = 1; mount_tgl[0] = 1;
        repeat (200) @(posedge clk);
        size1 = 65536; present[1] = 1; mount_tgl[1] = 1;
        repeat (200) @(posedge clk);
        for (t = 0; t < 60; t = t + 1) xfer($random & 1, ($random & 63), ($random & 1));
        repeat (100) @(posedge clk);
        $display("S17 hdd: %0d transfers, %0d served, announcements %0d (want 3), size_sel %0d, %0d failures | %s",
                 60, served, ann_ok, size_sel, fails, (fails == 0 && served == 60 && ann_ok == 3 && !size_sel && !busy) ? "PASS" : "FAIL");
        $finish;
    end
endmodule
