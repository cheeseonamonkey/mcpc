# mcpc

Compile a directory of tools, resources, prompts and skills into a small Linux x86-64 MCP stdio server. The example server is approximately 10 KiB and has no libc dependency.

## Build and try

Install Python 3, NASM and GNU binutils, then:

```sh
./mcpc check                 # validate manifest
./mcpc build                 # write bin/server
./test.py                    # integration tests
claude mcp add demo -- "$PWD/bin/server"
```

`./mcpc run` builds and runs the server over stdio; build messages go to stderr. The original `./mcpc MANIFEST -o OUTPUT` syntax remains supported. Output directories are created as needed. Run `./mcpc --help` for options.

## Make a server

Start with the included `manifest/`, or create another:

```sh
mkdir -p my-server/tools my-server/resources/notes
printf '%s\n' 'printf "Hello, %s!\\n" "${ARG_name:-world}"' > my-server/tools/hello.sh
printf '%s\n' '{"description":"Greet a person","inputSchema":{"type":"object","properties":{"name":{"type":"string"}}}}' > my-server/tools/hello.json
printf '%s\n' 'A resource baked into the executable.' > my-server/resources/notes/about.txt
./mcpc check my-server
./mcpc build my-server -o bin/hello-server
```

For a second build, add a live resource and rebuild:

```sh
printf '%s\n' 'date -u' > my-server/resources/now.sh
./mcpc build my-server -o bin/hello-server
```

| Manifest path | Result |
|---|---|
| `tools/NAME.sh` | Shell tool; JSON arguments on stdin and `$ARG_name` environment variables |
| `tools/NAME.asm`, `.hex`, `.bin` | Position-independent x86-64 tool; return status in `eax` |
| `tools/NAME.json` | Tool description and input schema |
| `resources/path/FILE` | Embedded resource at `res:///path/FILE` |
| `resources/path/FILE.sh` | Dynamic text resource at `res:///path/FILE` |
| `prompts/NAME.md` | Template prompt using `{{argument}}` |
| `prompts/NAME.sh` and `.json` | Dynamic prompt and argument metadata |
| `skills/NAME/SKILL.md` and files | Embedded skill and resources |
| `server.json` | Server name and version |

A rebuild atomically replaces the executable. A running server watches for the replacement, restarts and sends list-change notifications. Only one call runs at a time; requests are limited to 64 KiB and output to 1 MiB, with a 30-second child timeout. One experimental subscription is supported.

## Compatibility and trust

This is an experimental prototype, not a complete or independently certified MCP implementation. It advertises MCP `2025-11-25`; version negotiation, full JSON-RPC validation, cancellation, resource subscriptions and cross-platform support remain unqualified or unimplemented. `server/discover`, `skills/*` and `subscriptions/*` are experimental extensions and require client support. Skills are also exposed as ordinary resources.

The generated binary needs Linux x86-64. Shell-backed entries need `/bin/sh`; machine-code entries do not. Manifest scripts and native code run with the server user's privileges. Only compile manifests you trust. See [PAPER.md](PAPER.md) for size measurements and their scope.
