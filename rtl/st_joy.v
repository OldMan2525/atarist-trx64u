// S7: the host's two joystick ports on the ST's two ports. Written for this project.
//
// Host joystick bits (c64u / amiga_input.v): {fire, right, left, down, up} = joy[4:0], high active.
// ST port 1 (the joystick port, `joy_stick` of atarist_m65): host joystick 2 (the usual game port of the C64U); ST port 0 (the mouse
// port, `joy_mouse`, {btn2, fire, right, left, down, up}): host joystick 1. cfg[0] swaps the two. The IKBD already lets joystick 0
// replace the mouse (ikbd.sv: `mouse_active` follows whichever changed last), so "joystick as mouse" is port 0 and needs no extra
// switch; cfg[1] = 1 keeps port 0 dead (a joystick plugged in port 1 of the C64U must not move the pointer).
// cfg is quasi static (a register, cpu_clk); the outputs are plain combinational (atarist_m65 re-registers them in clk_2).
// STe pads (cfg_ste_pads = 1): pad A / B in MiSTer's 21 bit format (ste_joypad.v): [0] right, [1] left, [2] down, [3] up, [4] A = fire.
`timescale 1ns / 1ps
module st_joy (
    input  wire [4:0]  joy1,
    input  wire [4:0]  joy2,
    input  wire [1:0]  cfg,
    output wire [5:0]  joy_mouse,
    output wire [4:0]  joy_stick,
    output wire [20:0] ste_pad0,
    output wire [20:0] ste_pad1
);
    wire [4:0] p0 = cfg[0] ? joy2 : joy1;
    wire [4:0] p1 = cfg[0] ? joy1 : joy2;
    assign joy_mouse = cfg[1] ? 6'd0 : {1'b0, p0};
    assign joy_stick = p1;
    function [20:0] pad(input [4:0] j);
        pad = {16'd0, j[4], j[0], j[1], j[2], j[3]};   // {A, up, down, left, right} -> bits 4,3,2,1,0
    endfunction
    assign ste_pad0 = cfg[1] ? 21'd0 : pad(p0);
    assign ste_pad1 = pad(p1);
endmodule
