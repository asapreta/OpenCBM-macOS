; sim65 executable header. No C runtime occupies the 1541 zero-page jobs.
.setcpu "6502"
.segment "HEADER"
.byte "sim65", 2, 0, $80
.word $2000, start

.segment "CODE"
start:
    ldx #0
initialise:
    lda #0
    sta $00,x
    inx
    cpx #5
    bne initialise

    jsr reset_fixture
    jsr $0500
    lda $05ff
    cmp #$42
    bne fail
    lda $1c00
    cmp #$02
    bne fail
    lda $1c0c
    cmp #$e0
    bne fail

    jsr reset_fixture
    lda #$90
    sta $00
    jsr $0500
    jsr check_refusal
    lda #0
    sta $00

    jsr reset_fixture
    lda #$c0
    sta $1c0c
    jsr $0500
    jsr check_refusal

    jsr reset_fixture
    lda #35
    sta $22
    jsr $0500
    jsr check_refusal

    jsr reset_fixture
    lda #$06
    sta $1c00
    jsr $0500
    lda $05ff
    cmp #$11
    bne fail
    lda $1c00
    cmp #$06
    bne fail
    lda #0
    jmp $fff9
fail:
    lda #1
    jmp $fff9

reset_fixture:
    ldx #0
copy:
    lda program,x
    sta $0500,x
    inx
    bne copy
    lda #18
    sta $22
    lda #0
    sta $02fe
    lda #$02
    sta $1c00
    lda #$e0
    sta $1c0c
    rts

check_refusal:
    lda $05ff
    cmp #$11
    bne fail
    lda $1c00
    cmp #$02
    bne fail
    rts

program:
.incbin "lib/clean-head.bin"
