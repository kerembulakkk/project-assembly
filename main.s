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
    call    run_simulation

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

# -----------------------------------------------------------------------------
# run_simulation: Executes tick-by-tick simulation until all orders are served.
# -----------------------------------------------------------------------------
run_simulation:
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $16, %rsp                   # local array selected[0..2] at (%rsp)

    leaq    orders(%rip), %rbx          # %rbx = orders base
    leaq    stations(%rip), %r12        # %r12 = stations base
    movl    num_orders(%rip), %r13d     # %r13d = num_orders
    xorl    %r14d, %r14d                # %r14d = cur_tick
    xorl    %r15d, %r15d                # %r15d = served_count

sim_tick_loop:
    cmpl    %r13d, %r15d
    jge     sim_done

    # =========================================================================
    # STEP 1: Update queues (new arrivals + station transitions in input order)
    # =========================================================================
    xorl    %ecx, %ecx                  # order index i = 0..num_orders-1
step1_order_loop:
    cmpl    %r13d, %ecx
    jge     step2_select_and_process

    movslq  %ecx, %rax
    shlq    $5, %rax                    # i * 32
    leaq    (%rbx, %rax), %rdx          # &orders[i]

    cmpl    $-1, 20(%rdx)               # cur_station
    jne     step1_check_pending

    # Check if order arrives at cur_tick
    cmpl    %r14d, 4(%rdx)              # arrival == cur_tick
    jne     step1_next_order

    # Find first station s in 0..2 with work[s] > 0
    xorl    %r8d, %r8d
find_first_station:
    cmpl    $3, %r8d
    jge     step1_next_order
    movslq  %r8d, %r9
    movl    8(%rdx, %r9, 4), %r10d      # work[s]
    testl   %r10d, %r10d
    jnz     found_first_station
    incl    %r8d
    jmp     find_first_station

found_first_station:
    movl    %r8d, 20(%rdx)              # cur_station = s
    movl    %r14d, 24(%rdx)             # entry_time = cur_tick
    movb    $1, 2(%rdx)                 # pending_enter = 1

step1_check_pending:
    cmpb    $0, 2(%rdx)                 # pending_enter
    je      step1_next_order

    movb    $0, 2(%rdx)                 # pending_enter = 0
    movb    $1, 1(%rdx)                 # in_station = 1

step1_next_order:
    incl    %ecx
    jmp     step1_order_loop

    # =========================================================================
    # STEP 2 & 3: Select orders, record timelines, decrement remaining work
    # =========================================================================
step2_select_and_process:
    xorl    %ecx, %ecx                  # station s = 0..2

step2_station_loop:
    cmpl    $3, %ecx
    jge     step4_completions

    movslq  %ecx, %rax
    shlq    $5, %rax
    leaq    (%r12, %rax), %rdx          # &stations[s]
    movl    0(%rdx), %eax               # rule

    cmpl    $RULE_FIRST, %eax
    je      select_first

    # Other rules will be added in subsequent commits
    movl    $-1, %edi
    jmp     station_chosen

# --- Rule FIRST ---
select_first:
    movl    8(%rdx), %edi               # active_order
    cmpl    $-1, %edi
    jne     station_chosen

    movl    $-1, %edi                   # best_idx = -1
    movl    $0x7fffffff, %r8d           # best_entry = INF
    xorl    %r9d, %r9d                  # i = 0
1:
    cmpl    %r13d, %r9d
    jge     2f
    movslq  %r9d, %rax
    shlq    $5, %rax
    leaq    (%rbx, %rax), %r10          # &orders[i]
    cmpb    $0, 1(%r10)                 # in_station
    je      3f
    cmpl    %ecx, 20(%r10)              # cur_station == s
    jne     3f
    movl    24(%r10), %r11d             # entry_time
    cmpl    %r8d, %r11d
    jge     3f                          # strict '<' breaks ties by input order
    movl    %r11d, %r8d
    movl    %r9d, %edi
