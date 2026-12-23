; core.asm - whole MCP runtime. x86-64 Linux, no libc.
; data.inc (made by mcpc) holds: statics, t_tools, t_res, t_prompts, t_skills
; entry = key, keylen, type, a, alen, b, blen   (key 0 ends a table)
default abs
global _start
MAX     equ 65536
RESMAX  equ 1<<20
TIMEOUT equ 30
NENV    equ 1024
ESZ     equ 56
K_STATIC equ 0
SHTOOL  equ 1
CODE    equ 2
SHRES   equ 3
TEMPLATE equ 4
SHPROMPT equ 5

%macro sz 2                     ; label, text -> label / label_n
  %1: db %2, 0
  %1_n equ $-%1-1
%endmacro
%macro lit 3                    ; ptr, len, 'text'
  [section .rodata]
  %%s: db %3
  %%n equ $-%%s
  __?SECT?__
  mov %1, %%s
  mov %2, %%n
%endmacro
%macro say 1+                   ; write text
  lit esi, ecx, {%1}
  call put
%endmacro
%macro mem 1                    ; write [%1], [%1_l]
  mov rsi, [%1]
  mov rcx, [%1_l]
  call put
%endmacro
%macro get 2                    ; rsi = value of key in object rsi, else jump
  lit ebx, ecx, %1
  call find
  jc %2
%endmacro
%macro is 2                     ; jump if value (rsi,rdx) == text
  lit edi, ecx, %1
  call eq
  je %2
%endmacro
%macro sys 1
  mov eax, %1
  syscall
%endmacro

%include "data.inc"

section .rodata
sz m_tl, '"tools/call"'
sz m_rr, '"resources/read"'
sz m_pg, '"prompts/get"'
sz m_sg, '"skills/get"'
sz p_name, '"name"'
sz p_uri, '"uri"'
; method, len, table, param key, len
calls:
  dq m_tl, m_tl_n, t_tools,   p_name, p_name_n
  dq m_rr, m_rr_n, t_res,     p_uri,  p_uri_n
  dq m_pg, m_pg_n, t_prompts, p_name, p_name_n
  dq m_sg, m_sg_n, t_skills,  p_uri,  p_uri_n
  dq 0
sz key0, '"toolsListChanged"'
sz key1, '"promptsListChanged"'
sz key2, '"resourcesListChanged"'
keys: dq key0, key0_n, key1, key1_n, key2, key2_n
sz n0, 'tools'
sz n1, 'prompts'
sz n2, 'resources'
names: dq n0, n0_n, n1, n1_n, n2, n2_n
selflink: db "/proc/self/exe",0
sh:     db "/bin/sh",0
dashc:  db "-c",0
memname: db "args",0

section .bss
in:     resb MAX+1
res:    resb RESMAX
ebuf:   resb 4096
envbuf: resb MAX*3
events: resb 4096
self:   resb 4096
envv:   resq NENV+80
argv:   resq 4
envp:   resq 1
base:   resq 1                  ; basename of self
mp:     resq 1                  ; method
ml:     resq 1
idp:    resq 1                  ; id (0 = notification)
idp_l:  resq 1
pp:     resq 1                  ; params (0 = none)
ap:     resq 1                  ; params.arguments (0 = none)
ap_l:   resq 1
ent:    resq 1                  ; current table entry
rlen:   resq 1                  ; captured bytes
ok:     resb 1
legacy: resb 1
reload: resb 1
drop:   resb 1
subs:   resd 1
subid:  resb 128
subid_l: resq 1
pfd:    resq 2
pipefd: resd 2
status: resd 1
keybuf: resb 80

section .text
_start:
  cld
  mov rax, [rsp]
  lea rbx, [rsp+rax*8+16]
  mov [envp], rbx
  mov edi, selflink
  mov esi, self
  mov edx, 4095
  sys 89                        ; readlink
  test rax, rax
  jle .nowatch
  lea rdi, [self+rax-1]
.slash:
  cmp byte [rdi], '/'
  je .found
  dec rdi
  jmp .slash
