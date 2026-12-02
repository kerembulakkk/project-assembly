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

.equ ORDER_SIZE,    32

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
    call    write_output

    movq    $SYS_EXIT, %rax
    xorq    %rdi, %rdi
    syscall

read_all_input:
    pushq   %rbx
    pushq   %r12

    leaq    in_buf(%rip), %rbx
    xorq    %r12, %r12                  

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
    movb    $0, (%rbx, %r12)            
    popq    %r12
    popq    %rbx
    ret

skip_spaces:
1:
    cmpb    $' ', (%rsi)
    jne     2f
    incq    %rsi
    jmp     1b
2:
    ret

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

parse_input:
    pushq   %rbx
    pushq   %r12

    leaq    in_buf(%rip), %rsi
    leaq    stations(%rip), %rbx
    xorl    %r12d, %r12d               

parse_rules_loop:
    cmpl    $3, %r12d
    jge     parse_orders_init

    call    skip_spaces
    movzbl  (%rsi), %eax

    cmpl    $'F', %eax
    je      rule_is_first
    cmpl    $'Q', %eax
    je      rule_is_quick

    movl    $RULE_TURNS, 0(%rbx)
    addq    $6, %rsi                    
    movzbl  (%rsi), %ecx
    subl    $'0', %ecx
    movl    %ecx, 4(%rbx)               
    jmp     advance_past_rule

rule_is_first:
    movl    $RULE_FIRST, 0(%rbx)
    movl    $0, 4(%rbx)
    jmp     advance_past_rule

rule_is_quick:
    movl    $RULE_QUICK, 0(%rbx)
    movl    $0, 4(%rbx)

advance_past_rule:
    movl    $-1, 8(%rbx)                
    movl    $0, 12(%rbx)                
    movl    $-1, 16(%rbx)               
    movl    $0, 20(%rbx)                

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
    xorl    %r12d, %r12d                

parse_orders_loop:
    call    skip_spaces
    movzbl  (%rsi), %eax
    cmpl    $'\n', %eax
    je      parse_done
    cmpl    $'\r', %eax
    je      parse_done
    testl   %eax, %eax
    jz      parse_done

    movb    %al, 0(%rbx)                
    movb    $0, 1(%rbx)                 
    movb    $0, 2(%rbx)                 
    addq    $2, %rsi                    

    # arrival
    call    parse_uint
    movl    %eax, 4(%rbx)
    incq    %rsi                        

    # prep
    call    parse_uint
    movl    %eax, 8(%rbx)
    incq    %rsi                        

    # cook
    call    parse_uint
    movl    %eax, 12(%rbx)
    incq    %rsi                       

    # plate
    call    parse_uint
    movl    %eax, 16(%rbx)

    movl    $-1, 20(%rbx)               
    movl    $0, 24(%rbx)                
    movl    $0, 28(%rbx)                

    addq    $ORDER_SIZE, %rbx
    incl    %r12d
    jmp     parse_orders_loop

parse_done:
    movl    %r12d, num_orders(%rip)
    popq    %r12
    popq    %rbx
    ret

queue_push:
    leaq    stations(%rip), %rax
    movslq  %edi, %rcx
    shlq    $5, %rcx                   
    addq    %rcx, %rax                 

    movl    20(%rax), %edx             
    leaq    station_queues(%rip), %rcx
    movslq  %edi, %r8
    shlq    $4, %r8                     
    addq    %r8, %rcx
    movslq  %edx, %r8
    movb    %sil, (%rcx, %r8)           

    incl    %edx
    movl    %edx, 20(%rax)              
    ret

queue_pop_front:
    leaq    stations(%rip), %rcx
    movslq  %edi, %rdx
    shlq    $5, %rdx                    
    addq    %rdx, %rcx                  

    leaq    station_queues(%rip), %rdx
    movslq  %edi, %r8
    shlq    $4, %r8                     
    addq    %r8, %rdx                   

    movzbl  0(%rdx), %eax               
    movl    20(%rcx), %r8d              
    decl    %r8d
    movl    %r8d, 20(%rcx)              

    xorl    %r9d, %r9d
