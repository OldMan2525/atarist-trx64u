// The edited layer and A/V scan-out against the unedited ones in lockstep: every picture up to 960 wide (formats 1 and 2, smoothing on and off,
// scaled and 1:1), page flips running: identical outputs and reads in every clock.
`timescale 1ns/1ps
module tb;
  reg sys=0, ui=0, pc=0; always #15.86 sys=~sys; always #6.667 ui=~ui; always #3.367 pc=~pc; reg cpu=0; always #5 cpu=~cpu;
  reg we=0; reg [11:0] a=0; reg [7:0] d=0; reg [11:0] cx=0; reg [10:0] cy=0;
  always @(posedge pc) if (cx==2199) begin cx<=0; cy<= cy==1124?0:cy+1; end else cx<=cx+1;
  integer diff=0, clks=0; reg [31:0] r=32'hdeadbeef;
  `define SIDE(N,P,A) \
  wire [26:0] va``N; wire [2:0] vc``N; wire ven``N; reg [127:0] vq``N=0; reg vv``N=0; wire u``N; wire [23:0] rgb``N; wire de``N; wire [11:0] ox``N; wire [10:0] oy``N; \
  reg [26:0] q``N[0:63]; reg [5:0] wp``N=0, rp``N=0; integer lat``N[0:63]; integer t``N=0; \
  always @(posedge ui) begin t``N<=t``N+1; vv``N<=0; if (ven``N && vc``N==1) begin q``N[wp``N]<=va``N; lat``N[wp``N]<=t``N+25; wp``N<=wp``N+1; end \
    if (rp``N!=wp``N && t``N>=lat``N[rp``N]) begin vv``N<=1; rp``N<=rp``N+1; vq``N<={4{ {5'd0,q``N[rp``N]} * 32'h9E3779B1 }} ^ {q``N[rp``N],37'd0,q``N[rp``N],37'd0}; end end \
  wire [6:0] cc``N; wire [15:0] cw``N,ch``N,cs``N; wire [31:0] cf``N,cb``N; wire ta``N,tb``N,tc``N,arq``N,atwo``N,apr``N,adn``N,awa``N,awb``N; wire [26:4] aad``N; wire [15:0] ast``N; wire [7:0] an``N; wire [8:0] awx``N; wire [127:0] awd``N; wire [23:0] xr``N; wire xd``N; \
  P dut``N(.clk_sys(cpu),.we(we),.re(1'b0),.addr(a),.wdata(d),.rdata(),.ui_clk(ui),.ui_rst(1'b0),.v_addr(va``N),.v_cmd(vc``N),.v_en(ven``N),.v_rdy(ven``N), \
    .v_wdf_data(),.v_wdf_mask(),.v_wdf_wren(),.v_rd_data(vq``N),.v_rd_data_valid(vv``N),.v_urgent(u``N),.av_ctrl(cc``N),.av_w(cw``N),.av_h(ch``N),.av_stride(cs``N),.av_front(cf``N),.av_back(cb``N),.av_cfg_tgl(ta``N),.av_front_tgl(tb``N),.av_back_tgl(tc``N), \
    .a_rq_tgl(arq``N),.a_rq_addr(aad``N),.a_rq_stride(ast``N),.a_rq_n(an``N),.a_rq_two(atwo``N),.a_rq_pair(apr``N),.a_done_tgl(adn``N),.a_we_a(awa``N),.a_we_b(awb``N),.a_wa(awx``N),.a_wd(awd``N), \
    .vclk(sys),.pix(4'd0),.px(10'd0),.py(9'd0),.v60(1'b0),.clk(pc),.ce(1'b1),.hact(12'd1920),.vact(11'd1080),.xact0(12'd280),.yact0(11'd45),.rgb_in({cx,cy,1'b0}),.de_in(cx>=280&&cy>=45),.hs_in(1'b0),.vs_in(1'b0),.cx_in(cx),.cy_in(cy),.rgb(rgb``N),.de(de``N),.hs(),.vs(),.cx(ox``N),.cy(oy``N)); \
  A #(.PORT(0),.AW(8),.FMT2(1)) av``N(.cpu_clk(cpu),.r_mode(2'd1),.r_std(2'd2),.r_col(2'd0),.r_ctrl(cc``N),.r_w(cw``N),.r_h(ch``N),.r_stride(cs``N),.r_front(cf``N),.r_back(cb``N),.cfg_tgl(ta``N),.front_tgl(tb``N),.back_tgl(tc``N), \
    .pix_y(9'd0),.vmode(2'd0),.a_rq_tgl(arq``N),.a_rq_addr(aad``N),.a_rq_stride(ast``N),.a_rq_n(an``N),.a_rq_two(atwo``N),.a_rq_pair(apr``N),.a_done_tgl(adn``N),.ui_clk(ui),.a_we_a(awa``N),.a_we_b(awb``N),.a_wa(awx``N),.a_wd(awd``N), \
    .clk(sys),.r_o(),.g_o(),.b_o(),.syn_n(),.fb(),.x_hs(),.x_cs(),.x_de(xd``N),.x_v60(),.x_rgb(xr``N));
  `SIDE(0,pix_old,av_old)
  `SIDE(1,pix_layer,av_rgb)
  always @(posedge pc) begin clks=clks+1; if (rgb0!==rgb1 || de0!==de1) diff=diff+1; end
  always @(posedge ui) if (ven0!==ven1 || (ven0 && va0!==va1) || u0!==u1) diff=diff+1;
  always @(posedge sys) if (xd0!==xd1 || (xd0 && xr0!==xr1)) diff=diff+1;
  task w32(input [11:0] g, input [31:0] v); integer i; begin for(i=0;i<4;i=i+1) begin @(posedge cpu); #1 we=1; a=g+i; d=v[8*i+:8]; end @(posedge cpu); #1 we=0; repeat(20) @(posedge cpu); end endtask
  integer n, f, w, h, ow, oh, bpp;
  initial begin repeat(20) @(posedge cpu);
    for (n=0;n<14;n=n+1) begin r = r*32'd1664525+32'd1013904223;
      case (n) 0: begin w=640;h=400;ow=1280;oh=800;f=7'h03; end 1: begin w=960;h=540;ow=1920;oh=1080;f=7'h03; end 2: begin w=640;h=400;ow=1728;oh=1080;f=7'h43; end 3: begin w=720;h=512;ow=1440;oh=1024;f=7'h45; end
      default: begin f = r[30]?7'h43:7'h03; if (r[29]) f=(f&7'h71)|7'h04; w=160+(r[9:0]%800); h=200+(r[19:10]%(r[28]?360:460)); ow=w+(r[27:16]%(1919-w)); oh=h+(r[15:5]%(1079-h)); f=f|1; end endcase
      bpp=(f[3:1]==2)?4:2;
      w32(12'h080,0); w32(12'h084,32'h01000000+n*32'h100000); w32(12'h090,{h[15:0],w[15:0]}); w32(12'h094,(w*bpp+15)&~15); w32(12'h0A8,{oh[15:0],ow[15:0]}); w32(12'h098,{16'd0,16'd0}); w32(12'h080,f);
      repeat(3) begin @(posedge pc) while(cy!=300) @(posedge pc); w32(12'h088,32'h01000000+(r[7:4]*32'h40000)); while(cy!=301) @(posedge pc); while(cy!=2) @(posedge pc); end
      if (diff!=0) begin $display("DIFF in case %0d w %0d h %0d ow %0d oh %0d ctrl %h",n,w,h,ow,oh,f); n=99; end end
    $display("lockstep: %0d pixel clocks, %0d differences", clks, diff); $display(diff==0?"PASS":"FAIL"); $finish; end
endmodule