.found:
  lea rax, [rdi+1]
  mov [base], rax
  push rdi
  mov edi, 0x80000
  sys 294                       ; inotify_init1
  mov [pfd+8], eax
  pop rbx
  mov byte [rbx], 0
  mov edi, eax
  mov esi, self
  mov edx, 0x80                 ; moved_to (mcpc renames into place)
  sys 254
  mov byte [rbx], '/'
  jmp .poll
.nowatch:
  mov dword [pfd+8], -1
.poll:
  mov word [pfd+4], 1
  mov word [pfd+12], 1
  call restore
  xor ebp, ebp                  ; bytes buffered

wait_:
  cmp byte [reload], 0
  je .go
  test ebp, ebp
  jz restart
.go:
  mov edi, pfd
  mov esi, 2
  mov edx, -1
  sys 7                         ; poll
  test word [pfd+14], 1
  jz .stdin
  call watch
.stdin:
  test word [pfd+6], 0x19
  jz wait_
  xor edi, edi
  lea rsi, [in+rbp]
  mov edx, MAX
  sub edx, ebp
  sys 0
  test rax, rax
  jle exit
  add ebp, eax
line:
  test ebp, ebp
  jz wait_
  mov edi, in
  mov ecx, ebp
  mov al, 10
  repne scasb
  jne partial
  mov byte [rdi-1], 0
  push rdi
  push rbp
  cmp byte [drop], 0
  jne .skip
  call handle
.skip:
  mov byte [drop], 0
  pop rbp
  pop rsi
  lea ecx, [in+rbp]
  sub ecx, esi
  mov ebp, ecx
  mov edi, in
  rep movsb
  jmp line
partial:
  cmp ebp, MAX
  jb wait_
  xor ebp, ebp
  mov byte [drop], 1
  jmp wait_
exit:
  xor edi, edi
  sys 60

; ---------- dispatch ----------
handle:
  mov qword [idp], 0
  mov qword [pp], 0
  mov qword [ap], 0
  mov esi, in
  get '"method"', .ret
  mov [mp], rsi
  mov [ml], rdx
  mov esi, in
  get '"id"', .noid
  mov [idp], rsi
  mov [idp_l], rdx
.noid:
  mov esi, in
  get '"params"', .noparams
  mov [pp], rsi
  get '"arguments"', .noparams
  mov [ap], rsi
  mov [ap_l], rdx
.noparams:
  mov rsi, [mp]
  mov rdx, [ml]
  is '"notifications/cancelled"', cancel
  cmp qword [idp], 0
  je .ret
  is '"subscriptions/listen"', listen
  is '"initialize"', .init
  jmp .find
.init:
  mov byte [legacy], 1
.find:
  mov ebx, statics
  call lookup
  jnc dispatch
  mov ebx, calls
.call:
  cmp qword [rbx], 0
  je nomethod
  mov rsi, [mp]
  mov rdx, [ml]
  mov rdi, [rbx]
  mov rcx, [rbx+8]
  call eq
  je .hit
  add ebx, 40
  jmp .call
.hit:
  mov r15, rbx
  mov rsi, [pp]
  test rsi, rsi
  jz badparams
  mov rbx, [r15+24]
  mov rcx, [r15+32]
  call find
  jc badparams
  mov rbx, [r15+16]
  call lookup
  jc badparams
  jmp dispatch
.ret:
  ret

; rbx=table, (rsi,rdx)=key -> rbx=entry, CF=1 if none
lookup:
  cmp qword [rbx], 0
  je .none
  mov rdi, [rbx]
  mov rcx, [rbx+8]
  call eq
  je .hit
  add rbx, ESZ
  jmp lookup
.hit:
  clc
  ret
.none:
  stc
  ret