1:
    cmpl    %r8d, %r9d
    jge     2f
    movslq  %r9d, %rcx
    movzbl  1(%rdx, %rcx), %edi
    movb    %dil, (%rdx, %rcx)
    incl    %r9d
    jmp     1b
2:
    ret

run_simulation:
    pushq   %rbx
    pushq   %r12
    pushq   %r13
    pushq   %r14
    pushq   %r15
    subq    $16, %rsp                   

    leaq    orders(%rip), %rbx          
    leaq    stations(%rip), %r12        
    movl    num_orders(%rip), %r13d     
    xorl    %r14d, %r14d                
    xorl    %r15d, %r15d                

sim_tick_loop:
    cmpl    %r13d, %r15d
    jge     sim_done

    xorl    %ecx, %ecx                  
step1_order_loop:
    cmpl    %r13d, %ecx
    jge     step1_requeue

    movslq  %ecx, %rax
    shlq    $5, %rax
    leaq    (%rbx, %rax), %rdx          

    cmpl    $-1, 20(%rdx)               
    jne     step1_check_pending

    cmpl    %r14d, 4(%rdx)              
    jne     step1_next_order

    xorl    %r8d, %r8d
find_first_station:
    cmpl    $3, %r8d
    jge     step1_next_order
    movslq  %r8d, %r9
    movl    8(%rdx, %r9, 4), %r10d      
    testl   %r10d, %r10d
    jnz     found_first_station
    incl    %r8d
    jmp     find_first_station

found_first_station:
    movl    %r8d, 20(%rdx)
    movl    %r14d, 24(%rdx)             
    movb    $1, 2(%rdx)                 

step1_check_pending:
    cmpb    $0, 2(%rdx)                 
    je      step1_next_order

    movb    $0, 2(%rdx)
    movb    $1, 1(%rdx)                 
    pushq   %rcx
    movl    20(%rdx), %edi              
    movl    %ecx, %esi                  
    call    queue_push
    popq    %rcx

step1_next_order:
    incl    %ecx
    jmp     step1_order_loop

step1_requeue:
    xorl    %ecx, %ecx                  
step1_requeue_loop:
    cmpl    $3, %ecx
    jge     step2_select_and_process

    movslq  %ecx, %rax
    shlq    $5, %rax
    leaq    (%r12, %rax), %rdx         
    movl    16(%rdx), %esi             
    cmpl    $-1, %esi
    je      step1_requeue_next

    movl    $-1, 16(%rdx)               
    pushq   %rcx
    movl    %ecx, %edi                 
    call    queue_push
    popq    %rcx

step1_requeue_next:
    incl    %ecx
    jmp     step1_requeue_loop

step2_select_and_process:
    xorl    %ecx, %ecx                  

step2_station_loop:
    cmpl    $3, %ecx
    jge     step4_completions

    movslq  %ecx, %rax
    shlq    $5, %rax
    leaq    (%r12, %rax), %rdx
    movl    0(%rdx), %eax               

    cmpl    $RULE_FIRST, %eax
    je      select_first
    cmpl    $RULE_QUICK, %eax
    je      select_quick
    jmp     select_turns

select_first:
    movl    8(%rdx), %edi               
    cmpl    $-1, %edi
    jne     station_chosen

    movl    $-1, %edi                   
    movl    $0x7fffffff, %r8d           
    xorl    %r9d, %r9d                  
1:
    cmpl    %r13d, %r9d
    jge     2f
    movslq  %r9d, %rax
    shlq    $5, %rax
    leaq    (%rbx, %rax), %r10         
    cmpb    $0, 1(%r10)                
    je      3f
    cmpl    %ecx, 20(%r10)              
    jne     3f
    movl    24(%r10), %r11d             
    cmpl    %r8d, %r11d
    jge     3f         
    movl    %r11d, %r8d
    movl    %r9d, %edi
