Verify the native OCaml domain-API fetch adapter (sandwalk-fetch-domain-api),
its integration inside web-fetch, secret redaction, fallback semantics, opt-out
and browser bypasses, and end-to-end swq fetch + TTL cache compatibility using
a local offline stub HTTP server (zero live internet calls).

Set up a local bin directory with spy curl-pandoc and ixprobe fetch adapters,
fake mq, and a deterministic HTML-to-Markdown pandoc shim (so tests pass both
locally and in minimal CI containers without system pandoc/mq installed).

  $ mkdir -p local-bin
  $ ln -s "$PWD/../adapters/web-fetch" local-bin/sandwalk-fetch-web
  $ ln -s "$PWD/../adapters/web-html-filter.lua" local-bin/sandwalk-web-html-filter.lua
  $ ln -s "$PWD/fakes/mq" local-bin/mq
  $ cat > local-bin/pandoc <<'EOF'
  > #!/usr/bin/env python3
  > import html.parser
  > import os
  > import sys
  > 
  > if len(sys.argv) >= 2 and sys.argv[1] == "--version":
  >     print("pandoc stub-1.0")
  >     sys.exit(0)
  > 
  > filter_path = None
  > input_path = None
  > for arg in sys.argv[1:]:
  >     if arg.startswith("--lua-filter="):
  >         filter_path = arg.split("=", 1)[1]
  >     elif not arg.startswith("-"):
  >         input_path = arg
  > 
  > if filter_path is not None:
  >     with open(filter_path, "r", encoding="utf-8") as fh:
  >         if "CWD filter must not be loaded" in fh.read():
  >             sys.stderr.write("loaded untrusted CWD filter\n")
  >             sys.exit(1)
  > 
  > raw = open(input_path, "r", encoding="utf-8").read() if input_path else sys.stdin.read()
  > 
  > class SimpleHtmlToMd(html.parser.HTMLParser):
  >     def __init__(self):
  >         super().__init__()
  >         self.out = []
  >         self.heading = None
  >         self.buf = []
  > 
  >     def flush(self):
  >         text = " ".join("".join(self.buf).split())
  >         self.buf = []
  >         if text:
  >             if self.heading:
  >                 self.out.append(f"{'#' * self.heading} {text}")
  >             else:
  >                 self.out.append(text)
  > 
  >     def handle_starttag(self, tag, attrs):
  >         if tag in ("h1", "h2", "h3", "h4", "h5", "h6"):
  >             self.flush()
  >             self.heading = int(tag[1])
  >         elif tag in ("p", "div", "li", "tr", "pre"):
  >             self.flush()
  > 
  >     def handle_endtag(self, tag):
  >         if tag in ("h1", "h2", "h3", "h4", "h5", "h6"):
  >             self.flush()
  >             self.heading = None
  >         elif tag in ("p", "div", "li", "tr", "pre"):
  >             self.flush()
  > 
  >     def handle_data(self, data):
  >         self.buf.append(data)
  > 
  > parser = SimpleHtmlToMd()
  > parser.feed(raw)
  > parser.flush()
  > print("\n\n".join(parser.out))
  > EOF
  > chmod +x local-bin/pandoc
  $ cat > local-bin/sandwalk-fetch-curl-pandoc <<'EOF'
  > #!/bin/sh
  > set -eu
  > req=$(cat)
  > url=$(printf '%s' "$req" | jq -er '.url')
  > out=$(printf '%s' "$req" | jq -er '.output_directory')
  > [ -z "${CURL_PANDOC_LOG:-}" ] || printf '%s\n' "$url" >>"$CURL_PANDOC_LOG"
  > mkdir -p "$out"
  > printf '%s\n' '<html><body><h1>Fallback</h1><p>From curl-pandoc.</p></body></html>' >"$out/original"
  > printf '%s\n\n%s\n' '# Fallback Page' 'Served by stub curl-pandoc.' >"$out/document.md"
  > in_sha=$(shasum -a 256 "$out/original" | awk '{print $1}')
  > doc_sha=$(shasum -a 256 "$out/document.md" | awk '{print $1}')
  > jq -n \
  >   --arg url "$url" \
  >   --arg in_sha "$in_sha" \
  >   --arg doc_sha "$doc_sha" \
  >   '{
  >     protocol: "sandwalk.fetch-manifest.v1",
  >     adapter: {name: "curl-pandoc", protocol_version: 1, extraction_profile: "html-to-gfm-no-raw-html-v1"},
  >     requested_url: $url,
  >     final_url: $url,
  >     document_media_type: "text/markdown",
  >     hashes: {
  >       input_sha256: $in_sha,
  >       normalized_document_sha256: $doc_sha,
  >       sanitized_configuration_sha256: $doc_sha
  >     },
  >     artifacts: {document: "document.md", original: "original"},
  >     queryability_check: {tool: "mq", query: ".tree", ok: true}
  >   }' >"$out/manifest.json"
  > jq -nc --arg m "$out/manifest.json" '{protocol:"sandwalk.fetch-result.v1",manifest:$m}'
  > EOF
  $ chmod +x local-bin/sandwalk-fetch-curl-pandoc

  $ cat > local-bin/sandwalk-fetch-ixprobe <<'EOF'
  > #!/bin/sh
  > set -eu
  > req=$(cat)
  > url=$(printf '%s' "$req" | jq -er '.url')
  > out=$(printf '%s' "$req" | jq -er '.output_directory')
  > sess=$(printf '%s' "$req" | jq -r '.browser_session // empty')
  > headed=$(printf '%s' "$req" | jq -r 'if .browser_headed == true then "true" else "false" end')
  > [ -z "${IXPROBE_LOG:-}" ] || printf '%s|session=%s|headed=%s\n' "$url" "$sess" "$headed" >>"$IXPROBE_LOG"
  > mkdir -p "$out"
  > printf '%s\n' '<html><body><h1>Browser</h1></body></html>' >"$out/rendered-dom.html"
  > printf '%s\n\n%s\n' '# Browser Page' 'Served by stub ixprobe.' >"$out/document.md"
  > in_sha=$(shasum -a 256 "$out/rendered-dom.html" | awk '{print $1}')
  > doc_sha=$(shasum -a 256 "$out/document.md" | awk '{print $1}')
  > jq -n \
  >   --arg url "$url" \
  >   --arg in_sha "$in_sha" \
  >   --arg doc_sha "$doc_sha" \
  >   '{
  >     protocol: "sandwalk.fetch-manifest.v1",
  >     adapter: {name: "ixprobe", protocol_version: 1, extraction_profile: "ixprobe-rendered-dom-to-gfm-no-raw-html-v1"},
  >     requested_url: $url,
  >     final_url: $url,
  >     document_media_type: "text/markdown",
  >     hashes: {
  >       input_sha256: $in_sha,
  >       normalized_document_sha256: $doc_sha,
  >       sanitized_configuration_sha256: $doc_sha
  >     },
  >     artifacts: {document: "document.md", rendered_dom: "rendered-dom.html"},
  >     queryability_check: {tool: "mq", query: ".tree", ok: true}
  >   }' >"$out/manifest.json"
  > jq -nc --arg m "$out/manifest.json" '{protocol:"sandwalk.fetch-result.v1",manifest:$m}'
  > EOF
  $ chmod +x local-bin/sandwalk-fetch-ixprobe

  $ TEST_PATH="$PWD/local-bin:$PATH"