dispatch:                       ; rbx = entry
  mov [ent], rbx
  mov rax, [rbx+16]
  cmp eax, K_STATIC
  je .static
  cmp eax, TEMPLATE
  je .template
  call run
  mov rbx, [ent]
  cmp qword [rbx+16], CODE
  jbe .tool
  cmp byte [ok], 0
  je internal
  call result
  call prefix
  call output
  mov rbx, [ent]
  cmp qword [rbx+16], SHRES
  jne .endprompt
  say '"}]}}', 10
  ret
.tool:
  call result
  say '{"resultType":"complete","content":[{"type":"text","text":"'
  call output
  cmp byte [ok], 0
  je .failed
  say '"}],"isError":false}}', 10
  ret
.failed:
  say '"}],"isError":true}}', 10
  ret
.static:
  call result
  mov rbx, [ent]
  mov rsi, [rbx+24]
  mov rcx, [rbx+32]
  call put
  say '}', 10
  ret
.template:
  call result
  call prefix
  call fill
.endprompt:
  say '"}}]}}', 10
  ret

head:
  say '{"jsonrpc":"2.0","id":'
  mem idp
  ret
result:
  call head
  say ',"result":'
  ret
prefix:
  mov rbx, [ent]
  mov rsi, [rbx+40]
  mov rcx, [rbx+48]
  jmp put
output:
  mov esi, res
  mov rcx, [rlen]
  jmp escape
nomethod:
  call head
  say ',"error":{"code":-32601,"message":"Method not found"}}', 10
  ret
badparams:
  call head
  say ',"error":{"code":-32602,"message":"Invalid params"}}', 10
  ret
internal:
  call head
  say ',"error":{"code":-32603,"message":"Internal error"}}', 10
  ret

; ---------- prompt template: {{name}} -> arguments.name (stays JSON-escaped) ----------
fill:
  mov rbx, [ent]
  mov r12, [rbx+24]             ; cursor
  mov r13, [rbx+32]
  add r13, r12                  ; end
  mov r14, r12                  ; start of pending literal
.scan:
  lea rax, [r12+4]
  cmp rax, r13
  ja .tail
  cmp word [r12], '{{'
  jne .step
  lea rsi, [r12+2]
  mov edi, keybuf
  mov al, '"'
  stosb
  mov ecx, 64
.name:
  cmp rsi, r13
  jae .step
  lodsb
  cmp al, '}'
  je .close
  stosb
  loop .name
  jmp .step
.close:
  cmp rsi, r13
  jae .step
  cmp byte [rsi], '}'
  jne .step
  inc rsi
  push rsi                      ; after }}
  mov al, '"'
  stosb
  mov ecx, edi
  sub ecx, keybuf
  mov rsi, [ap]
  test rsi, rsi
  jz .keep
  mov ebx, keybuf
  call find
  jc .keep
  cmp byte [rsi], '"'
  jne .raw
  inc rsi
  sub rdx, 2
.raw:
  push rsi
  push rdx
  mov rsi, r14
  mov rcx, r12
  sub rcx, r14
  call put
  pop rcx
  pop rsi
  call put
  pop r12
  mov r14, r12
  jmp .scan
.keep:
  pop rsi
.step:
  inc r12
  jmp .scan
.tail:
  mov rsi, r14
  mov rcx, r13
  sub rcx, r14
  jmp put

; ---------- child processes ----------
; arguments JSON on stdin, $ARG_name in env, stdout captured
run:
  call mkenv
  mov edi, memname
  mov esi, 1
  sys 319                       ; memfd_create
  mov r12d, eax
  mov edi, eax
  mov rsi, [ap]
  mov rdx, [ap_l]
  test rsi, rsi
  jnz .write
  lit esi, edx, '{}'
.write:
  sys 1
  mov edi, r12d
  xor esi, esi
  xor edx, edx
  sys 8
  mov edi, pipefd
  mov esi, 0x80000
  sys 293
  sys 57                        ; fork
  test eax, eax
  jnz .parent
  mov edi, r12d
  xor esi, esi
  sys 33
  mov edi, [pipefd+4]
  mov esi, 1
  sys 33
  mov edi, TIMEOUT
  sys 37                        ; alarm survives execve
  mov rbx, [ent]
  cmp qword [rbx+16], CODE
  jne .shell
  call [rbx+24]
  mov edi, eax
  sys 60