3:
    incl    %r9d
    jmp     1b
2:
    movl    %edi, 8(%rdx)               
    jmp     station_chosen

select_quick:
    movl    $-1, %edi                   
    movl    $0x7fffffff, %r8d           
    movl    $0x7fffffff, %r9d           
    xorl    %r10d, %r10d                
1:
    cmpl    %r13d, %r10d
    jge     station_chosen
    movslq  %r10d, %rax
    shlq    $5, %rax
    leaq    (%rbx, %rax), %r11          
    cmpb    $0, 1(%r11)                 
    je      3f
    cmpl    %ecx, 20(%r11)              
    jne     3f

    movslq  %ecx, %rax
    movl    8(%r11, %rax, 4), %esi      
    movl    24(%r11), %eax              

    cmpl    %r8d, %esi
    jl      2f
    jg      3f
    cmpl    %r9d, %eax
    jge     3f                          
2:
    movl    %esi, %r8d
    movl    %eax, %r9d
    movl    %r10d, %edi
3:
    incl    %r10d
    jmp     1b


select_turns:
    cmpl    $0, 20(%rdx)                
    je      1f
    leaq    station_queues(%rip), %rax
    movslq  %ecx, %r8
    shlq    $4, %r8                     
    addq    %r8, %rax
    movzbl  0(%rax), %edi               
    jmp     station_chosen
1:
    movl    $-1, %edi


station_chosen:
    movslq  %ecx, %rax
    movl    %edi, (%rsp, %rax, 4)       

    leaq    timelines(%rip), %r8
    movslq  %ecx, %rax
    shlq    $10, %rax
    addq    %rax, %r8
    movslq  %r14d, %r9                  

    cmpl    $-1, %edi
    jne     record_active_dish

    movb    $'.', (%r8, %r9)            
    jmp     step2_next_station

record_active_dish:
    movslq  %edi, %rax
    shlq    $5, %rax
    leaq    (%rbx, %rax), %r10         
    movb    0(%r10), %al               
    movb    %al, (%r8, %r9)            

    movslq  %ecx, %rax
    decl    8(%r10, %rax, 4)           

step2_next_station:
    incl    %ecx
    jmp     step2_station_loop

step4_completions:
    xorl    %ecx, %ecx                  

step4_station_loop:
    cmpl    $3, %ecx
    jge     step5_advance_tick

    movslq  %ecx, %rax
    movl    (%rsp, %rax, 4), %edi       
    cmpl    $-1, %edi
    je      step4_next_station

    movslq  %edi, %rax
    shlq    $5, %rax
    leaq    (%rbx, %rax), %rdx          
    movslq  %ecx, %rax
    shlq    $5, %rax
    leaq    (%r12, %rax), %r8           

    movslq  %ecx, %rax
    movl    8(%rdx, %rax, 4), %r9d      
    movl    0(%r8), %r10d               

    testl   %r9d, %r9d
    jnz     step4_not_finished

    movb    $0, 1(%rdx)                 

    cmpl    $RULE_FIRST, %r10d
    jne     1f
    movl    $-1, 8(%r8)                 
    jmp     2f
1:
    cmpl    $RULE_TURNS, %r10d
    jne     2f
    movl    $0, 12(%r8)                 
    pushq   %rcx
    pushq   %rdx
    movl    %ecx, %edi
    call    queue_pop_front
    popq    %rdx
    popq    %rcx

2:
    movl    %ecx, %r9d
    incl    %r9d
find_next_station:
    cmpl    $3, %r9d
    jge     order_completely_served
    movslq  %r9d, %rax
    movl    8(%rdx, %rax, 4), %r11d     
    testl   %r11d, %r11d
    jnz     schedule_next_station
    incl    %r9d
    jmp     find_next_station

