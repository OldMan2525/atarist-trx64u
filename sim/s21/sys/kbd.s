| S21: the test program of the whole-core keyboard bench (tb_kbd.v): reads every byte of the keyboard ACIA by polling while the memory is worked hard.
| $600 mark, $602 errors (overrun / framing), $604 bytes so far, $608 the cold reads address, $1000.. the bytes
        .text
        .long   0x00070000, 0x00FC0008
start:  move.w  #0x2700,%sr
        move.b  #0x0A,0xFFFF8001
        lea     0x70000,%sp
        clr.l   0x602
        clr.l   0x608
        lea     0x1000,%a6
        moveq   #0,%d7
        move.b  #3,0xFFFFFC00
        move.b  #0x16,0xFFFFFC00
        move.w  #0x600D,0x600
| the phases: 0 quiet, 1 column writes, 2 cold reads (each in another line, 1 MB), 3 block copy; each about 6 ms
main:   moveq   #0,%d6
ph:     move.w  #20,%d5
rep:    bsr     poll
        cmp.w   #1,%d6
        beq     p1
        cmp.w   #2,%d6
        beq     p2
        cmp.w   #3,%d6
        beq     p3
        move.w  #180,%d0
1:      dbra    %d0,1b
        bra     nx
p1:     lea     0x80000,%a0
        move.w  #95,%d0
        moveq   #80,%d1
1:      not.b   (%a0)
        adda.w  %d1,%a0
        dbra    %d0,1b
        bra     nx
p2:     move.l  0x608,%d3
        and.l   #0x0FFFFE,%d3
        lea     0x80000,%a0
        move.w  #170,%d0
1:      move.w  (%a0,%d3.l),%d2
        add.l   #0x1810,%d3
        and.l   #0x0FFFFE,%d3
        dbra    %d0,1b
        add.l   #0x12,%d3
        move.l  %d3,0x608
        bra     nx
p3:     lea     0x20000,%a0
        lea     0x48100,%a1
        move.w  #30,%d0
1:      movem.l (%a0)+,%d1-%d4/%a2-%a5
        movem.l %d1-%d4/%a2-%a5,(%a1)
        lea     32(%a1),%a1
        dbra    %d0,1b
nx:     dbra    %d5,rep
        addq.w  #1,%d6
        cmp.w   #4,%d6
        bne     ph
        btst    #1,0xFFFFFC00
        beq     main
        move.b  #0x1C,0xFFFFFC02
        bra     main
poll:   move.b  0xFFFFFC00,%d0
        btst    #0,%d0
        beq     3f
        and.b   #0x30,%d0
        beq     2f
        addq.w  #1,0x602
2:      move.b  0xFFFFFC02,(%a6)+
        addq.w  #1,%d7
        move.w  %d7,0x604
3:      rts