.shell:
  mov qword [argv], sh
  mov qword [argv+8], dashc
  mov rax, [rbx+24]
  mov [argv+16], rax
  mov edi, sh
  mov esi, argv
  mov edx, envv
  sys 59
  mov edi, 127
  sys 60
.parent:
  mov r13d, eax
  mov edi, [pipefd+4]
  sys 3
  xor ebx, ebx
.read:
  mov edi, [pipefd]
  lea rsi, [res+rbx]
  mov edx, RESMAX
  sub edx, ebx
  jz .done
  sys 0
  test rax, rax
  jle .done
  add rbx, rax
  jmp .read
.done:
  mov [rlen], rbx
  mov edi, [pipefd]
  sys 3
  mov edi, r12d
  sys 3
  mov edi, r13d
  mov esi, status
  xor edx, edx
  xor r10d, r10d
  sys 61                        ; wait4
  cmp dword [status], 0
  sete al
  cmp rbx, RESMAX
  setb ah
  and al, ah
  mov [ok], al
  ret

; envv = ARG_* from arguments + inherited (minus ARG_ / MCP_STATE)
mkenv:
  xor r12d, r12d                ; count
  mov edi, envbuf
  mov rsi, [ap]
  test rsi, rsi
  jz .inherit
  cmp byte [rsi], '{'
  jne .inherit
  inc rsi
.arg:
  call ws
  cmp byte [rsi], '"'
  jne .inherit
  lea r13, [rsi+1]              ; key
  call str_
  lea r14, [rsi-1]              ; key end
  call ws
  cmp byte [rsi], ':'
  jne .inherit
  inc rsi
  call ws
  mov r15, rsi                  ; value
  call value
  push rsi
  mov rcx, r14
  sub rcx, r13
  jbe .next
  mov rbx, r13
.check:
  mov al, [rbx]
  cmp al, '_'
  je .fine
  cmp al, '0'
  jb .next
  cmp al, '9'
  jbe .fine
  or al, 0x20
  cmp al, 'a'
  jb .next
  cmp al, 'z'
  ja .next
.fine:
  inc rbx
  cmp rbx, r14
  jb .check
  cmp r12d, 64
  jae .next
  mov [envv+r12*8], rdi
  inc r12d
  mov eax, 'ARG_'
  stosd
  mov rsi, r13
  rep movsb
  mov al, '='
  stosb
  mov rsi, r15
  cmp byte [rsi], '"'
  jne .rawval
  call unescape
  jmp .nul
.rawval:
  mov rcx, [rsp]
  sub rcx, r15
  rep movsb
.nul:
  xor eax, eax
  stosb
.next:
  pop rsi
  call ws
  cmp byte [rsi], ','
  jne .inherit
  inc rsi
  jmp .arg
.inherit:
  mov rbx, [envp]
.env:
  mov rsi, [rbx]
  add rbx, 8
  test rsi, rsi
  jz .end
  cmp dword [rsi], 'ARG_'
  je .env
  mov rax, "MCP_STAT"
  cmp [rsi], rax
  je .env
  cmp r12d, NENV
  jae .end
  mov [envv+r12*8], rsi
  inc r12d
  jmp .env
.end:
  mov qword [envv+r12*8], 0
  ret

; ---------- hot reload: state travels in $MCP_STATE ----------
restart:
  mov qword [ap], 0
  call mkenv
  mov edi, envbuf               ; safe: no ARG_ entries in use
  mov [envv+r12*8], rdi
  mov qword [envv+r12*8+8], 0
  mov rax, "MCP_STAT"
  stosq
  mov ax, "E="
  stosw
  mov al, [legacy]
  add al, '0'
  stosb
  mov al, [subs]
  add al, '0'
  stosb
  mov esi, subid
  mov rcx, [subid_l]
  rep movsb
  mov byte [rdi], 0
  mov qword [argv], self
  mov qword [argv+8], 0
  mov edi, self
  mov esi, argv
  mov edx, envv
  sys 59
  mov byte [reload], 0          ; exec failed: keep serving
  jmp wait_

