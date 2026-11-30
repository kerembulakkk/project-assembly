# CMPE 230 2nd Project

.equ SYS_READ,      0
.equ SYS_WRITE,     1
.equ SYS_EXIT,      60

.equ STDIN,         0
.equ STDOUT,        1

.equ MAX_ORDERS,    10
.equ MAX_TICKS,     1024
.equ IN_BUF_SIZE,   4096
.equ OUT_BUF_SIZE,  4096

.equ RULE_FIRST,    0
.equ RULE_QUICK,    1
.equ RULE_TURNS,    2

# Order struct layout (32 bytes per order):
#   0: id            (1 byte)
#   1: in_station    (1 byte) - 1 if currently in cur_station queue
#   2: pending_enter (1 byte) - 1 if entering cur_station at start of cur_tick
#   3: pad           (1 byte)
#   4: arrival       (4 bytes, int32)
#   8: work[0]       (4 bytes, int32) - Prep
#  12: work[1]       (4 bytes, int32) - Cook
#  16: work[2]       (4 bytes, int32) - Plate
#  20: cur_station   (4 bytes, int32) - -1: unarrived, 0..2: station, 3: served
#  24: entry_time    (4 bytes, int32)
#  28: serve_time    (4 bytes, int32)
.equ ORDER_SIZE,    32

# Station struct layout (32 bytes per station):
#   0: rule            (4 bytes, int32)
#   4: q               (4 bytes, int32)
#   8: active_order    (4 bytes, int32) - used by FIRST (-1 if none)
#  12: turn_used       (4 bytes, int32) - used by TURNS-q
#  16: pending_requeue (4 bytes, int32) - used by TURNS-q (-1 if none)
#  20: q_len           (4 bytes, int32) - used by TURNS-q
.equ STATION_SIZE,  32
.equ QUEUE_STRIDE,  16

.section .bss
.align 16
in_buf:         .skip IN_BUF_SIZE
out_buf:        .skip OUT_BUF_SIZE
timelines:      .skip 3 * MAX_TICKS
orders:         .skip MAX_ORDERS * ORDER_SIZE
stations:       .skip 3 * STATION_SIZE
station_queues: .skip 3 * QUEUE_STRIDE
num_orders:     .skip 4
served_count:   .skip 4
cur_tick:       .skip 4

.section .text
.global _start

_start:
    call    read_all_input
    call    parse_input

    movq    $SYS_EXIT, %rax
    xorq    %rdi, %rdi
    syscall

# -----------------------------------------------------------------------------
# read_all_input: Reads stdin into in_buf until '\n' or EOF.
# -----------------------------------------------------------------------------
read_all_input:
    pushq   %rbx
    pushq   %r12

    leaq    in_buf(%rip), %rbx
    xorq    %r12, %r12                  # total bytes read

1:
    movq    $(IN_BUF_SIZE - 1), %rdx
    subq    %r12, %rdx
    cmpq    $0, %rdx
    jle     3f

    movq    $SYS_READ, %rax
    movq    $STDIN, %rdi
    leaq    (%rbx, %r12), %rsi
    syscall
    cmpq    $0, %rax
    jle     3f

    addq    %rax, %r12
    cmpb    $'\n', -1(%rbx, %r12)
    jne     1b

3:
    movb    $0, (%rbx, %r12)            # null-terminate buffer
    popq    %r12
    popq    %rbx
    ret

# -----------------------------------------------------------------------------
# skip_spaces: Advances %rsi past ' ' characters.
# -----------------------------------------------------------------------------
skip_spaces:
1:
    cmpb    $' ', (%rsi)
    jne     2f
    incq    %rsi
    jmp     1b
2:
    ret

# -----------------------------------------------------------------------------
# parse_uint: Parses non-negative decimal integer at %rsi into %eax, advancing %rsi.
# -----------------------------------------------------------------------------
parse_uint:
    xorl    %eax, %eax
1:
    movzbl  (%rsi), %ecx
    subl    $'0', %ecx
    cmpl    $9, %ecx
    ja      2f
    imull   $10, %eax, %eax
    addl    %ecx, %eax
    incq    %rsi
    jmp     1b
2:
    ret

# -----------------------------------------------------------------------------
# parse_input: Parses the 3 station rules and 1..10 order specifications.
# -----------------------------------------------------------------------------
parse_input:
    pushq   %rbx
    pushq   %r12

    leaq    in_buf(%rip), %rsi
    leaq    stations(%rip), %rbx
    xorl    %r12d, %r12d                # station index s = 0..2

parse_rules_loop:
    cmpl    $3, %r12d
    jge     parse_orders_init

    call    skip_spaces
    movzbl  (%rsi), %eax

    cmpl    $'F', %eax
    je      rule_is_first
    cmpl    $'Q', %eax
    je      rule_is_quick

    # Must be TURNS-q
    movl    $RULE_TURNS, 0(%rbx)
    addq    $6, %rsi                    # skip "TURNS-"
    movzbl  (%rsi), %ecx
    subl    $'0', %ecx
    movl    %ecx, 4(%rbx)               # q
    jmp     advance_past_rule

rule_is_first:
    movl    $RULE_FIRST, 0(%rbx)
    movl    $0, 4(%rbx)
    jmp     advance_past_rule

rule_is_quick:
    movl    $RULE_QUICK, 0(%rbx)
    movl    $0, 4(%rbx)

advance_past_rule:
    movl    $-1, 8(%rbx)                # active_order = -1
    movl    $0, 12(%rbx)                # turn_used = 0
    movl    $-1, 16(%rbx)               # pending_requeue = -1
    movl    $0, 20(%rbx)                # q_len = 0

1:
    movzbl  (%rsi), %eax
    cmpl    $' ', %eax
    je      2f
    cmpl    $'\n', %eax
    je      2f
    cmpl    $'\r', %eax
    je      2f
    testl   %eax, %eax
    jz      2f
    incq    %rsi
    jmp     1b
2:
    addq    $STATION_SIZE, %rbx
    incl    %r12d
    jmp     parse_rules_loop

parse_orders_init:
    leaq    orders(%rip), %rbx
    xorl    %r12d, %r12d                # order count

parse_orders_loop:
    call    skip_spaces
    movzbl  (%rsi), %eax
    cmpl    $'\n', %eax
    je      parse_done
    cmpl    $'\r', %eax
    je      parse_done
    testl   %eax, %eax
    jz      parse_done

    # Order ID and initial flags
    movb    %al, 0(%rbx)                # id
    movb    $0, 1(%rbx)                 # in_station = 0
    movb    $0, 2(%rbx)                 # pending_enter = 0
    addq    $2, %rsi                    # skip ID and '-'

    # arrival
    call    parse_uint
    movl    %eax, 4(%rbx)
    incq    %rsi                        # skip '-'

    # prep
    call    parse_uint
    movl    %eax, 8(%rbx)
    incq    %rsi                        # skip '-'

    # cook
    call    parse_uint
    movl    %eax, 12(%rbx)
    incq    %rsi                        # skip '-'

    # plate
    call    parse_uint
    movl    %eax, 16(%rbx)

    movl    $-1, 20(%rbx)               # cur_station = -1
    movl    $0, 24(%rbx)                # entry_time = 0
    movl    $0, 28(%rbx)                # serve_time = 0

    addq    $ORDER_SIZE, %rbx
    incl    %r12d
    jmp     parse_orders_loop

parse_done:
    movl    %r12d, num_orders(%rip)
    popq    %r12
    popq    %rbx
    ret