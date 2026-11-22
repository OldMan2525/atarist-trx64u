module WF1772IP_TOP_SOC(input CLK, CE, RESETn, CSn, RWn, A1, A0, input [7:0] DATA_IN, output [7:0] DATA_OUT,
  output DATA_EN, input RDn, TR00n, IPn, WPRTn, DDEn, HDTYPE, output MO, WG, WD, STEP, DIRC, DRQ, INTRQ);
  assign DATA_OUT = 8'hff; assign {DATA_EN, MO, WG, WD, STEP, DIRC, DRQ, INTRQ} = 0;
endmodule