restore:
  mov rbx, [envp]
.env:
  mov rsi, [rbx]
  add rbx, 8
  test rsi, rsi
  jz .ret
  mov rax, "MCP_STAT"
  cmp [rsi], rax
  jne .env
  cmp word [rsi+8], "E="
  jne .env
  mov al, [rsi+10]
  sub al, '0'
  mov [legacy], al
  movzx eax, byte [rsi+11]
  sub eax, '0'
  mov [subs], eax
  add rsi, 12
  mov edi, subid
  xor ecx, ecx
.id:
  lodsb
  test al, al
  jz .done
  stosb
  inc ecx
  cmp ecx, 128
  jb .id
.done:
  mov [subid_l], rcx
  call changed
.ret:
  ret

watch:
  mov edi, [pfd+8]
  mov esi, events
  mov edx, 4096
  sys 0
  test rax, rax
  jle .ret
  lea r8, [events+rax]
  mov ebx, events
.event:
  lea rsi, [rbx+16]
  mov rdi, [base]
.cmp:
  mov al, [rdi]
  cmp al, [rsi]
  jne .next
  inc rdi
  inc rsi
  test al, al
  jnz .cmp
  mov byte [reload], 1
.next:
  mov eax, [rbx+12]
  lea rbx, [rbx+rax+16]
  cmp rbx, r8
  jb .event
.ret:
  ret

; ---------- notifications ----------
changed:
  xor r12d, r12d
.emit:
  bt dword [subs], r12d
  jc .go
  cmp byte [legacy], 0
  je .next
.go:
  say '{"jsonrpc":"2.0","method":"notifications/'
  mov eax, r12d
  shl eax, 4
  mov rsi, [names+rax]
  mov rcx, [names+rax+8]
  call put
  say '/list_changed"'
  bt dword [subs], r12d
  jnc .close
  say ',"params":{'
  call meta
  say '}'
.close:
  say '}', 10
.next:
  inc r12d
  cmp r12d, 3
  jb .emit
  ret

meta:
  say '"_meta":{"io.modelcontextprotocol/subscriptionId":'
  mov esi, subid
  mov rcx, [subid_l]
  call put
  say '}'
  ret

listen:
  mov rcx, [idp_l]
  cmp rcx, 128
  ja badparams
  mov rsi, [pp]
  test rsi, rsi
  jz badparams
  get '"notifications"', badparams
  mov r15, rsi
  mov rcx, [idp_l]
  mov [subid_l], rcx
  mov rsi, [idp]
  mov edi, subid
  rep movsb
  mov dword [subs], 0
  say '{"jsonrpc":"2.0","method":"notifications/subscriptions/acknowledged","params":{"notifications":{'
  xor r14d, r14d
  xor r13d, r13d                ; comma needed
.kind:
  mov eax, r14d
  shl eax, 4
  mov rbx, [keys+rax]
  mov rcx, [keys+rax+8]
  mov rsi, r15
  call find
  jc .next
  is 'true', .yes
  jmp .next
.yes:
  bts dword [subs], r14d
  test r13d, r13d
  jz .first
  say ','
.first:
  mov r13d, 1
  mov eax, r14d
  shl eax, 4
  mov rsi, [keys+rax]
  mov rcx, [keys+rax+8]
  call put
  say ':true'
.next:
  inc r14d
  cmp r14d, 3
  jb .kind
  say '},'
  call meta
  say '}}', 10
  ret

cancel:
  mov rsi, [pp]
  test rsi, rsi
  jz .ret
  get '"requestId"', .ret
  mov edi, subid
  mov rcx, [subid_l]
  call eq
  jne .ret
  mov dword [subs], 0
.ret:
  ret

; ---------- strings ----------
put:                            ; write all of (rsi,rcx)
  mov rdx, rcx