schedule_next_station:
    movl    %r9d, 20(%rdx)              
    movl    %r14d, %eax
    incl    %eax
    movl    %eax, 24(%rdx)              
    movb    $1, 2(%rdx)                 
    jmp     step4_next_station

order_completely_served:
    movl    $3, 20(%rdx)                
    movl    %r14d, %eax
    incl    %eax
    movl    %eax, 28(%rdx)              
    incl    %r15d                       
    jmp     step4_next_station

step4_not_finished:
    cmpl    $RULE_TURNS, %r10d
    jne     step4_next_station

    movl    12(%r8), %r9d               
    incl    %r9d
    cmpl    4(%r8), %r9d
    jl      save_turn_used

    movl    $0, 12(%r8)                
    pushq   %rcx
    pushq   %r8
    movl    %ecx, %edi
    call    queue_pop_front             
    popq    %r8
    popq    %rcx
    movl    %eax, 16(%r8)               
    jmp     step4_next_station

save_turn_used:
    movl    %r9d, 12(%r8)

step4_next_station:
    incl    %ecx
    jmp     step4_station_loop

step5_advance_tick:
    incl    %r14d                       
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

append_uint:
    subq    $32, %rsp
    xorl    %ecx, %ecx                 
    movl    $10, %r8d

1:
    xorl    %edx, %edx
    divl    %r8d                        
    addl    $'0', %edx
    movslq  %ecx, %r9
    movb    %dl, (%rsp, %r9)
    incl    %ecx
    testl   %eax, %eax
    jnz     1b

2:
    decl    %ecx
    movslq  %ecx, %r9
    movb    (%rsp, %r9), %dl
    movb    %dl, (%rdi)
    incq    %rdi
    testl   %ecx, %ecx
    jnz     2b

    addq    $32, %rsp
    ret

write_output:
    pushq   %rbx
    pushq   %r12
    pushq   %r13

    leaq    out_buf(%rip), %rdi
    movq    %rdi, %rbx                  
    movl    cur_tick(%rip), %r12d       

    xorl    %r13d, %r13d               
write_timelines_loop:
    cmpl    $3, %r13d
    jge     write_serve_times

    leaq    timelines(%rip), %rsi
    movslq  %r13d, %rax
    shlq    $10, %rax
    addq    %rax, %rsi

    xorl    %ecx, %ecx                  
1:
    cmpl    %r12d, %ecx
    jge     2f
    movslq  %ecx, %rax
    movb    (%rsi, %rax), %dl
    movb    %dl, (%rdi)
    incq    %rdi
    incl    %ecx
    jmp     1b
2:
    movb    $'\n', (%rdi)
    incq    %rdi
    incl    %r13d
    jmp     write_timelines_loop

write_serve_times:
    movl    num_orders(%rip), %r12d
    xorl    %r13d, %r13d                

serve_loop:
    cmpl    %r12d, %r13d
    jge     finish_output

    testl   %r13d, %r13d
    jz      1f
    movb    $' ', (%rdi)
    incq    %rdi
1:
    leaq    orders(%rip), %rsi
    movslq  %r13d, %rax
    shlq    $5, %rax
    addq    %rax, %rsi                  

    movb    0(%rsi), %dl               
    movb    %dl, (%rdi)
    incq    %rdi

    movb    $'=', (%rdi)
    incq    %rdi

    movl    28(%rsi), %eax             
    call    append_uint

    incl    %r13d
    jmp     serve_loop

finish_output:
    movb    $'\n', (%rdi)
    incq    %rdi

    movq    %rdi, %rdx
    subq    %rbx, %rdx                  
    movq    $SYS_WRITE, %rax
    movq    $STDOUT, %rdi
    movq    %rbx, %rsi
    syscall

    popq    %r13
    popq    %r12
    popq    %rbx
    ret
