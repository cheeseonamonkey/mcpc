#!/usr/bin/env python3
import json, os, pathlib, select, shutil, subprocess, tempfile
here = pathlib.Path(__file__).resolve().parent
tmp = pathlib.Path(tempfile.mkdtemp()); m = tmp / "m"; shutil.copytree(here / "manifest", m)
(m / "tools/env.sh").write_text('printf "%s|" "$ARG_s" "$ARG_n"; cat')
(m / "tools/junk.sh").write_text("printf 'a\\377\\001\"\\\\'; exit 3")
(m / "tools/big.sh").write_text("head -c 200000 /dev/zero | tr '\\0' x")
(m / "resources/nested").mkdir()
(m / "resources/nested/message.txt").write_text("nested resource")
(m / "resources/nested/dynamic.sh").write_text("printf dynamic")
subprocess.run([here / "mcpc", "check", m], check=True, capture_output=True)
build = lambda: subprocess.run([here / "mcpc", m, "-o", tmp / "server"], check=True, capture_output=True)
build()
p = subprocess.Popen([tmp / "server"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
buf = b""
def recv(t=5):
    global buf
    while b"\n" not in buf:
        assert select.select([p.stdout], [], [], t)[0], "timeout"
        chunk = os.read(p.stdout.fileno(), 65536); assert chunk, "server died"; buf += chunk
    line, buf = buf.split(b"\n", 1); return json.loads(line.decode())
def send(method, params=None, id=1):
    d = {"jsonrpc": "2.0", "method": method}
    if params is not None: d["params"] = params
    if id is not None: d["id"] = id
    p.stdin.write(json.dumps(d).encode() + b"\n")
def call(method, params=None):
    send(method, params); r = recv(); assert r["id"] == 1; return r["result"] if "result" in r else r["error"]
text = lambda n, a={}: call("tools/call", {"name": n, "arguments": a})["content"][0]["text"]

assert call("initialize", {})["serverInfo"]["name"] == "mcpc-demo"
assert call("server/discover")["supportedVersions"] == ["2026-07-28"]
assert call("ping") == {}
assert len(call("tools/list")["tools"]) == 6
assert text("greet") == "Hello, world!\n"
assert text("greet", {"who": '$(id) "q" é 😀'}) == 'Hello, $(id) "q" é 😀!\n'
assert text("asmhi") == "hi from assembly" and text("rawhi") == "ok\n"
out = text("env", {"s": "a\nb\t\\", "n": [1, 2]}); assert out.startswith("a\nb\t\\|[1, 2]|{"), out
r = call("tools/call", {"name": "junk"}); assert r["isError"] and r["content"][0]["text"] == 'a\ufffd\x01"\\'
assert len(text("big")) == 200000
assert call("tools/call", {"name": "nope"})["code"] == -32602
assert call("nope/x")["code"] == -32601
for res in call("resources/list")["resources"]:
    assert call("resources/read", {"uri": res["uri"]})["contents"][0]["text"], res
assert call("resources/read", {"uri": "res:///nested/message.txt"})["contents"][0]["text"] == "nested resource"
assert call("resources/read", {"uri": "res:///nested/dynamic"})["contents"][0]["text"] == "dynamic"
g = call("prompts/get", {"name": "explain", "arguments": {"topic": 'a "b"', "audience": "cats"}})
assert g["messages"][0]["content"]["text"] == 'Explain a "b" for cats.\n', g
assert call("prompts/get", {"name": "diff"})["messages"][0]["content"]["text"].startswith("Review this diff")
s = call("skills/list")["skills"][0]; assert call("skills/get", {"uri": s["uri"]})["skill"] == s
call("prompts/list"); call("resources/templates/list")

(m / "tools/new.sh").write_text("echo new"); build()              # hot reload, legacy client
assert [recv()["method"] for _ in range(3)][0] == "notifications/tools/list_changed"
assert text("new") == "new\n"
send("subscriptions/listen", {"notifications": {"toolsListChanged": True}}, "s1")
assert recv()["method"] == "notifications/subscriptions/acknowledged"
build(); n = [recv() for _ in range(3)]                           # state survives reload
assert n[0]["params"]["_meta"]["io.modelcontextprotocol/subscriptionId"] == "s1", n
assert call("ping") == {}
p.stdin.close(); assert p.wait(5) == 0
shutil.rmtree(tmp); print("all tests passed")

# Invalid manifests should fail with actionable errors, before linking.
with tempfile.TemporaryDirectory() as d:
    root = pathlib.Path(d)
    (root / "tools").mkdir()
    (root / "tools/bad.sh").write_text("echo ok")
    meta = root / "tools/bad.json"
    for raw, expected in [("[]", "metadata must be a JSON object"), ('{"inputSchema":{"type":"string"}}', "inputSchema must be an object schema")]:
        meta.write_text(raw)
        result = subprocess.run([here / "mcpc", root, "-o", root / "out"], capture_output=True, text=True)
        assert result.returncode != 0 and expected in result.stderr, result.stderr
    meta.unlink()
    (root / "tools/empty.bin").write_bytes(b"")
    result = subprocess.run([here / "mcpc", root, "-o", root / "out"], capture_output=True, text=True)
    assert result.returncode != 0 and "machine code is empty" in result.stderr, result.stderr
print("invalid manifest checks passed")
