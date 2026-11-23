// Lint / elaboration stubs of the Xilinx primitives st_core.v / layer2_atarist.v use (the real ones come with Vivado). Not for synthesis.
module BUFG (input I, output O); assign O = I; endmodule
module BUFGCE (input I, input CE, output O);
    reg ce_l = 1'b0;
    always @(*) if (!I) ce_l = CE;
    assign O = I & ce_l;
endmodule
