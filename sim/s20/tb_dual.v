// HDMI (pix_layer.v) and the A/V port (av_rgb.v) both showing the Viking's 1280 x 1024 from one DDR2 with random latency and stalls.
`timescale 1ns/1ps
module tb;
  reg sys=0, ui=0, pc=0; always #15.86 sys=~sys; always #6.667 ui=~ui; always #3.367 pc=~pc;
  reg cpu=0; always #5 cpu=~cpu;
  reg we=0; reg [11:0] a=0; reg [7:0] d=0;
  wire [26:0] va; wire [2:0] vc; wire ven; reg gate=1; wire vrdy=ven&gate; reg [127:0] vq=0; reg vv=0; wire urg;
  wire [23:0] rgb; wire de; wire [11:0] ox; wire [10:0] oy;
  reg [11:0] cx=0; reg [10:0] cy=0;
  always @(posedge pc) if (cx==2199) begin cx<=0; cy<= cy==1124?0:cy+1; end else cx<=cx+1;
  reg [26:0] q[0:63]; reg [5:0] wp=0, rp=0; integer lat[0:63]; integer t=0; integer hold=0; reg [31:0] rnd=32'h1234567;
  localparam [31:0] VIK=32'h01A00000;
  wire [26:0] o = q[rp]-VIK[27:1]; wire [10:0] ln = o/1280; wire [10:0] px0 = o%1280;
  integer k;
  always @(posedge ui) begin t<=t+1; vv<=0; rnd <= {rnd[30:0], rnd[31]^rnd[21]^rnd[1]^rnd[0]};
    if (hold!=0) begin hold<=hold-1; gate<=(hold==1); end else if (rnd[8:0]==0) begin hold<=`BURST; gate<=0; end   // another client / refresh
    if (ven && vrdy && vc==1) begin q[wp]<=va; lat[wp]<=t+20+rnd[12:10]; wp<=wp+1; end
    if (rp!=wp && t>=lat[rp]) begin vv<=1; rp<=rp+1; for (k=0;k<8;k=k+1) vq[16*k+:16] <= {ln[4:0], px0+k[10:0]}; end end
  wire [6:0] cc; wire [15:0] cw_,ch_,cs_; wire [31:0] cf,cb; wire t1,t2,t3; wire arq; wire [26:4] aad; wire [15:0] ast; wire [7:0] an; wire atwo,apair,adn,awa,awb; wire [8:0] awx; wire [127:0] awd;
  pix_layer dut(.clk_sys(cpu),.we(we),.re(1'b0),.addr(a),.wdata(d),.rdata(),.ui_clk(ui),.ui_rst(1'b0),.v_addr(va),.v_cmd(vc),.v_en(ven),.v_rdy(vrdy),
    .v_wdf_data(),.v_wdf_mask(),.v_wdf_wren(),.v_rd_data(vq),.v_rd_data_valid(vv),.v_urgent(urg),
    .av_ctrl(cc),.av_w(cw_),.av_h(ch_),.av_stride(cs_),.av_front(cf),.av_back(cb),.av_cfg_tgl(t1),.av_front_tgl(t2),.av_back_tgl(t3),
    .a_rq_tgl(arq),.a_rq_addr(aad),.a_rq_stride(ast),.a_rq_n(an),.a_rq_two(atwo),.a_rq_pair(apair),.a_done_tgl(adn),.a_we_a(awa),.a_we_b(awb),.a_wa(awx),.a_wd(awd),
    .vclk(sys),.pix(4'd0),.px(10'd0),.py(9'd0),.v60(1'b0),.clk(pc),.ce(1'b1),.hact(12'd1920),.vact(11'd1080),.xact0(12'd280),.yact0(11'd45),
    .rgb_in(24'h0),.de_in(cx>=280&&cy>=45),.hs_in(1'b0),.vs_in(1'b0),.cx_in(cx),.cy_in(cy),.rgb(rgb),.de(de),.hs(),.vs(),.cx(ox),.cy(oy));
  wire xh,xc,xd,xv; wire [23:0] xr;
  av_rgb #(.PORT(0),.AW(8),.FMT2(1)) av(.cpu_clk(cpu),.r_mode(2'd1),.r_std(`STD),.r_col(2'd0),.r_ctrl(cc),.r_w(cw_),.r_h(ch_),.r_stride(cs_),.r_front(cf),.r_back(cb),.cfg_tgl(t1),.front_tgl(t2),.back_tgl(t3),
    .pix_y(9'd0),.vmode(2'd0),.a_rq_tgl(arq),.a_rq_addr(aad),.a_rq_stride(ast),.a_rq_n(an),.a_rq_two(atwo),.a_rq_pair(apair),.a_done_tgl(adn),.ui_clk(ui),.a_we_a(awa),.a_we_b(awb),.a_wa(awx),.a_wd(awd),
    .clk(sys),.r_o(),.g_o(),.b_o(),.syn_n(),.fb(),.x_hs(xh),.x_cs(xc),.x_de(xd),.x_v60(xv),.x_rgb(xr));
  task w32(input [11:0] r, input [31:0] v); integer i; begin for(i=0;i<4;i=i+1) begin @(posedge cpu); #1 we=1; a=r+i; d=v[8*i+:8]; end @(posedge cpu); #1 we=0; repeat(20) @(posedge cpu); end endtask
  reg on=0; integer bad=0, good=0; reg [7:0] u0=0;
  wire [11:0] sx = ox-12'd600; wire [10:0] sy = oy-11'd73; wire [15:0] ep={sy[4:0],sx[10:0]}; wire [23:0] er={ep[15:11],ep[15:13],ep[10:5],ep[10:9],ep[4:0],ep[4:2]};
  always @(posedge pc) if (on && de && ox>=600 && ox<1880 && oy>=73 && oy<1097) if (rgb!==er) bad=bad+1; else good=good+1;
  // A/V: rows shown, samples a row, the source lines asked for; the 11 low bits (g[7:2] = x[10:5], b = x[4:0]) of both averaged lines are the same: x
  integer rows=0, smp=0, avbad=0, maxln=0, minx=9999, maxx=0; reg xd1=0; integer rq=0; reg arq1=0; integer ex; wire [10:0] gx = {xr[15:10],xr[7:3]};
  always @(posedge sys) begin xd1<=xd; arq1<=arq;
    if (on) begin if (xd&&!xd1) begin rows=rows+1; smp=0; end
      if (xd) begin ex=(smp*1280)/1440; if (gx!==ex) avbad=avbad+1; if (gx<minx) minx=gx; if (gx>maxx) maxx=gx; smp=smp+1; end
      if (arq!=arq1) begin rq=rq+1; if ((({4'd0,aad,4'd0}-VIK)/2560)+1 > maxln) maxln=(({4'd0,aad,4'd0}-VIK)/2560)+1; end end end
  initial begin repeat(20) @(posedge cpu);
    w32(12'h084,VIK); w32(12'h090,{16'd1024,16'd1280}); w32(12'h094,2560); w32(12'h0A8,{16'd1024,16'd1280}); w32(12'h098,{16'd28,16'd320}); w32(12'h080,32'h03);
    #45000000; wait(av.ly==4 && av.hc==0); u0=dut.n_under; on=1; wait(av.ly==10); wait(av.ly==4 && av.hc==0); on=0;
    $display("HDMI: %0d pixels right, %0d wrong, late lines %0d; A/V: %0d rows, x %0d..%0d, wrong samples %0d, last source line %0d", good,bad,(dut.n_under-u0),rows,minx,maxx,avbad,maxln);
    $display("%s", (bad==0 && good>1000000 && (dut.n_under-u0)==0 && rows==((`STD==2)?224:272) && avbad==0 && maxx==1279 && maxln>=1018 && maxln<=1023)?"PASS":"FAIL"); $finish; end
endmodule