.more:
  test rdx, rdx
  jz .ret
  mov edi, 1
  sys 1
  test rax, rax
  jle exit
  add rsi, rax
  sub rdx, rax
  jmp .more
.ret:
  ret

escape:                         ; write (rsi,rcx) as JSON string body; bad UTF-8 -> U+FFFD
  lea r8, [rsi+rcx]
  mov edi, ebuf
.loop:
  cmp edi, ebuf+4000
  jb .room
  call .flush
.room:
  cmp rsi, r8
  jae .flush
  movzx eax, byte [rsi]
  cmp al, 0x80
  jae .multi
  inc rsi
  cmp al, 0x20
  jb .ctl
  cmp al, '"'
  je .bs
  cmp al, '\'
  jne .one
.bs:
  mov byte [rdi], '\'
  inc rdi
.one:
  stosb
  jmp .loop
.ctl:
  mov dword [rdi], '\u00'
  add rdi, 4
  mov ah, al
  shr al, 4
  add al, '0'
  stosb
  mov al, ah
  and al, 15
  cmp al, 10
  jb .digit
  add al, 'a'-'0'-10
.digit:
  add al, '0'
  stosb
  jmp .loop
.multi:
  mov ecx, 2
  cmp al, 0xc2
  jb .bad
  cmp al, 0xe0
  jb .len
  inc ecx
  cmp al, 0xf0
  jb .len
  inc ecx
  cmp al, 0xf4
  ja .bad
.len:
  lea r9, [rsi+rcx]
  cmp r9, r8
  ja .bad
  mov edx, 1
.cont:
  mov bl, [rsi+rdx]
  and bl, 0xc0
  cmp bl, 0x80
  jne .bad
  inc edx
  cmp edx, ecx
  jb .cont
  mov ah, [rsi+1]               ; overlongs, surrogates, > U+10FFFF
  cmp al, 0xe0
  jne .n1
  cmp ah, 0xa0
  jb .bad
.n1:
  cmp al, 0xed
  jne .n2
  cmp ah, 0xa0
  jae .bad
.n2:
  cmp al, 0xf0
  jne .n3
  cmp ah, 0x90
  jb .bad
.n3:
  cmp al, 0xf4
  jne .copy
  cmp ah, 0x90
  jae .bad
.copy:
  rep movsb
  jmp .loop
.bad:
  inc rsi
  mov word [rdi], 0xbfef
  mov byte [rdi+2], 0xbd
  add rdi, 3
  jmp .loop
.flush:
  push rsi
  mov esi, ebuf
  mov ecx, edi
  sub ecx, ebuf
  call put
  mov edi, ebuf
  pop rsi
  ret

unescape:                       ; rsi at quote, rdi dest
  inc rsi
.loop:
  lodsb
  cmp al, '"'
  je .ret
  test al, al
  jz .ret
  cmp al, '\'
  jne .put
  lodsb
  test al, al
  jz .ret
  cmp al, 'u'
  je .u
  mov ah, 10
  cmp al, 'n'
  je .ctl
  mov ah, 9
  cmp al, 't'
  je .ctl
  mov ah, 13
  cmp al, 'r'
  je .ctl
  mov ah, 8
  cmp al, 'b'
  je .ctl
  mov ah, 12
  cmp al, 'f'
  jne .put
.ctl:
  mov al, ah
.put:
  stosb
  jmp .loop
.u:
  call hex4
  jc .ret
  mov eax, edx
  mov ecx, eax
  and ecx, 0xf800
  cmp ecx, 0xd800
  jne .enc
  cmp eax, 0xdc00
  jae .lone
  cmp word [rsi], '\u'
  jne .lone
  push rsi
  push rax
  add rsi, 2
  call hex4
  pop rax
  jc .undo
  mov ecx, edx
  and ecx, 0xfc00
  cmp ecx, 0xdc00
  jne .undo
  add rsp, 8
  sub eax, 0xd800
  shl eax, 10
  lea eax, [rax+rdx+0x2400]     ; 0x10000 - 0xdc00
  jmp .enc
