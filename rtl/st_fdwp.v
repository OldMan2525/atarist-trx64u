// S12 (Opus): the floppy write-protect line per drive, as a real ST drive gives it. Written for this project.
// TOS notices a disk change ONLY through write protect (its VBL reads the controller's status; fdc1772: `fd_writeprot = img_wp[fdn]`);
// MegaST's fdc1772 has no disk-change signal of its own. Here, per drive d:
//   wp[d] = the menu setting (live) | the slot's read-only flag | no disk in the drive | 200 ms of machine time after a mount / eject
// A mount or eject = a rising edge of st_fdd's `img_mounted[d]` or a change of the app's `present[d]`. The 200 ms count machine edges
// (`ce`): a menu freeze does not use them up. `flp_wp` and `present` are app registers (another clock): two flops each.
`timescale 1ns / 1ps
module st_fdwp #(
    parameter [22:0] T = 23'd6416800                 // 200 ms of machine edges at 32.084 MHz
) (
    input  wire       clk,                            // the base clock
    input  wire       ce,                             // a machine edge
    input  wire [1:0] flp_wp,                         // FLOPPY_CFG b1:0 (app clock, quasi static)
    input  wire [1:0] present,                        // MOUNT b0 per drive (app clock, quasi static)
    input  wire [1:0] img_mounted,                    // st_fdd (clk)
    input  wire [1:0] img_wp,                         // st_fdd: the slot's read-only flag (clk)
    output reg  [1:0] wp = 2'b11
);
    (* ASYNC_REG = "TRUE" *) reg [1:0] f1 = 2'b00, f2 = 2'b00, p1 = 2'b00, p2 = 2'b00;
    reg  [1:0]  pq = 2'b00, mq = 2'b00;
    reg  [22:0] c0 = 23'd0, c1 = 23'd0;
    wire [1:0]  ev = (img_mounted & ~mq) | (p2 ^ pq);
    always @(posedge clk) begin
        f1 <= flp_wp;  f2 <= f1;
        p1 <= present; p2 <= p1;
        pq <= p2;      mq <= img_mounted;
        if (ev[0]) c0 <= T; else if (ce && c0 != 23'd0) c0 <= c0 - 23'd1;
        if (ev[1]) c1 <= T; else if (ce && c1 != 23'd0) c1 <= c1 - 23'd1;
        wp <= f2 | img_wp | ~p2 | {c1 != 23'd0, c0 != 23'd0};
    end
endmodule
