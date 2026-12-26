// The Viking switch against the real pix_layer.v: the app's register writes (Video::poll's PX_BACK, then select_picture's set) at a swept
// position in the frame. PASS: every frame from the first with the 1280 x 1024 geometry on is read from the Viking buffer, all 160 words of every line.
`timescale 1ns/1ps
module tb;
  reg sys=0, ui=0, pc=0; always #5 sys=~sys; always #6.667 ui=~ui; always #3.367 pc=~pc;
  reg we=0; reg [11:0] a=0; reg [7:0] d=0; wire [7:0] rd; reg re=0;
  wire [26:0] va; wire [2:0] vc; wire ven; wire vrdy=ven; reg [127:0] vq=0; reg vv=0; wire [127:0] wd; wire [15:0] wm; wire ww; wire urg;
  wire [23:0] rgb; wire de,hs,vs; wire [11:0] ox; wire [10:0] oy;
  // 1080p raster
  reg [11:0] cx=0; reg [10:0] cy=0; 
  always @(posedge pc) if (cx==2199) begin cx<=0; cy<= cy==1124?0:cy+1; end else cx<=cx+1;
  wire den = cx>=280 && cy>=45;
  // DDR2: every word tells its own address
  reg [26:0] q[0:63]; reg [5:0] wp=0, rp=0; integer lat[0:63]; integer t=0;
  always @(posedge ui) begin t<=t+1; vv<=0;
    if (ven && vrdy && vc==1) begin q[wp]<=va; lat[wp]<=t+22; wp<=wp+1; end
    if (rp!=wp && t>=lat[rp]) begin vv<=1; vq<={8{ q[rp][18:3] }}; rp<=rp+1; end end
  pix_layer dut(.clk_sys(sys),.we(we),.re(re),.addr(a),.wdata(d),.rdata(rd),.ui_clk(ui),.ui_rst(1'b0),.v_addr(va),.v_cmd(vc),.v_en(ven),.v_rdy(vrdy),
    .v_wdf_data(wd),.v_wdf_mask(wm),.v_wdf_wren(ww),.v_rd_data(vq),.v_rd_data_valid(vv),.v_urgent(urg),.a_rq_tgl(1'b0),.a_rq_addr(23'd0),.a_rq_stride(16'd0),.a_rq_n(8'd0),.a_rq_two(1'b0),.a_rq_pair(1'b0),
    .vclk(sys),.pix(4'd0),.px(10'd0),.py(9'd0),.v60(1'b0),.clk(pc),.ce(1'b1),.hact(12'd1920),.vact(11'd1080),.xact0(12'd280),.yact0(11'd45),
    .rgb_in(24'h123456),.de_in(den),.hs_in(1'b0),.vs_in(1'b0),.cx_in(cx),.cy_in(cy),.rgb(rgb),.de(de),.hs(hs),.vs(vs),.cx(ox),.cy(oy));
  task w32(input [11:0] r, input [31:0] v); integer i; begin for(i=0;i<4;i=i+1) begin @(posedge sys); #1 we=1; a=r+i; d=v[8*i+:8]; end @(posedge sys); #1 we=0; repeat(20) @(posedge sys); end endtask
  // a frame's reads: base seen, words
  reg [26:0] fb=0; integer words=0; reg first=1; reg vikgeo=0; integer badb=0, badw=0, frames=0, n, badpix=0;
  localparam [31:0] VIK=32'h01A00000, ST=32'h01480000;
  reg [26:0] last=0; always @(posedge ui) if (ven && vrdy && vc==1) begin last<=va; if (first) begin fb<=va; first<=0; end words<=words+1; end
  // the pixel shown at output (x,y) of the 1:1 picture must be word (y*160 + x/8) of the Viking buffer
  wire [11:0] sx = ox-12'd280-12'd320; wire [10:0] sy = oy-11'd45-11'd28;
  wire [26:0] ea = VIK[27:1] + sy*27'd1280 + {sx[11:3],3'b000}; wire [15:0] ep = ea[18:3];
  wire [23:0] er = {ep[15:11],ep[15:13],ep[10:5],ep[10:9],ep[4:0],ep[4:2]};
  always @(posedge pc) if (vikgeo && de && ox>=600 && ox<1880 && oy>=73 && oy<1097 && rgb!==er) badpix<=badpix+1;
  integer pos; integer sweep, tot=0, wrong=0;
  initial begin
    repeat(20) @(posedge sys);
    for (sweep=0; sweep<`N; sweep=sweep+1) begin
      vikgeo=0;
      // the ST's picture, 640 x 400 at 2x
      w32(12'h080,0); w32(12'h084,ST); w32(12'h090,{16'd400,16'd640}); w32(12'h094,1280); w32(12'h0A8,{16'd800,16'd1280}); w32(12'h098,{16'd140,16'd320}); w32(12'h080,32'h03);
      @(posedge pc) while(!(cy==0&&cx==100)) @(posedge pc);  @(posedge pc) while(!(cy==0&&cx==100)) @(posedge pc);
      pos = (sweep*1125)/`N; while(cy!=pos) @(posedge pc);
      w32(12'h088, ST+(sweep&3)*32'h80000);                 // Video::poll: the ST's newest buffer
      // Video::select_picture(1) -> write_set
      w32(12'h080,0); w32(12'h0A0,0); w32(12'h084,VIK); w32(12'h090,{16'd1024,16'd1280}); w32(12'h094,2560); w32(12'h0A8,{16'd1024,16'd1280}); w32(12'h098,{16'd28,16'd320}); w32(12'h09C,255); w32(12'h080,32'h03);
      `ifdef REASSERT
      w32(12'h088,VIK);
      `endif
      while(cy!=1100) @(posedge pc); while(cy!=0) @(posedge pc); #1 first=1; words=0; while(cx<50) @(posedge pc); vikgeo=1; badpix=0;
      while(cy!=1110) @(posedge pc);
      tot=tot+1; if (fb!==VIK[27:1] || words!=163840 || badpix!=0) wrong=wrong+1;
      if (sweep<4) $display("switch at line %0d: base read %h (want %h), %0d words (want 163840), wrong pixels %0d", pos, {fb,1'b0}, VIK, words, badpix);
    end
    $display("%s: %0d of %0d switches show a wrong picture", wrong?"FAIL":"PASS", wrong, tot); $finish;
  end
endmodule