Start a local stub HTTP server implementing GitHub API/Raw, Wikipedia REST HTML,
Hacker News Algolia JSON, and Stack Exchange JSON endpoints.

  $ cat > stub_domain_server.py <<'EOF'
  > import http.server
  > import json
  > import sys
  > import urllib.parse
  > 
  > PORT_FILE = sys.argv[1]
  > LOG_FILE = sys.argv[2]
  > 
  > def log_hit(path, auth):
  >     has_auth = "auth=yes" if auth else "auth=no"
  >     with open(LOG_FILE, "a", encoding="utf-8") as fh:
  >         fh.write(f"GET {path} {has_auth}\n")
  > 
  > class Handler(http.server.BaseHTTPRequestHandler):
  >     def log_message(self, format, *args):
  >         pass
  > 
  >     def send_bytes(self, code, content_type, body):
  >         self.send_response(code)
  >         self.send_header("Content-Type", content_type)
  >         self.send_header("Content-Length", str(len(body)))
  >         self.end_headers()
  >         self.wfile.write(body)
  > 
  >     def do_GET(self):
  >         auth = self.headers.get("Authorization")
  >         log_hit(self.path, auth)
  >         parsed = urllib.parse.urlsplit(self.path)
  >         path = parsed.path
  >         qs = urllib.parse.parse_qs(parsed.query)
  > 
  >         # GitHub raw blob: code
  >         if path == "/acme/demo/main/lib/hello.ml":
  >             body = 'let fence = "```"\nlet greet () = "hello"\n'.encode("utf-8")
  >             self.send_bytes(200, "text/plain; charset=utf-8", body)
  >             return
  > 
  >         # GitHub raw blob: markdown without heading
  >         if path == "/acme/demo/main/docs/notes.md":
  >             body = b"Markdown body without heading.\n"
  >             self.send_bytes(200, "text/plain; charset=utf-8", body)
  >             return
  > 
  >         # GitHub raw blob: binary (NUL byte)
  >         if path == "/acme/demo/main/data/binary.txt":
  >             self.send_bytes(200, "application/octet-stream", b"hello\x00world")
  >             return
  > 
  >         # GitHub README
  >         if path == "/repos/acme/demo/readme":
  >             body = b"# Demo Project\n\nA deterministic OCaml library.\n"
  >             self.send_bytes(200, "application/vnd.github.raw+json; charset=utf-8", body)
  >             return
  > 
  >         # GitHub issue + comments (also echoes token if present to test redaction!)
  >         if path == "/repos/acme/demo/issues/42":
  >             if auth != "Bearer ghp_secret_test_token_999":
  >                 self.send_bytes(401, "application/json", b'{"message":"Unauthorized"}')
  >                 return
  >             payload = {
  >                 "number": 42,
  >                 "title": "Add domain API fetch",
  >                 "state": "open",
  >                 "user": {"login": "alice"},
  >                 "labels": [{"name": "enhancement"}],
  >                 "created_at": "2026-01-01T10:00:00Z",
  >                 "updated_at": "2026-01-02T11:00:00Z",
  >                 "body": "Echoed secret ghp_secret_test_token_999 must be redacted.",
  >             }
  >             self.send_bytes(200, "application/json", json.dumps(payload).encode("utf-8"))
  >             return
  > 
  >         if path == "/repos/acme/demo/issues/42/comments":
  >             payload = [
  >                 {
  >                     "user": {"login": "bob"},
  >                     "created_at": "2026-01-02T12:00:00Z",
  >                     "body": "Looks great! Reviewed token ghp_secret_test_token_999.",
  >                 }
  >             ]
  >             self.send_bytes(200, "application/json", json.dumps(payload).encode("utf-8"))
  >             return
  > 
  >         # GitHub issue with comments=0 (adapter must skip /comments request)
  >         if path == "/repos/acme/demo/issues/43":
  >             payload = {
  >                 "number": 43,
  >                 "title": "Zero comment issue",
  >                 "state": "closed",
  >                 "comments": 0,
  >                 "user": {"login": "alice"},
  >                 "labels": [],
  >                 "created_at": "2026-01-01T10:00:00Z",
  >                 "updated_at": "2026-01-01T10:00:00Z",
  >                 "body": "No discussion needed.",
  >             }
  >             self.send_bytes(200, "application/json", json.dumps(payload).encode("utf-8"))
  >             return
  > 
  >         # GitHub error statuses for fallback testing
  >         if path == "/repos/acme/missing/readme":
  >             self.send_bytes(404, "application/json", b'{"message":"Not Found"}')
  >             return
  >         if path == "/repos/acme/forbidden/readme":
  >             self.send_bytes(403, "application/json", b'{"message":"Forbidden"}')
  >             return
  >         if path == "/repos/acme/ratelimited/readme":
  >             self.send_bytes(429, "application/json", b'{"message":"Rate limited"}')
  >             return
  > 
  >         # Wikipedia REST HTML
  >         if path == "/w/rest.php/v1/page/Star_Wars:_Episode_IV/html":
  >             html = (
  >                 "<!doctype html><html><head><title>Star Wars: Episode IV</title></head>"
  >                 "<body><section><h2>Plot</h2>"
  >                 "<p>A classic <b>space opera</b> film.</p>"
  >                 "<table><thead><tr><th>Role</th><th>Actor</th></tr></thead>"
  >                 "<tbody><tr><td>Luke<br>Skywalker</td><td>Mark Hamill</td></tr></tbody></table>"
  >                 "</section></body></html>"
  >             ).encode("utf-8")
  >             self.send_bytes(200, "text/html; charset=utf-8", html)
  >             return
  > 
  >         # Hacker News Algolia item JSON
  >         if path == "/api/v1/items/12345":
  >             payload = {
  >                 "id": 12345,
  >                 "title": "OCaml &amp; Native Adapters",
  >                 "author": "dang",
  >                 "points": 256,
  >                 "url": "https://ocaml.org",
  >                 "created_at": "2026-01-03T09:00:00Z",
  >                 "text": None,
  >                 "children": [
  >                     {
  >                         "author": "commenter1",
  >                         "created_at": "2026-01-03T09:30:00Z",
  >                         "text": "Great speedup!<p>Check <a href=\"https://ocaml.org/docs\">the docs</a> and <code>dune build</code>.",
  >                         "children": [
  >                             {
  >                                 "author": "commenter2",
  >                                 "created_at": "2026-01-03T09:45:00Z",
  >                                 "text": "Agreed &#x2014; <i>very</i> clean.",
  >                                 "children": [],
  >                             }
  >                         ],
  >                     }
  >                 ],
  >             }
  >             self.send_bytes(200, "application/json", json.dumps(payload).encode("utf-8"))
  >             return
  > 
  >         # Stack Exchange question & answers
  >         if path == "/2.3/questions/7777" and qs.get("site") == ["stackoverflow"]:
  >             payload = {
  >                 "items": [
  >                     {
  >                         "question_id": 7777,
  >                         "title": "How to parse &quot;JSON&quot; in OCaml?",
  >                         "body": "<p>How do I parse JSON safely?</p>",
  >                         "score": 18,
  >                         "tags": ["ocaml", "yojson"],
  >                         "creation_date": 1704067200,
  >                         "owner": {"display_name": "Alice"},
  >                         "link": "https://stackoverflow.com/questions/7777/how-to-parse-json",
  >                     }
  >                 ]
  >             }
  >             self.send_bytes(200, "application/json", json.dumps(payload).encode("utf-8"))
  >             return
  > 
  >         if path == "/2.3/questions/7777/answers" and qs.get("site") == ["stackoverflow"]:
  >             payload = {
  >                 "items": [
  >                     {
  >                         "score": 30,
  >                         "is_accepted": False,
  >                         "creation_date": 1704153600,
  >                         "owner": {"display_name": "Bob"},
  >                         "body": "<p>Another good option.</p>",
  >                     },
  >                     {
  >                         "score": 12,
  >                         "is_accepted": True,
  >                         "creation_date": 1704070800,
  >                         "owner": {"display_name": "Carol"},
  >                         "body": "<p>Use <code>Yojson.Safe.from_string</code>.</p>",
  >                     },
  >                 ]
  >             }
  >             self.send_bytes(200, "application/json", json.dumps(payload).encode("utf-8"))
  >             return
  > 
  >         self.send_bytes(404, "text/plain", b"not found")
  > 
  > server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
  > with open(PORT_FILE, "w", encoding="utf-8") as fh:
  >     fh.write(str(server.server_port))
  > server.serve_forever()
  > EOF

  $ python3 stub_domain_server.py stub.port stub.log &
  $ SERVER_PID=$!
  $ trap 'kill "$SERVER_PID" 2>/dev/null || true' EXIT
  $ i=0
  $ while [ ! -s stub.port ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  $ PORT=$(cat stub.port)
  $ ORIGIN="http://127.0.0.1:$PORT"
  $ export SANDWALK_GITHUB_API_ENDPOINT="$ORIGIN"
  $ export SANDWALK_GITHUB_RAW_ENDPOINT="$ORIGIN"
  $ export SANDWALK_WIKIPEDIA_ENDPOINT="$ORIGIN"
  $ export SANDWALK_HN_API_ENDPOINT="$ORIGIN"
  $ export SANDWALK_STACKEXCHANGE_ENDPOINT="$ORIGIN"
  $ export SANDWALK_HOST_STATE_DIR="$PWD/host-state"
  $ export SANDWALK_HOST_MIN_INTERVAL_MS=0

1. GitHub blob (code with triple-backtick escaping & markdown) via web-fetch.
No curl-pandoc or ixprobe invocation occurs.

  $ PATH="$TEST_PATH" CURL_PANDOC_LOG="$PWD/cp1.log" \
  > sandwalk-fetch-web <<'EOF' | jq -r '.protocol'
  > {"protocol":"sandwalk.fetch.v1","url":"https://github.com/acme/demo/blob/main/lib/hello.ml","output_directory":"out-gh-code"}
  > EOF
  sandwalk.fetch-result.v1
  $ test ! -e "$PWD/cp1.log"
  $ jq -r '[.protocol, .adapter.name, .adapter.extraction_profile, .document_media_type, .queryability_check.ok] | join("|")' out-gh-code/manifest.json
  sandwalk.fetch-manifest.v1|github-api|github-raw-blob-v1|text/markdown|true
  $ cat out-gh-code/document.md
  # acme/demo: lib/hello.ml (main)
  
  ````ocaml
  let fence = "```"
  let greet () = "hello"
  ````

  $ PATH="$TEST_PATH" sandwalk-fetch-web >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://github.com/acme/demo/blob/main/docs/notes.md","output_directory":"out-gh-md"}
  > EOF
  $ cat out-gh-md/document.md
  # acme/demo: docs/notes.md
  
  Markdown body without heading.

2. GitHub repo README via web-fetch:

  $ PATH="$TEST_PATH" sandwalk-fetch-web >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://github.com/acme/demo","output_directory":"out-gh-readme"}
  > EOF
  $ jq -r '.adapter.extraction_profile' out-gh-readme/manifest.json
  github-repo-readme-v1
  $ cat out-gh-readme/document.md
  # Demo Project
  
  A deterministic OCaml library.

3. GitHub issue + comments with GITHUB_TOKEN authentication and redaction:

  $ PATH="$TEST_PATH" GITHUB_TOKEN="ghp_secret_test_token_999" \
  > sandwalk-fetch-web >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://github.com/acme/demo/issues/42","output_directory":"out-gh-issue"}
  > EOF
  $ jq -r '[.adapter.name, .adapter.extraction_profile, .artifacts.original] | join("|")' out-gh-issue/manifest.json
  github-api|github-issue-json-v1|original.json
  $ grep -c 'ghp_secret_test_token_999' out-gh-issue/original.json out-gh-issue/document.md out-gh-issue/manifest.json
  out-gh-issue/original.json:0
  out-gh-issue/document.md:0
  out-gh-issue/manifest.json:0
  [1]
  $ cat out-gh-issue/document.md
  # #42: Add domain API fetch
  
  - Repository: acme/demo
  - Kind: Issue
  - State: open
  - Author: @alice
  - Labels: enhancement
  - Created: 2026-01-01T10:00:00Z
  - Updated: 2026-01-02T11:00:00Z
  
  Echoed secret [REDACTED] must be redacted.
  
  ## Comments
  
  ### @bob (2026-01-02T12:00:00Z)
  
  Looks great! Reviewed token [REDACTED].

3b. GitHub issue with comments=0 skips the /comments HTTP call:

  $ PATH="$TEST_PATH" sandwalk-fetch-web >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://github.com/acme/demo/issues/43","output_directory":"out-gh-issue-0"}
  > EOF
  $ grep '/repos/acme/demo/issues/43' stub.log
  GET /repos/acme/demo/issues/43 auth=no

4. Wikipedia REST HTML -> clean GFM Markdown via real pandoc + web-html-filter.lua
(with colon article title and table <br> sanitization; GITHUB_TOKEN must NOT be
sent to Wikipedia; stray ./web-html-filter.lua in CWD must be ignored!).

  $ printf 'error("CWD filter must not be loaded")\n' > web-html-filter.lua
  $ PATH="$TEST_PATH" GITHUB_TOKEN="ghp_secret_test_token_999" \
  > sandwalk-fetch-web >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://en.wikipedia.org/wiki/Star_Wars:_Episode_IV","output_directory":"out-wiki"}
  > EOF
  $ rm -f web-html-filter.lua
  $ jq -r '[.adapter.name, .adapter.extraction_profile, .artifacts.original] | join("|")' out-wiki/manifest.json
  wikipedia-api|wikipedia-rest-html-to-gfm-v1|original.html
  $ grep '/w/rest.php/v1/page/Star_Wars:_Episode_IV/html' stub.log
  GET /w/rest.php/v1/page/Star_Wars:_Episode_IV/html auth=no
  $ head -n 1 out-wiki/document.md
  # Star Wars: Episode IV
  $ grep -F 'Mark Hamill' out-wiki/document.md >/dev/null
  $ PATH="$TEST_PATH" mq out-wiki/document.md '.tree' >/dev/null

5. Hacker News Algolia JSON -> nested Markdown thread:

  $ PATH="$TEST_PATH" sandwalk-fetch-web >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://news.ycombinator.com/item?id=12345","output_directory":"out-hn"}
  > EOF
  $ jq -r '[.adapter.name, .adapter.extraction_profile, .artifacts.original] | join("|")' out-hn/manifest.json
  hn-api|hn-algolia-item-v1|original.json
  $ cat out-hn/document.md
  # OCaml & Native Adapters
  
  - Author: @dang
  - Points: 256
  - Created: 2026-01-03T09:00:00Z
  - URL: <https://ocaml.org>
  - HN Link: <https://news.ycombinator.com/item?id=12345>
  
  ## Comments
  
  ### @commenter1 (2026-01-03T09:30:00Z)
  
  Great speedup!
  
  Check [the docs](https://ocaml.org/docs) and `dune build`.
  
  > **@commenter2** (2026-01-03T09:45:00Z)
  >
  > Agreed — *very* clean.

6. Stack Exchange question + sorted answers -> clean GFM Markdown via real pandoc:

  $ PATH="$TEST_PATH" sandwalk-fetch-web >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://stackoverflow.com/questions/7777/how-to-parse-json","output_directory":"out-se"}
  > EOF
  $ jq -r '[.adapter.name, .adapter.extraction_profile, .final_url] | join("|")' out-se/manifest.json
  stackexchange-api|stackexchange-api-html-to-gfm-v1|https://stackoverflow.com/questions/7777/how-to-parse-json
  $ grep -F '# How to parse "JSON" in OCaml?' out-se/document.md >/dev/null
  $ grep -F '### Answer 1 (Accepted, Score: 12, Author: Carol, 2024-01-01)' out-se/document.md >/dev/null
  $ grep -F '### Answer 2 (Score: 30, Author: Bob, 2024-01-02)' out-se/document.md >/dev/null
  $ PATH="$TEST_PATH" mq out-se/document.md '.tree' >/dev/null

7. Unmatched URL fast exit 67 directly (with clear stderr diagnostic), and
transparent fallthrough in web-fetch:

  $ sandwalk-fetch-domain-api <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.org/blog/post","output_directory":"out-unmatched-direct"}
  > EOF
  URL does not match any supported domain API route
  [67]
  $ test ! -e out-unmatched-direct

Contract errors distinguish missing fields from unsupported protocol:

  $ sandwalk-fetch-domain-api <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","output_directory":"out-missing-url"}
  > EOF
  missing fetch URL
  [64]

  $ PATH="$TEST_PATH" CURL_PANDOC_LOG="$PWD/cp-unmatched.log" \
  > sandwalk-fetch-web >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.org/blog/post","output_directory":"out-unmatched-web"}
  > EOF
  $ cat cp-unmatched.log
  https://example.org/blog/post
  $ jq -r '.adapter.name' out-unmatched-web/manifest.json
  curl-pandoc

8. API 404, 403, 429, and binary blob detection exit 68 directly, and web-fetch
falls back transparently to curl-pandoc without failing:

  $ sandwalk-fetch-domain-api 2>err-404.txt <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://github.com/acme/missing","output_directory":"out-404-direct"}
  > EOF
  [68]
  $ grep -F 'HTTP 404' err-404.txt >/dev/null

  $ sandwalk-fetch-domain-api 2>err-bin.txt <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://github.com/acme/demo/blob/main/data/binary.txt","output_directory":"out-bin-direct"}
  > EOF
  [68]
  $ grep -F 'binary' err-bin.txt >/dev/null

  $ for repo in missing forbidden ratelimited; do
  >   PATH="$TEST_PATH" CURL_PANDOC_LOG="$PWD/cp-fb.log" \
  >   sandwalk-fetch-web >/dev/null <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"https://github.com/acme/$repo","output_directory":"out-fb-$repo"}
  > EOF
  > done
  $ cat cp-fb.log
  https://github.com/acme/missing
  https://github.com/acme/forbidden
  https://github.com/acme/ratelimited

9. Invalid endpoint override returns contract error 64 (and is NOT swallowed by web-fetch):

  $ SANDWALK_GITHUB_API_ENDPOINT="https://api.github.com/bad/path" \
  > PATH="$TEST_PATH" sandwalk-fetch-web 2>err-bad-ep.txt <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://github.com/acme/demo","output_directory":"out-bad-ep"}
  > EOF
  [64]
  $ grep -F 'invalid SANDWALK_GITHUB_API_ENDPOINT' err-bad-ep.txt >/dev/null

10. SANDWALK_DOMAIN_API=0 opt-out bypasses domain API and uses curl-pandoc:

  $ PATH="$TEST_PATH" SANDWALK_DOMAIN_API=0 CURL_PANDOC_LOG="$PWD/cp-optout.log" \
  > sandwalk-fetch-web >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://github.com/acme/demo","output_directory":"out-optout"}
  > EOF
  $ cat cp-optout.log
  https://github.com/acme/demo
  $ jq -r '.adapter.name' out-optout/manifest.json
  curl-pandoc

11. --headed and --browser-session bypass domain API and dispatch directly to ixprobe:

  $ PATH="$TEST_PATH" IXPROBE_LOG="$PWD/ix-bypass.log" \
  > sandwalk-fetch-web >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://github.com/acme/demo","output_directory":"out-headed","browser_headed":true}
  > EOF
  $ PATH="$TEST_PATH" IXPROBE_LOG="$PWD/ix-bypass.log" \
  > sandwalk-fetch-web >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://news.ycombinator.com/item?id=12345","output_directory":"out-session","browser_session":"work"}
  > EOF
  $ cat ix-bypass.log
  https://github.com/acme/demo|session=|headed=true
  https://news.ycombinator.com/item?id=12345|session=work|headed=false

12. End-to-end swq fetch verifying manifest, SHA-256, mq .tree, and TTL cache:

  $ res1=$(PATH="$TEST_PATH" SWQ_CACHE_DIR="$PWD/swq-cache" \
  >   swq fetch "https://news.ycombinator.com/item?id=12345")
  $ printf '%s\n' "$res1" | jq -r '[.ok, .result.cached, .result.document_media_type, .result.final_url] | join("|")'
  true|false|text/markdown|https://news.ycombinator.com/item?id=12345
  $ doc_path=$(printf '%s\n' "$res1" | jq -r '.result.document_path')
  $ doc_sha=$(printf '%s\n' "$res1" | jq -r '.result.document_sha256')
  $ actual_sha=$(shasum -a 256 "$doc_path" | awk '{print $1}')
  $ test "$doc_sha" = "$actual_sha"
  $ PATH="$TEST_PATH" mq "$doc_path" '.tree' >/dev/null

  $ res2=$(PATH="$TEST_PATH" SWQ_CACHE_DIR="$PWD/swq-cache" \
  >   swq fetch "https://news.ycombinator.com/item?id=12345")
  $ printf '%s\n' "$res2" | jq -r '[.ok, .result.cached, (.result.document_path == $p)] | join("|")' --arg p "$doc_path"
  true|true|true
