// S12 (Opus): st_fdwp, the floppy write-protect line (disk change for TOS). Written for this project.
// T = 1000 machine edges here. ce: every 2nd clock. Checks per drive: empty = protected; after a mount protected for T edges then free;
// freeze (no ce) does not use up the time; eject = protected; the menu setting live; the slot's read-only flag.
// CTL=1 is the negative control (the mount pulse ignored): the 'after a mount' checks must fail.
`timescale 1ns / 1ps
module tb_fdwp;
    parameter CTL = 0;
    reg clk = 0; always #5 clk = ~clk;
    reg ce_en = 1'b1, ph = 1'b0;
    always @(posedge clk) ph <= ~ph;
    wire ce = ph & ce_en;
    reg [1:0] flp = 2'b00, pres = 2'b00, mnt = 2'b00, ro = 2'b00;
    wire [1:0] wp;
    st_fdwp #(.T(23'd1000)) dut (.clk(clk), .ce(ce), .flp_wp(flp), .present(CTL ? 2'b11 : pres), .img_mounted(CTL ? 2'b00 : mnt), .img_wp(ro), .wp(wp));
    integer errs = 0, checks = 0;
    task chk(input [1:0] want, input [127:0] what);
        begin checks = checks + 1; if (wp !== want) begin errs = errs + 1; $display("  FAIL %0s: wp=%b want %b", what, wp, want); end end
    endtask
    task edges(input integer n); begin repeat (2 * n) @(posedge clk); #1; end endtask
    task mount(input integer d); begin pres[d] = 1'b1; edges(4); mnt[d] = 1'b1; edges(4); mnt[d] = 1'b0; end endtask
    initial begin
        edges(10);
        chk(2'b11, "both drives empty");
        mount(0);
        chk(2'b11, "A just mounted");
        edges(500);  chk(2'b11, "A 500 edges after the mount");
        ce_en = 1'b0; repeat (5000) @(posedge clk); #1; ce_en = 1'b1;
        chk(2'b11, "A after a freeze of 2500 edges' time: still in its 200 ms");
        edges(520);  chk(2'b10, "A 1020 edges after the mount: free, B empty");
        mount(1);    edges(1010); chk(2'b00, "both mounted and settled");
        flp = 2'b01; edges(4); chk(2'b01, "menu write protect A, live");
        flp = 2'b00; edges(4); chk(2'b00, "menu write protect off again");
        ro = 2'b10;  edges(2); chk(2'b10, "B's slot read-only");
        ro = 2'b00;  edges(2);
        pres[0] = 1'b0; edges(4); chk(2'b01, "A ejected");
        mount(0); edges(300); chk(2'b01, "A swapped: 300 edges after the new mount");
        edges(720); chk(2'b00, "A swapped: settled");
        $display("S12 fdwp bench (CTL=%0d): %0d checks, %0d errors, %0s", CTL, checks, errs, errs == 0 ? "PASS" : "FAIL");
        $finish;
    end
endmodule
