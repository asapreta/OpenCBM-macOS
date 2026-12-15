; A single self-terminating cycle for the 1541 disk controller.
; Never reads sectors, issues a DOS write job, or touches the write gate.
.setcpu "6502"
.segment "CODE"

port   = $1c00
motor  = $04
result = $05ff

entry:
    php
    sei
    cld
    pha
    txa
    pha
    tya
    pha

    ; Test the job queue, head position and idle spindle before touching I/O.
    ldx #4
check_jobs:
    lda $00,x
    bmi refused
    dex
    bpl check_jobs
    lda $22
    cmp #3
    bcc refused
    cmp #31
    bcs refused
    lda $02fe
    bne refused
    lda $1c0c                 ; CB2 must already be high (read mode)
    and #$e0
    cmp #$e0
    bne refused
    lda port
    bit motor_mask
    bne refused

    pha
    ora #motor
    sta port
    jsr spin
    jsr inward
    jsr inward
    jsr inward
    jsr inward
    jsr spin
    jsr outward
    jsr outward
    jsr outward
    jsr outward
    jsr spin
    pla
    sta port                  ; original motor-off state and original phase
    lda #$42
    bne finish
refused:
    lda #$11
finish:
    sta result
    pla
    tay
    pla
    tax
    pla
    plp
    rts

inward:
    lda port
    clc
    adc #1
    jmp step
outward:
    lda port
    sec
    sbc #1
step:
    and #3
    sta phase
    lda port
    and #$fc
    ora phase
    sta port
    ldy #12                  ; ~21 ms to settle after a half-track step
    jsr delay_y
    rts
spin:
    ldx #11                  ; ~5.1 s at the 1541's 1 MHz CPU clock
delay:
    ldy #0
    jsr delay_y
    dex
    bne delay
    rts
delay_y:
outer:
    lda #0
inner:
    sec
    sbc #1
    bne inner
    dey
    bne outer
    rts

phase:      .byte 0
motor_mask: .byte motor
.res $ff - (* - entry), 0
.byte 0                      ; result marker is reset when this image is uploaded