.undo:
  pop rsi
.lone:
  mov eax, 0xfffd
.enc:
  test eax, eax
  jz .loop                      ; no NULs in env
  cmp eax, 0x80
  jb .put
  cmp eax, 0x800
  jb .two
  cmp eax, 0x10000
  jb .three
  mov edx, eax
  shr eax, 18
  or al, 0xf0
  stosb
  mov eax, edx
  shr eax, 12
  and al, 0x3f
  or al, 0x80
  stosb
  jmp .last2
.three:
  mov edx, eax
  shr eax, 12
  or al, 0xe0
  stosb
.last2:
  mov eax, edx
  shr eax, 6
  and al, 0x3f
  or al, 0x80
  stosb
  jmp .last1
.two:
  mov edx, eax
  shr eax, 6
  or al, 0xc0
  stosb
.last1:
  mov eax, edx
  and al, 0x3f
  or al, 0x80
  stosb
  jmp .loop
.ret:
  ret

hex4:                           ; 4 hex digits at rsi -> edx, CF on junk
  xor edx, edx
  mov ecx, 4
.d:
  movzx eax, byte [rsi]
  sub al, '0'
  cmp al, 9
  jbe .ok
  add al, '0'
  or al, 0x20
  sub al, 'a'
  cmp al, 5
  ja .no
  add al, 10
.ok:
  shl edx, 4
  or edx, eax
  inc rsi
  loop .d
  clc
  ret
.no:
  stc
  ret

eq:                             ; (rsi,rdx) == (rdi,rcx) -> ZF
  cmp rdx, rcx
  jne .ret
  push rsi
  repe cmpsb
  pop rsi
.ret:
  ret

; ---------- JSON scanner ----------
; rsi=object, rbx=quoted key, rcx=len -> rsi=value, rdx=len; CF=1 if absent
find:
  call ws
  cmp byte [rsi], '{'
  jne .no
  inc rsi
.next:
  call ws
  cmp byte [rsi], '"'
  jne .no
  mov r8, rsi
  call str_
  mov r9, rsi
  sub r9, r8
  call ws
  cmp byte [rsi], ':'
  jne .no
  inc rsi
  call ws
  mov r10, rsi
  call value
  cmp r9, rcx
  jne .skip
  push rsi
  push rcx
  mov rsi, r8
  mov rdi, rbx
  repe cmpsb
  pop rcx
  pop rsi
  jne .skip
  mov rdx, rsi
  sub rdx, r10
  mov rsi, r10
  clc
  ret
.skip:
  call ws
  cmp byte [rsi], ','
  jne .no
  inc rsi
  jmp .next
.no:
  stc
  ret
ws:
  mov al, [rsi]
  cmp al, ' '
  je .y
  cmp al, 9
  je .y
  cmp al, 13
  jne .ret
.y:
  inc rsi
  jmp ws
.ret:
  ret
str_:                           ; opening quote -> past closing
  inc rsi
  mov al, [rsi]
  test al, al
  jz .ret
  cmp al, '\'
  jne .q
  cmp byte [rsi+1], 0
  je .q
  inc rsi
  jmp str_
.q:
  cmp al, '"'
  jne str_
  inc rsi
.ret:
  ret
value:                          ; skip any value
  xor edx, edx
.top:
  mov al, [rsi]
  test al, al
  jz .ret
  cmp al, '"'
  jne .nstr
  call str_
  jmp .after
.nstr:
  cmp al, '{'
  je .open
  cmp al, '['
  je .open
  cmp al, '}'
  je .close
  cmp al, ']'
  je .close
  test edx, edx
  jnz .step
  cmp al, ','
  je .ret
  cmp al, ' '
  je .ret
.step:
  inc rsi
  jmp .top
.open:
  inc edx
  jmp .step
.close:
  test edx, edx
  jz .ret
  dec edx
  inc rsi
.after:
  test edx, edx
  jnz .top
.ret:
  ret
