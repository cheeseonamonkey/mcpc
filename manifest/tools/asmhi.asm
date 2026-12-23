; entry at byte 0; stdin = args JSON, stdout = result, eax = exit status
  mov eax, 1
  mov edi, 1
  lea rsi, [msg]
  mov edx, len
  syscall
  xor eax, eax
  ret
msg: db "hi from assembly"
len equ $-msg
