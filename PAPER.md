# Small Servers, Different Costs
*An initial size measurement of MCPC*

## Abstract

MCPC compiles an MCP manifest into a Linux AMD64 executable with an assembly runtime. On this build, the example server occupies 10,512 bytes. A one-tool build occupies 7,144 bytes. These are file sizes, not measurements of memory, startup time or interoperability.

## What is being measured

The compiler embeds static resources and executable tool definitions in a native server. Its runtime handles stdio messages and dispatch; shell-backed tools still require `/bin/sh`. The one-tool build contains a shell-backed greeting. The larger example contains three tools, four resources, two prompts and one skill. Both were built with NASM and GNU ld; the output is stripped and has no libc dependency.

| Artifact | Bytes | Scope |
|---|---:|---|
| MCPC, one-tool build | 7,144 | One shell-backed greeting; assembly runtime |
| MCPC, example build | 10,512 | Tools, resources, prompts and skill |
| C control, stripped dynamic executable | 14,488 | Ping-only demonstration, not a complete server |
| Node.js control source | 879 | Minimal initialization, ping and greeting |
| Node.js executable | 129,068,136 | Installed Node v24.24.0 runtime binary; may be shared |

The C and Node controls do not implement the same feature set as MCPC. The Node runtime figure is the executable alone, not a complete installation, and should not be charged to each server when already installed. The C executable depends on the system C library; shared-library bytes are excluded. These figures do not establish a language-level size ratio.

## Compatibility and architecture

An independent MCP Python client initialized the example, called its greeting tool, read a resource and rendered a prompt. That is an interoperability smoke test, not complete conformance. The runtime remains experimental, handles one call at a time and does not implement all protocol features.

AMD64 is implemented and measured. ARM64 and RISC-V are targets for future ports, not results in this experiment. LLVM is a toolchain, not an instruction set; C can be compiled with LLVM or another compiler. Whether a portable C implementation would retain the size advantage remains an open measurement.

The attempted Go control did not build: the available VPS returned a permission error opening `/dev/null`. No Go size is claimed. The small control sources are in `benchmark/`; comparison requires equal functionality, toolchain versions and runtime accounting before drawing a stronger conclusion.

## Remarks

A tiny executable is useful when distribution is the constraint. It does not make dependencies disappear: a shell-backed server still needs a shell, and protocol correctness has its own cost. The next meaningful comparison is a feature-matched implementation across AMD64, ARM64 and RISC-V, tested with the same client and manifest.
