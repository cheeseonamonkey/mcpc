# mcpc
Compile a `manifest/` folder into one self-contained MCP (stdio) server.
x86-64 Linux. Build needs python3, nasm, ld. Runtime: the binary, plus /bin/sh for `.sh` items.

    ./mcpc                 # manifest/ -> ./server
    ./test.py
    claude mcp add demo -- "$PWD/server"

| Path in `manifest/` | Becomes |
|---|---|
| `tools/NAME.sh` | shell tool |
| `tools/NAME.asm` | assembly tool (flat, position independent) |
| `tools/NAME.hex` / `.bin` | raw machine-code tool |
| `tools/NAME.json` | description, inputSchema |
| `resources/FILE` | static resource `res:///FILE` |
| `resources/FILE.sh` | dynamic resource `res:///FILE` |
| `prompts/NAME.md` | prompt with `{{arg}}` |
| `prompts/NAME.sh` | dynamic prompt (declare args in `NAME.json`) |
| `skills/NAME/SKILL.md` + files | skill |
| `server.json` | name, version |

Arguments reach tools as `$ARG_name` (shell) and as JSON on stdin (all).
Stdout is the result; nonzero exit marks a tool error. Code tools end with `ret`, status in eax.

Hot reload: rerun `./mcpc` while the server runs. It restarts itself in place and sends `list_changed`.

Limits: one call at a time, 30 s timeout, 1 MB output, one subscription,
flat skill frontmatter, shell scripts run in the client's working directory, no sandbox.

## Status and scope

This is an experimental Linux x86-64 prototype, not a complete or independently
certified MCP implementation. The standard stdio interface and the project's
experimental `server/discover`, `skills/*`, and `subscriptions/*` extensions
are distinct: support for those extensions is client-dependent. The runtime
currently advertises MCP `2025-11-25` on initialization; protocol-version
negotiation and independent client conformance remain to be verified.

The manifest is executable code: shell and machine-code tools run with the
server user's privileges. Only compile manifests you trust. Tool execution is
serial; cancellation, full JSON-RPC validation, cross-platform support, and
production-hardening require further work. Output and request limits apply.
The binary does not embed a shell; shell-backed entries require `/bin/sh`.

Builds require Python 3, NASM, and GNU ld. Running `./test.py` exercises the
compiler, protocol messages, shell and assembly tools, resources, prompts,
UTF-8 handling, and reload behavior. The checked-in manifest is a small demo;
copy it to a separate directory and pass that path to `./mcpc` to make a server.
