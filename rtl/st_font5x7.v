// S6: 5 x 7 hex font for the bring-up overlay of st_pixw (OVERLAY = 1). One glyph = 7 rows of 5 bits (bit 4 = leftmost
// column); row 7 of the 8-row cell is always 0. Shared by st_pixw and its bench (the bench checks the cell mapping, the
// scaling and the line handling around it, not the shapes: look at the strip the bench prints).
`timescale 1ns / 1ps
module st_font5x7 (
    input  wire [3:0] d,
    input  wire [2:0] row,
    output wire [4:0] bits
);
    reg [34:0] g;
    always @* begin
        case (d)
        4'h0: g = 35'b01110_10001_10011_10101_11001_10001_01110;
        4'h1: g = 35'b00100_01100_00100_00100_00100_00100_01110;
        4'h2: g = 35'b01110_10001_00001_00010_00100_01000_11111;
        4'h3: g = 35'b11110_00001_00001_01110_00001_00001_11110;
        4'h4: g = 35'b00010_00110_01010_10010_11111_00010_00010;
        4'h5: g = 35'b11111_10000_11110_00001_00001_10001_01110;
        4'h6: g = 35'b00110_01000_10000_11110_10001_10001_01110;
        4'h7: g = 35'b11111_00001_00010_00100_01000_01000_01000;
        4'h8: g = 35'b01110_10001_10001_01110_10001_10001_01110;
        4'h9: g = 35'b01110_10001_10001_01111_00001_00010_01100;
        4'hA: g = 35'b01110_10001_10001_11111_10001_10001_10001;
        4'hB: g = 35'b11110_10001_10001_11110_10001_10001_11110;
        4'hC: g = 35'b01110_10001_10000_10000_10000_10001_01110;
        4'hD: g = 35'b11100_10010_10001_10001_10001_10010_11100;
        4'hE: g = 35'b11111_10000_10000_11110_10000_10000_11111;
        default: g = 35'b11111_10000_10000_11110_10000_10000_10000;   // F
        endcase
    end
    // row r (0..6) = g[34-5r -: 5]
    reg [4:0] b;
    always @* begin
        case (row)
        3'd0: b = g[34:30];
        3'd1: b = g[29:25];
        3'd2: b = g[24:20];
        3'd3: b = g[19:15];
        3'd4: b = g[14:10];
        3'd5: b = g[9:5];
        3'd6: b = g[4:0];
        default: b = 5'b00000;
        endcase
    end
    assign bits = b;
endmodule