3:
    incl    %r9d
    jmp     1b
2:
    movl    %edi, 8(%rdx)               # active_order = chosen

# --- Record timeline and process 1 unit of work ---
station_chosen:
    movslq  %ecx, %rax
    movl    %edi, (%rsp, %rax, 4)       # selected[s] = %edi

    leaq    timelines(%rip), %r8
    movslq  %ecx, %rax
    shlq    $10, %rax                   # s * 1024
    addq    %rax, %r8
    movslq  %r14d, %r9                  # cur_tick

    cmpl    $-1, %edi
    jne     record_active_dish

    movb    $'.', (%r8, %r9)            # timelines[s][cur_tick] = '.'
    jmp     step2_next_station

record_active_dish:
    movslq  %edi, %rax
    shlq    $5, %rax
    leaq    (%rbx, %rax), %r10          # &orders[chosen]
    movb    0(%r10), %al                # orders[chosen].id
    movb    %al, (%r8, %r9)             # timelines[s][cur_tick] = id

    movslq  %ecx, %rax
    decl    8(%r10, %rax, 4)            # work[s]--

step2_next_station:
    incl    %ecx
    jmp     step2_station_loop

    # =========================================================================
    # STEP 4: Handle completions
    # =========================================================================
step4_completions:
    xorl    %ecx, %ecx                  # station s = 0..2

step4_station_loop:
    cmpl    $3, %ecx
    jge     step5_advance_tick

    movslq  %ecx, %rax
    movl    (%rsp, %rax, 4), %edi       # selected[s]
    cmpl    $-1, %edi
    je      step4_next_station

    movslq  %edi, %rax
    shlq    $5, %rax
    leaq    (%rbx, %rax), %rdx          # &orders[chosen]
    movslq  %ecx, %rax
    shlq    $5, %rax
    leaq    (%r12, %rax), %r8           # &stations[s]

    movslq  %ecx, %rax
    movl    8(%rdx, %rax, 4), %r9d      # remaining work[s]
    movl    0(%r8), %r10d               # rule

    testl   %r9d, %r9d
    jnz     step4_next_station

    # Order completed station s during cur_tick
    movb    $0, 1(%rdx)                 # in_station = 0

    cmpl    $RULE_FIRST, %r10d
    jne     1f
    movl    $-1, 8(%r8)                 # active_order = -1
1:
    # Find next required station in (s+1)..2
    movl    %ecx, %r9d
    incl    %r9d
find_next_station:
    cmpl    $3, %r9d
    jge     order_completely_served
    movslq  %r9d, %rax
    movl    8(%rdx, %rax, 4), %r11d     # work[next_s]
    testl   %r11d, %r11d
    jnz     schedule_next_station
    incl    %r9d
    jmp     find_next_station

schedule_next_station:
    movl    %r9d, 20(%rdx)              # cur_station = next_s
    movl    %r14d, %eax
    incl    %eax
    movl    %eax, 24(%rdx)              # entry_time = cur_tick + 1
    movb    $1, 2(%rdx)                 # pending_enter = 1
    jmp     step4_next_station

order_completely_served:
    movl    $3, 20(%rdx)                # cur_station = 3 (served)
    movl    %r14d, %eax
    incl    %eax
    movl    %eax, 28(%rdx)              # serve_time = cur_tick + 1
    incl    %r15d                       # served_count++

step4_next_station:
    incl    %ecx
    jmp     step4_station_loop

    # =========================================================================
    # STEP 5: Advance time
    # =========================================================================
step5_advance_tick:
    incl    %r14d                       # cur_tick++
    jmp     sim_tick_loop

sim_done:
    movl    %r14d, cur_tick(%rip)

    addq    $16, %rsp
    popq    %r15
    popq    %r14
    popq    %r13
    popq    %r12
    popq    %rbx
    ret