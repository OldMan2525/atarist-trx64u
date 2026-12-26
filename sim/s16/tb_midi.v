// S16 bench: bytes written into st_midi come out as 31250 baud 8N1 (decoded at mid-bit), in order, none lost while `free` is obeyed;
// (the bench writes while free > 1: its write lands one clock after it looks, the app reads free before each burst instead).
// The bench runs at 16 clocks per bit (tick always 1); on the board a bit is 32 ticks of machine time (S21; sim/s21/tb_link.v).
module tb_midi;
    reg clk = 0, rst = 1, we = 0; reg [7:0] d = 0;
    wire [6:0] free; wire txd;
    st_midi #(.DIV(16)) dut (.clk(clk), .rst(rst), .tick(1'b1), .we(we), .d(d), .free(free), .txd(txd));
    always #5 clk = ~clk;
    localparam integer DIV = 16, N = 300;
    reg [7:0] sent [0:N-1]; integer ns = 0, nr = 0, bad = 0, i, k;
    reg [7:0] b;
    // receiver
    initial begin
        @(negedge rst);
        forever begin
            @(negedge txd);
            repeat (DIV/2) @(posedge clk);
            if (txd !== 1'b0) bad = bad + 1;            // start bit
            for (k = 0; k < 8; k = k + 1) begin repeat (DIV) @(posedge clk); b[k] = txd; end
            repeat (DIV) @(posedge clk);
            if (txd !== 1'b1) bad = bad + 1;            // stop bit
            if (b !== sent[nr]) begin bad = bad + 1; $display("mismatch %0d: %02x want %02x", nr, b, sent[nr]); end
            nr = nr + 1;
        end
    end
    initial begin
        repeat (5) @(posedge clk); rst = 0;
        // bursts that fill the FIFO, as the app does: write while free != 0
        while (ns < N) begin
            @(posedge clk);
            if (free > 1 && ($random & 3) != 0) begin we <= 1; d <= $random; sent[ns] = 0; end else we <= 0;
            if (we) ; // no-op
            #1; if (we) begin sent[ns] = d; ns = ns + 1; end
        end
        @(posedge clk) we <= 0;
        for (i = 0; i < N*DIV*12 && nr < N; i = i + 1) @(posedge clk);
        repeat (DIV*2) @(posedge clk);
        $display("S16 midi: sent %0d received %0d bad %0d free %0d | %s", ns, nr, bad, free, (nr == N && bad == 0 && free == 64) ? "PASS" : "FAIL");
        $finish;
    end
endmodule
