| S20: the test program of the whole-core Viking and MIDI bench (tb_sys.v): a 192 KB "TOS" of our own at $FC0000.
        .text
        .long   0x00070000, 0x00FC0008
start:  move.w  #0x2700,%sr
        move.b  #4,0xFFFF8001
        lea     0x70000,%sp
| A: the driver's clear: 160 KB with MOVEM.L (the fastest CPU writes)
        lea     0xC28000,%a0
        move.l  #0x00000000,%d0
        move.l  #0xFFFF0000,%d1
        move.l  #0x12345678,%d2
        move.l  #0x9ABCDEF0,%d3
        move.l  #0x0F0F3C3C,%d4
        move.l  #0xAAAA5555,%d5
        move.l  #0x80000001,%d6
        moveq   #-1,%d7
        move.w  #(163840/32)-1,%a6
        move.l  %a6,%a5
1:      movem.l %d0-%d7,-(%a0)
        add.l   #0x01010101,%d0
        subq.w  #1,%a5
        cmpa.w  #0,%a5
        bge     1b
| B: MIDI ACIA: reset, /16 8N1
        move.b  #3,0xFFFFFC04
        move.b  #0x15,0xFFFFFC04
| C: scattered byte, word and long writes and read-modify-writes, a MIDI byte whenever the ACIA is free
        move.l  #0x1357ACE1,%d0
        move.w  #5999,%d6
        lea     0xC00000,%a1
        moveq   #0,%d5
2:      move.l  %d0,%d1
        lsl.l   #7,%d1
        eor.l   %d1,%d0
        move.l  %d0,%d1
        swap    %d1
        lsr.w   #1,%d1
        move.w  %d1,%d2
        move.l  %d0,%d1
        lsr.l   #8,%d1
        eor.l   %d1,%d0
        move.l  %d0,%d3
        and.l   #0x0003FFFE,%d3
        cmp.l   #163836,%d3
        bhs     5f
        move.w  %d0,(%a1,%d3.l)
        move.b  %d2,1(%a1,%d3.l)
        eor.l   %d0,(%a1,%d3.l)
        not.b   (%a1,%d3.l)
5:      btst    #1,0xFFFFFC04
        beq     3f
        cmp.w   #64,%d5
        bhs     3f
        move.b  %d5,%d4
        eor.b   #0x90,%d4
        move.b  %d4,0xFFFFFC06
        addq.w  #1,%d5
3:      dbra    %d6,2b
| D: the blitter in HOG mode: 40 words x 400 lines, a halftone pattern (writes back to back)
        lea     0xFFFF8A00,%a2
        moveq   #15,%d6
        move.w  #0x8421,%d1
4:      move.w  %d1,(%a2)+
        ror.w   #3,%d1
        dbra    %d6,4b
        lea     0xFFFF8A00,%a2
        move.w  #-1,0x28(%a2)
        move.w  #-1,0x2A(%a2)
        move.w  #-1,0x2C(%a2)
        move.w  #2,0x2E(%a2)
        move.w  #82,0x30(%a2)
        move.l  #0xC03210,0x32(%a2)
        move.w  #40,0x36(%a2)
        move.w  #400,0x38(%a2)
        move.b  #1,0x3A(%a2)
        move.b  #3,0x3B(%a2)
        move.b  #0,0x3D(%a2)
        move.b  #0xC0,0x3C(%a2)
        nop
        nop
| done
        move.w  #0x600D,0x600
9:      bra     9b
