Verify the five remote API adapters (firecrawl-fetch, firecrawl-search,
jina-fetch, kagi-search, and tavily-fetch) end-to-end with local Python stub
HTTP servers (zero external network calls).

Set up a local bin directory exposing fake mq so fetch queryability checks are
deterministic and offline.

  $ mkdir -p local-bin
  $ ln -s "$PWD/fakes/mq" local-bin/mq
  $ TEST_PATH="$PWD/local-bin:$PATH"

Start a local stub HTTP server implementing Firecrawl v2 (/v2/scrape,
/v2/search), Jina Reader (GET /<url>), Kagi (/api/v0/search), and Tavily
Extract (/extract).

  $ cat > remote_stub_server.py <<'EOF'
  > import http.server
  > import json
  > import sys
  > import urllib.parse
  > 
  > PORT_FILE = sys.argv[1]
  > REDIRECT_LOG = sys.argv[2]
  > 
  > class Handler(http.server.BaseHTTPRequestHandler):
  >     def log_message(self, format, *args):
  >         pass
  > 
  >     def send_raw(self, code, content_type, body, extra_headers=None):
  >         self.send_response(code)
  >         self.send_header("Content-Type", content_type)
  >         self.send_header("Content-Length", str(len(body)))
  >         if extra_headers:
  >             for k, v in extra_headers.items():
  >                 self.send_header(k, v)
  >         self.end_headers()
  >         self.wfile.write(body)
  > 
  >     def send_json(self, code, payload, extra_headers=None):
  >         body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
  >         self.send_raw(code, "application/json", body, extra_headers=extra_headers)
  > 
  >     def send_redirect(self):
  >         host = self.headers.get("Host", "127.0.0.1")
  >         self.send_raw(
  >             302,
  >             "text/plain",
  >             b"Found",
  >             extra_headers={"Location": f"http://{host}/redirect-target"},
  >         )
  > 
  >     def do_GET(self):
  >         parsed = urllib.parse.urlsplit(self.path)
  >         path = parsed.path
  >         qs = urllib.parse.parse_qs(parsed.query)
  > 
  >         if path == "/redirect-target":
  >             with open(REDIRECT_LOG, "a", encoding="utf-8") as fh:
  >                 fh.write(f"GET {self.headers.get('Authorization', '')}\n")
  >             self.send_json(200, {"leaked": True})
  >             return
  > 
  >         # Kagi Search API
  >         if path == "/api/v0/search":
  >             auth = self.headers.get("Authorization")
  >             if auth != "Bot kagi-test-secret":
  >                 self.send_json(401, {"error": [{"code": 401, "msg": "unauthorized"}]})
  >                 return
  >             q = qs.get("q", [""])[0]
  >             if q == "redirect":
  >                 self.send_redirect()
  >                 return
  >             if q == "non-json":
  >                 self.send_raw(200, "text/html", b"<html>not json</html>")
  >                 return
  >             if q == "oversized":
  >                 self.send_raw(200, "application/json", b"{" + (b" " * 1_048_580) + b"}")
  >                 return
  >             if q == "http-500":
  >                 self.send_json(500, {"error": [{"code": 500, "msg": "boom"}]})
  >                 return
  >             if q == "api-error":
  >                 self.send_json(200, {
  >                     "meta": {"id": "req-err"},
  >                     "error": [{"code": 101, "msg": "Insufficient credit for kagi-test-secret"}],
  >                     "data": [],
  >                 })
  >                 return
  >             if q == "boundary-redact":
  >                 self.send_json(200, {
  >                     "meta": {"id": "req-boundary"},
  >                     "error": [{"code": 102, "msg": ("x" * 115) + "kagi-test-secret tail"}],
  >                     "data": [],
  >                 })
  >                 return
  >             self.send_json(200, {
  >                 "meta": {"id": "req-ok"},
  >                 "data": [
  >                     {
  >                         "t": 0,
  >                         "url": "https://kagi.example/first",
  >                         "title": "Kagi " + ("Ж" * 300),
  >                         "snippet": "Primary\nkagi\tsnippet.",
  >                     },
  >                     {
  >                         "t": 1,
  >                         "list": ["related query 1", "related query 2"],
  >                     },
  >                     {
  >                         "t": False,
  >                         "url": "https://kagi.example/bool-trap",
  >                         "title": "Bool Trap",
  >                         "snippet": "Should be skipped because False is bool",
  >                     },
  >                     {
  >                         "t": 0,
  >                         "url": "ftp://kagi.example/bad-scheme",
  >                         "title": "Bad Scheme",
  >                         "snippet": "Skip non-HTTP",
  >                     },
  >                     {
  >                         "t": 0,
  >                         "url": "https://kagi.example/second",
  >                         "title": "Kagi Second",
  >                         "snippet": "Second search hit.",
  >                     },
  >                     {
  >                         "t": 0,
  >                         "url": "https://kagi.example/third",
  >                         "title": "Kagi Third",
  >                         "snippet": "Should be dropped when limit=2.",
  >                     },
  >                 ],
  >             })
  >             return
  > 
  >         # Jina Reader API: GET /<target_url>
  >         if path.startswith("/http://") or path.startswith("/https://"):
  >             target = self.path[1:]
  >             auth = self.headers.get("Authorization")
  >             if target.endswith("/redirect"):
  >                 self.send_redirect()
  >                 return
  >             if target.endswith("/http-429"):
  >                 self.send_json(429, {"code": 429, "status": 42900, "message": "Rate limit"})
  >                 return
  >             if target.endswith("/http-422"):
  >                 self.send_json(422, {"code": 422, "status": 42200, "message": "Unprocessable target"})
  >                 return
  >             if target.endswith("/http-451"):
  >                 self.send_json(451, {"code": 451, "status": 45100, "message": "Unavailable for legal reasons"})
  >                 return
  >             if target.endswith("/envelope-401"):
  >                 self.send_json(200, {"code": 401, "status": 40100, "message": "Invalid API key"})
  >                 return
  >             if target.endswith("/envelope-429"):
  >                 self.send_json(200, {"code": 200, "status": 42900, "message": "Quota exceeded"})
  >                 return
  >             if target.endswith("/envelope-500"):
  >                 self.send_json(200, {"code": 500, "status": 50000, "message": "Internal error"})
  >                 return
  >             if target.endswith("/envelope-error"):
  >                 self.send_json(200, {
  >                     "code": 200,
  >                     "status": 42200,
  >                     "message": "Target blocked by upstream",
  >                 })
  >                 return
  >             if target.endswith("/code-403"):
  >                 self.send_json(200, {
  >                     "code": 403,
  >                     "status": 20000,
  >                     "message": "Forbidden page",
  >                 })
  >                 return
  >             if "%23section-2" in target:
  >                 self.send_json(200, {
  >                     "code": 200,
  >                     "status": 20000,
  >                     "data": {
  >                         "title": "Fragment Preserved",
  >                         "url": "https://jina.example/frag#section-2",
  >                         "content": f"Wire path was {target}.\n",
  >                     },
  >                 })
  >                 return
  >             if target.endswith("/echo-key"):
  >                 self.send_json(200, {
  >                     "code": 200,
  >                     "status": 20000,
  >                     "debug": {"echoed": "token=jina-test-secret"},
  >                     "data": {
  >                         "title": "Jina Echo Test",
  >                         "url": target,
  >                         "content": "Safe reader content.\n",
  >                     },
  >                 })
  >                 return
  >             if target.endswith("/headed"):
  >                 if auth != "Bearer jina-test-secret":
  >                     self.send_json(401, {"code": 401, "message": "missing bearer"})
  >                     return
  >                 self.send_json(200, {
  >                     "code": 200,
  >                     "status": 20000,
  >                     "data": {
  >                         "title": "Duplicate Title",
  >                         "url": "https://jina.example/canonical",
  >                         "content": "# Existing Jina Heading\n\nAuthenticated reader body.\n",
  >                     },
  >                 })
  >                 return
  >             if target.endswith("/anon"):
  >                 if auth is not None:
  >                     self.send_json(400, {"code": 400, "message": "unexpected auth header"})
  >                     return
  >                 self.send_json(200, {
  >                     "code": 200,
  >                     "status": 20000,
  >                     "data": {
  >                         "title": "Anonymous Jina Article",
  >                         "url": target,
  >                         "content": "Fetched anonymously via Jina Reader.\n\nSecond paragraph.",
  >                     },
  >                 })
  >                 return
  > 
  >         self.send_json(404, {"error": "unknown GET path"})
  > 
  >     def do_POST(self):
  >         length = int(self.headers.get("Content-Length", "0"))
  >         body = json.loads(self.rfile.read(length).decode("utf-8"))
  >         auth = self.headers.get("Authorization")
  > 
  >         # Firecrawl Scrape API
  >         if self.path == "/v2/scrape":
  >             target = body.get("url", "")
  >             if target.endswith("/redirect"):
  >                 self.send_redirect()
  >                 return
  >             if target.endswith("/non-json"):
  >                 self.send_raw(200, "text/html", b"<html>bad gateway</html>")
  >                 return
  >             if target.endswith("/oversized"):
  >                 self.send_raw(200, "application/json", b"{" + (b" " * 10_485_765) + b"}")
  >                 return
  >             if target.endswith("/http-500"):
  >                 self.send_json(500, {"success": False, "error": "server error"})
  >                 return
  >             if target.endswith("/scrape-hijack"):
  >                 self.send_json(200, {
  >                     "success": False,
  >                     "error": "cookie is not set; operation not permitted",
  >                 })
  >                 return
  >             if target.endswith("/scrape-fail"):
  >                 self.send_json(200, {
  >                     "success": False,
  >                     "error": "Blocked target for fc-test-secret",
  >                 })
  >                 return
  >             if target.endswith("/status-404"):
  >                 self.send_json(200, {
  >                     "success": True,
  >                     "data": {
  >                         "markdown": "# Not Found\n\nMissing.",
  >                         "metadata": {"title": "Missing", "sourceURL": target, "statusCode": 404},
  >                     },
  >                 })
  >                 return
  >             if target.endswith("/keyless"):
  >                 if auth is not None:
  >                     self.send_json(400, {"success": False, "error": "unexpected auth"})
  >                     return
  >                 self.send_json(200, {
  >                     "success": True,
  >                     "data": {
  >                         "markdown": "# Self-Hosted Heading\n\nKeyless scrape body.\n",
  >                         "metadata": {
  >                             "title": "Ignored Duplicate Title",
  >                             "sourceURL": target,
  >                             "statusCode": 200,
  >                         },
  >                     },
  >                 })
  >                 return
  >             if auth != "Bearer fc-test-secret":
  >                 self.send_json(401, {"success": False, "error": "unauthorized"})
  >                 return
  >             if target.endswith("/echo-key"):
  >                 self.send_json(200, {
  >                     "success": True,
  >                     "data": {
  >                         "markdown": "# Firecrawl Echo\n\nSafe body.\n",
  >                         "metadata": {
  >                             "title": "Firecrawl Echo",
  >                             "sourceURL": target,
  >                             "statusCode": 200,
  >                             "requestTrace": "auth=fc-test-secret",
  >                         },
  >                     },
  >                 })
  >                 return
  >             self.send_json(200, {
  >                 "success": True,
  >                 "data": {
  >                     "markdown": "Scraped body without leading heading.\n\nMore details.",
  >                     "metadata": {
  >                         "title": "Firecrawl Cloud Article",
  >                         "sourceURL": "https://firecrawl.example/final",
  >                         "statusCode": 200,
  >                     },
  >                 },
  >             })
  >             return
  > 
  >         # Firecrawl Search API
  >         if self.path == "/v2/search":
  >             q = body.get("query", "")
  >             if q == "redirect":
  >                 self.send_redirect()
  >                 return
  >             if q == "http-429":
  >                 self.send_json(429, {"success": False, "error": "rate limited"})
  >                 return
  >             if q == "search-fail":
  >                 self.send_json(200, {"success": False, "error": "upstream failure"})
  >                 return
  >             if q == "boundary-redact":
  >                 self.send_json(200, {
  >                     "success": False,
  >                     "error": ("x" * 195) + "fc-test-secret tail",
  >                 })
  >                 return
  >             if q == "list-keyless":
  >                 if auth is not None:
  >                     self.send_json(400, {"success": False, "error": "unexpected auth"})
  >                     return
  >                 self.send_json(200, {
  >                     "success": True,
  >                     "data": [
  >                         {
  >                             "url": "https://selfhost.example/doc",
  >                             "title": "Self Hosted List Item",
  >                             "markdown": "## Heading\nMarkdown fallback\tsnippet.",
  >                         },
  >                         {
  >                             "url": "javascript:alert(1)",
  >                             "title": "Bad URL",
  >                             "description": "Skip me",
  >                         },
  >                     ],
  >                 })
  >                 return
  >             if auth != "Bearer fc-test-secret":
  >                 self.send_json(401, {"success": False, "error": "unauthorized"})
  >                 return
  >             self.send_json(200, {
  >                 "success": True,
  >                 "data": {
  >                     "web": [
  >                         {
  >                             "url": "https://firecrawl.example/v2-highlights",
  >                             "title": "FC " + ("Ж" * 300),
  >                             "highlights": ["Highlight one\nline", "Highlight two"],
  >                             "description": "Should not override highlights",
  >                         },
  >                         {
  >                             "url": "https://firecrawl.example/v2-desc",
  >                             "title": "FC Desc",
  >                             "description": "Description fallback\ttext.",
  >                         },
  >                     ],
  >                 },
  >             })
  >             return
  > 
  >         # Tavily Extract API
  >         if self.path == "/extract":
  >             if auth != "Bearer tavily-extract-secret":
  >                 self.send_json(401, {"error": "unauthorized"})
  >                 return
  >             target = (body.get("urls") or [""])[0]
  >             depth = body.get("extract_depth")
  >             if target.endswith("/redirect"):
  >                 self.send_redirect()
  >                 return
  >             if target.endswith("/bad-shape"):
  >                 self.send_json(200, {"message": "bad gateway"})
  >                 return
  >             if target.endswith("/http-429"):
  >                 self.send_json(429, {"error": "rate limited"})
  >                 return
  >             if target.endswith("/extract-fail"):
  >                 self.send_json(200, {
  >                     "results": [],
  >                     "failed_results": [
  >                         {
  >                             "url": target,
  >                             "error": "Blocked by robots for tavily-extract-secret",
  >                         }
  >                     ],
  >                 })
  >                 return
  >             if target.endswith("/echo-key"):
  >                 self.send_json(200, {
  >                     "results": [
  >                         {
  >                             "url": target,
  >                             "raw_content": "# Tavily Echo\n\nSafe body.\n",
  >                         }
  >                     ],
  >                     "failed_results": [],
  >                     "debug": {"key": "tavily-extract-secret"},
  >                 })
  >                 return
  >             if target.endswith("/advanced"):
  >                 self.send_json(200, {
  >                     "results": [
  >                         {
  >                             "url": target,
  >                             "raw_content": f"# Tavily Advanced Doc\n\nExtracted with depth={depth}.\n",
  >                         }
  >                     ],
  >                     "failed_results": [],
  >                 })
  >                 return
  >             self.send_json(200, {
  >                 "results": [
  >                     {
  >                         "url": target,
  >                         "raw_content": f"Headingless raw content with depth={depth}.\n\nSecond paragraph.",
  >                     }
  >                 ],
  >                 "failed_results": [],
  >             })
  >             return
  > 
  >         self.send_json(404, {"error": "unknown POST path"})
  > 
  > server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
  > with open(PORT_FILE, "w", encoding="utf-8") as fh:
  >     fh.write(str(server.server_port))
  > server.serve_forever()
  > EOF

  $ python3 remote_stub_server.py stub.port redirect.log &
  $ SERVER_PID=$!
  $ trap 'kill "$SERVER_PID" 2>/dev/null || true' EXIT
  $ i=0
  $ while [ ! -s stub.port ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  $ PORT=$(cat stub.port)
  $ ORIGIN="http://127.0.0.1:$PORT"

1. firecrawl-fetch: authenticated happy path via swq fetch (manifest, SHA-256,
mq .tree, sourceURL final_url, heading prepended, no secret leakage).

  $ out=$(FIRECRAWL_API_KEY="fc-test-secret" SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" swq fetch "https://firecrawl.example/raw" \
  >   --adapter ../adapters/firecrawl-fetch --out-dir "$PWD/fc-fetch-auth")
  $ printf '%s\n' "$out" | jq -c '{ok, final_url: .result.final_url, media_type: .result.document_media_type, cached: .result.cached}'
  {"ok":true,"final_url":"https://firecrawl.example/final","media_type":"text/markdown","cached":false}
  $ jq -r '[.adapter.name, .adapter.authenticated, .artifacts.document, .artifacts.original, .queryability_check.tool, .queryability_check.ok] | @tsv' \
  >   "$PWD/fc-fetch-auth/manifest.json"
  firecrawl-scrape	true	document.md	original.json	mq	true
  $ cat "$PWD/fc-fetch-auth/document.md"
  # Firecrawl Cloud Article
  
  Scraped body without leading heading.
  
  More details.
  $ test -s "$PWD/fc-fetch-auth/original.json"
  $ grep -q 'fc-test-secret' "$PWD/fc-fetch-auth/original.json" "$PWD/fc-fetch-auth/manifest.json"
  [1]

firecrawl-fetch recursively redacts echoed API key in original.json:

  $ out=$(FIRECRAWL_API_KEY="fc-test-secret" SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" swq fetch "https://firecrawl.example/echo-key" \
  >   --adapter ../adapters/firecrawl-fetch --out-dir "$PWD/fc-fetch-echo")
  $ jq -r '.data.metadata.requestTrace' "$PWD/fc-fetch-echo/original.json"
  auth=[redacted]
  $ grep -q 'fc-test-secret' "$PWD/fc-fetch-echo/original.json" "$PWD/fc-fetch-echo/manifest.json"
  [1]

firecrawl-fetch keyless self-hosted endpoint + existing heading preservation:

  $ out=$(env -u FIRECRAWL_API_KEY SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" swq fetch "https://firecrawl.example/keyless" \
  >   --adapter ../adapters/firecrawl-fetch --out-dir "$PWD/fc-fetch-keyless")
  $ printf '%s\n' "$out" | jq -c '{ok, final_url: .result.final_url}'
  {"ok":true,"final_url":"https://firecrawl.example/keyless"}
  $ jq -r '[.adapter.name, .adapter.authenticated] | @tsv' "$PWD/fc-fetch-keyless/manifest.json"
  firecrawl-scrape	false
  $ cat "$PWD/fc-fetch-keyless/document.md"
  # Self-Hosted Heading
  
  Keyless scrape body.

Untrusted remote error text containing "is not set; operation not permitted"
must remain [target, exit 65] and never hijack classify_exit into Environment:

  $ out=$(FIRECRAWL_API_KEY="fc-test-secret" SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" swq fetch "https://firecrawl.example/scrape-hijack" \
  >   --adapter ../adapters/firecrawl-fetch --out-dir "$PWD/fc-hijack-out")
  [1]
  $ printf '%s\n' "$out" | jq -c '{ok, code: .error.code, is_target_65: (.error.message | contains("[target, exit 65]"))}'
  {"ok":false,"code":"FETCH_ADAPTER_FAILED","is_target_65":true}

firecrawl-fetch error paths (metadata statusCode >= 400, success: false with
redaction, missing key on default/empty/normalized cloud endpoint, malformed
endpoints, redirect refusal, non-JSON, oversized, mq failure, HTTP 500):

  $ mkdir -p fc-err-404 fc-err-fail fc-err-500 fc-err-mq
  $ FIRECRAWL_API_KEY="fc-test-secret" SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/firecrawl-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://firecrawl.example/status-404","output_directory":"fc-err-404"}
  > EOF
  Firecrawl scrape target returned HTTP 404
  [65]
  $ test ! -e fc-err-404/manifest.json

  $ FIRECRAWL_API_KEY="fc-test-secret" SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/firecrawl-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://firecrawl.example/scrape-fail","output_directory":"fc-err-fail"}
  > EOF
  Firecrawl scrape failed: Blocked target for [redacted]
  [65]
  $ test ! -e fc-err-fail/manifest.json

  $ env -u FIRECRAWL_API_KEY SANDWALK_FIRECRAWL_ENDPOINT="" \
  > ../adapters/firecrawl-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://firecrawl.example/raw","output_directory":"fc-nokey"}
  > EOF
  FIRECRAWL_API_KEY is not set; get an API key at https://www.firecrawl.dev or set SANDWALK_FIRECRAWL_ENDPOINT for a self-hosted instance
  [64]

  $ env -u FIRECRAWL_API_KEY SANDWALK_FIRECRAWL_ENDPOINT="https://API.FIRECRAWL.DEV:443" \
  > ../adapters/firecrawl-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://firecrawl.example/raw","output_directory":"fc-cloudcase"}
  > EOF
  FIRECRAWL_API_KEY is not set; get an API key at https://www.firecrawl.dev or set SANDWALK_FIRECRAWL_ENDPOINT for a self-hosted instance
  [64]

  $ for bad_ep in "http://127.0.0.1:$PORT/v2" "https://user:pass@example.com" "https://example.com:99999" 'https://example.com\bad'; do
  >   SANDWALK_FIRECRAWL_ENDPOINT="$bad_ep" ../adapters/firecrawl-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://firecrawl.example/raw","output_directory":"fc-badep"}
  > EOF
  >   echo "exit=$?"
  > done
  Firecrawl endpoint must be an HTTP(S) origin
  exit=64
  Firecrawl endpoint must be an HTTP(S) origin
  exit=64
  Firecrawl endpoint must be an HTTP(S) origin
  exit=64
  Firecrawl endpoint must be an HTTP(S) origin
  exit=64

  $ FIRECRAWL_API_KEY="fc-test-secret" SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/firecrawl-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://firecrawl.example/redirect","output_directory":"fc-redir"}
  > EOF
  Firecrawl Scrape API request failed with HTTP 302
  [69]

  $ FIRECRAWL_API_KEY="fc-test-secret" SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/firecrawl-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://firecrawl.example/non-json","output_directory":"fc-nonjson"}
  > EOF
  invalid Firecrawl Scrape API JSON response
  [69]

  $ FIRECRAWL_API_KEY="fc-test-secret" SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/firecrawl-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://firecrawl.example/oversized","output_directory":"fc-oversized"}
  > EOF
  Firecrawl Scrape API response exceeds 10 MiB
  [69]

  $ FIRECRAWL_API_KEY="fc-test-secret" SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > MQ_FORCE_FAILURE=1 PATH="$TEST_PATH" ../adapters/firecrawl-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://firecrawl.example/raw","output_directory":"fc-err-mq"}
  > EOF
  Firecrawl scrape document failed mq queryability check
  [65]
  $ test ! -e fc-err-mq/manifest.json

  $ FIRECRAWL_API_KEY="fc-test-secret" SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/firecrawl-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://firecrawl.example/http-500","output_directory":"fc-err-500"}
  > EOF
  Firecrawl Scrape API request failed with HTTP 500
  [69]

2. firecrawl-search: v2 grouped data.web via swq search, list data + keyless
self-hosted endpoint, boundary redaction, redirect refusal, and errors.

  $ FIRECRAWL_API_KEY="fc-test-secret" SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > swq search "firecrawl v2" --limit 5 --adapter ../adapters/firecrawl-search | \
  > jq -c '{
  >   ok,
  >   name: .result.adapter.name,
  >   has_key: (. | tostring | contains("fc-test-secret")),
  >   count: .result.count,
  >   first_url: .result.results[0].url,
  >   first_title_ok: (.result.results[0].title | utf8bytelength <= 500),
  >   first_snippet: .result.results[0].snippet,
  >   second_snippet: .result.results[1].snippet
  > }'
  {"ok":true,"name":"firecrawl","has_key":false,"count":2,"first_url":"https://firecrawl.example/v2-highlights","first_title_ok":true,"first_snippet":"Highlight one line Highlight two","second_snippet":"Description fallback text."}

firecrawl-search keyless self-hosted list data shape + markdown snippet fallback:

  $ env -u FIRECRAWL_API_KEY SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > swq search "list-keyless" --limit 5 --adapter ../adapters/firecrawl-search | \
  > jq -c '{ok, count: .result.count, hit: .result.results[0]}'
  {"ok":true,"count":1,"hit":{"rank":1,"url":"https://selfhost.example/doc","title":"Self Hosted List Item","snippet":"## Heading Markdown fallback snippet."}}

firecrawl-search boundary redaction (API key straddling 200-byte cutoff leaks zero prefix):

  $ err_fc=$(printf '%s' '{"protocol":"sandwalk.search.v1","query":"boundary-redact","limit":2}' | \
  > FIRECRAWL_API_KEY="fc-test-secret" SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > ../adapters/firecrawl-search 2>&1)
  [69]
  $ printf '%s\n' "$err_fc" | grep -q 'fc-test'
  [1]
  $ printf '%s\n' "$err_fc" | grep -q '\[red'

firecrawl-search errors (missing key on cloud/normalized cloud, invalid endpoint,
redirect refusal, success: false, HTTP 429):

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"test","limit":2}' | \
  > env -u FIRECRAWL_API_KEY SANDWALK_FIRECRAWL_ENDPOINT="https://API.FIRECRAWL.DEV:443" \
  > ../adapters/firecrawl-search 2>&1
  FIRECRAWL_API_KEY is not set; get an API key at https://www.firecrawl.dev or set SANDWALK_FIRECRAWL_ENDPOINT for a self-hosted instance
  [64]

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"test","limit":2}' | \
  > SANDWALK_FIRECRAWL_ENDPOINT="ftp://bad.example" ../adapters/firecrawl-search 2>&1
  Firecrawl endpoint must be an HTTP(S) origin
  [64]

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"redirect","limit":2}' | \
  > FIRECRAWL_API_KEY="fc-test-secret" SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > ../adapters/firecrawl-search 2>&1
  Firecrawl API request failed with HTTP 302
  [69]

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"search-fail","limit":2}' | \
  > FIRECRAWL_API_KEY="fc-test-secret" SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > ../adapters/firecrawl-search 2>&1
  Firecrawl search failed: upstream failure
  [69]

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"http-429","limit":2}' | \
  > FIRECRAWL_API_KEY="fc-test-secret" SANDWALK_FIRECRAWL_ENDPOINT="$ORIGIN" \
  > ../adapters/firecrawl-search 2>&1
  Firecrawl API request failed with HTTP 429
  [69]

3. jina-fetch: anonymous (no JINA_API_KEY) and authenticated (JINA_API_KEY set)
via swq fetch, fragment preservation, recursive redaction, and consistent
HTTP/envelope exit-code classification.

  $ out=$(env -u JINA_API_KEY SANDWALK_JINA_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" swq fetch "https://jina.example/anon" \
  >   --adapter ../adapters/jina-fetch --out-dir "$PWD/jina-fetch-anon")
  $ printf '%s\n' "$out" | jq -c '{ok, final_url: .result.final_url, media_type: .result.document_media_type}'
  {"ok":true,"final_url":"https://jina.example/anon","media_type":"text/markdown"}
  $ jq -r '[.adapter.name, .adapter.authenticated, .artifacts.document, .artifacts.original, .queryability_check.ok] | @tsv' \
  >   "$PWD/jina-fetch-anon/manifest.json"
  jina-reader	false	document.md	original.json	true
  $ cat "$PWD/jina-fetch-anon/document.md"
  # Anonymous Jina Article
  
  Fetched anonymously via Jina Reader.
  
  Second paragraph.

jina-fetch authenticated + canonical final_url + existing heading preservation:

  $ out=$(JINA_API_KEY="jina-test-secret" SANDWALK_JINA_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" swq fetch "https://jina.example/headed" \
  >   --adapter ../adapters/jina-fetch --out-dir "$PWD/jina-fetch-auth")
  $ printf '%s\n' "$out" | jq -c '{ok, final_url: .result.final_url}'
  {"ok":true,"final_url":"https://jina.example/canonical"}
  $ jq -r '[.adapter.name, .adapter.authenticated] | @tsv' "$PWD/jina-fetch-auth/manifest.json"
  jina-reader	true
  $ cat "$PWD/jina-fetch-auth/document.md"
  # Existing Jina Heading
  
  Authenticated reader body.
  $ grep -q 'jina-test-secret' "$PWD/jina-fetch-auth/original.json" "$PWD/jina-fetch-auth/manifest.json"
  [1]

jina-fetch preserves # fragments as %23 on the wire and redacts echoed keys in original.json:

  $ out=$(env -u JINA_API_KEY SANDWALK_JINA_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" swq fetch "https://jina.example/frag#section-2" \
  >   --adapter ../adapters/jina-fetch --out-dir "$PWD/jina-fetch-frag")
  $ cat "$PWD/jina-fetch-frag/document.md"
  # Fragment Preserved
  
  Wire path was https://jina.example/frag%23section-2.

  $ out=$(JINA_API_KEY="jina-test-secret" SANDWALK_JINA_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" swq fetch "https://jina.example/echo-key" \
  >   --adapter ../adapters/jina-fetch --out-dir "$PWD/jina-fetch-echo")
  $ jq -r '.debug.echoed' "$PWD/jina-fetch-echo/original.json"
  token=[redacted]
  $ grep -q 'jina-test-secret' "$PWD/jina-fetch-echo/original.json" "$PWD/jina-fetch-echo/manifest.json"
  [1]

jina-fetch consistent exit codes across HTTP errors (422/451 -> 65, 429/302 -> 69)
and HTTP 200 envelopes (403/42200 -> 65, 401/42900/500 -> 69):

  $ mkdir -p jina-err-status jina-err-code jina-err-429 jina-err-422 jina-err-451 jina-err-env401 jina-err-env429 jina-err-env500
  $ env -u JINA_API_KEY SANDWALK_JINA_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/jina-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://jina.example/http-422","output_directory":"jina-err-422"}
  > EOF
  Jina Reader API request failed with HTTP 422: Unprocessable target
  [65]
  $ test ! -e jina-err-422/manifest.json

  $ env -u JINA_API_KEY SANDWALK_JINA_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/jina-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://jina.example/http-451","output_directory":"jina-err-451"}
  > EOF
  Jina Reader API request failed with HTTP 451: Unavailable for legal reasons
  [65]

  $ env -u JINA_API_KEY SANDWALK_JINA_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/jina-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://jina.example/envelope-error","output_directory":"jina-err-status"}
  > EOF
  Jina Reader failed with status 42200: Target blocked by upstream
  [65]
  $ test ! -e jina-err-status/manifest.json

  $ env -u JINA_API_KEY SANDWALK_JINA_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/jina-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://jina.example/code-403","output_directory":"jina-err-code"}
  > EOF
  Jina Reader failed with HTTP 403: Forbidden page
  [65]

  $ env -u JINA_API_KEY SANDWALK_JINA_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/jina-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://jina.example/envelope-401","output_directory":"jina-err-env401"}
  > EOF
  Jina Reader failed with HTTP 401: Invalid API key
  [69]

  $ env -u JINA_API_KEY SANDWALK_JINA_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/jina-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://jina.example/envelope-429","output_directory":"jina-err-env429"}
  > EOF
  Jina Reader failed with status 42900: Quota exceeded
  [69]

  $ env -u JINA_API_KEY SANDWALK_JINA_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/jina-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://jina.example/envelope-500","output_directory":"jina-err-env500"}
  > EOF
  Jina Reader failed with HTTP 500: Internal error
  [69]

  $ env -u JINA_API_KEY SANDWALK_JINA_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/jina-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://jina.example/http-429","output_directory":"jina-err-429"}
  > EOF
  Jina Reader API request failed with HTTP 429: Rate limit
  [69]

  $ JINA_API_KEY="jina-test-secret" SANDWALK_JINA_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/jina-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://jina.example/redirect","output_directory":"jina-redir"}
  > EOF
  Jina Reader API request failed with HTTP 302
  [69]

Empty SANDWALK_JINA_ENDPOINT falls back to default (passes origin check and
reaches URL validation); bad URL and bad endpoint exit 64:

  $ env -u JINA_API_KEY SANDWALK_JINA_ENDPOINT="" \
  > ../adapters/jina-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://jina.example/bad url","output_directory":"jina-badurl"}
  > EOF
  fetch URL must use HTTP or HTTPS without whitespace or control characters
  [64]

  $ SANDWALK_JINA_ENDPOINT="https://r.jina.ai/extra" \
  > ../adapters/jina-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://jina.example/anon","output_directory":"jina-badep"}
  > EOF
  Jina endpoint must be an HTTP(S) origin
  [64]

4. kagi-search: Bot auth header, t==0 filtering (skips t==1 related searches
and bool False), limit enforcement, error array & boundary redaction, non-JSON,
oversized, redirect refusal, missing key, HTTP 500.

  $ KAGI_API_KEY="kagi-test-secret" SANDWALK_KAGI_ENDPOINT="$ORIGIN" \
  > swq search "typed research" --limit 2 --adapter ../adapters/kagi-search | \
  > jq -c '{
  >   ok,
  >   name: .result.adapter.name,
  >   has_key: (. | tostring | contains("kagi-test-secret")),
  >   count: .result.count,
  >   urls: [.result.results[].url],
  >   first_title_ok: (.result.results[0].title | utf8bytelength <= 500),
  >   first_snippet: .result.results[0].snippet
  > }'
  {"ok":true,"name":"kagi","has_key":false,"count":2,"urls":["https://kagi.example/first","https://kagi.example/second"],"first_title_ok":true,"first_snippet":"Primary kagi snippet."}

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"api-error","limit":2}' | \
  > KAGI_API_KEY="kagi-test-secret" SANDWALK_KAGI_ENDPOINT="$ORIGIN" \
  > ../adapters/kagi-search 2>&1
  Kagi API error: code 101: Insufficient credit for [redacted]
  [69]

kagi-search boundary redaction (API key straddling 120-byte cutoff leaks zero prefix):

  $ err_kagi=$(printf '%s' '{"protocol":"sandwalk.search.v1","query":"boundary-redact","limit":2}' | \
  > KAGI_API_KEY="kagi-test-secret" SANDWALK_KAGI_ENDPOINT="$ORIGIN" \
  > ../adapters/kagi-search 2>&1)
  [69]
  $ printf '%s\n' "$err_kagi" | grep -q 'kagi-test'
  [1]
  $ printf '%s\n' "$err_kagi" | grep -q '\[red'

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"redirect","limit":2}' | \
  > KAGI_API_KEY="kagi-test-secret" SANDWALK_KAGI_ENDPOINT="$ORIGIN" \
  > ../adapters/kagi-search 2>&1
  Kagi API request failed with HTTP 302
  [69]

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"non-json","limit":2}' | \
  > KAGI_API_KEY="kagi-test-secret" SANDWALK_KAGI_ENDPOINT="$ORIGIN" \
  > ../adapters/kagi-search 2>&1
  invalid Kagi API JSON response
  [69]

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"oversized","limit":2}' | \
  > KAGI_API_KEY="kagi-test-secret" SANDWALK_KAGI_ENDPOINT="$ORIGIN" \
  > ../adapters/kagi-search 2>&1
  Kagi API response exceeds 1 MiB
  [69]

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"test","limit":2}' | \
  > env -u KAGI_API_KEY ../adapters/kagi-search 2>&1
  KAGI_API_KEY is not set; create an API token at https://kagi.com/settings?p=api
  [64]

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"test","limit":2}' | \
  > KAGI_API_KEY="kagi-test-secret" SANDWALK_KAGI_ENDPOINT="https://kagi.com/api" \
  > ../adapters/kagi-search 2>&1
  Kagi endpoint must be an HTTP(S) origin
  [64]

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"http-500","limit":2}' | \
  > KAGI_API_KEY="kagi-test-secret" SANDWALK_KAGI_ENDPOINT="$ORIGIN" \
  > ../adapters/kagi-search 2>&1
  Kagi API request failed with HTTP 500
  [69]

5. tavily-fetch: basic depth (empty env default + heading fallback stripping
URL userinfo), advanced depth, recursive original.json redaction, invalid shape
exit 69, failed_results redaction, redirect refusal, invalid depth exit 64.

  $ out=$(TAVILY_API_KEY="tavily-extract-secret" SANDWALK_TAVILY_ENDPOINT="$ORIGIN" \
  > SANDWALK_TAVILY_EXTRACT_DEPTH="" PATH="$TEST_PATH" \
  > swq fetch "https://alice:topsecret@tavily.example:8443/article" \
  >   --adapter ../adapters/tavily-fetch --out-dir "$PWD/tavily-fetch-basic")
  $ printf '%s\n' "$out" | jq -c '{ok, media_type: .result.document_media_type}'
  {"ok":true,"media_type":"text/markdown"}
  $ jq -r '[.adapter.name, .adapter.extract_depth, .artifacts.document, .artifacts.original, .queryability_check.ok] | @tsv' \
  >   "$PWD/tavily-fetch-basic/manifest.json"
  tavily-extract	basic	document.md	original.json	true
  $ cat "$PWD/tavily-fetch-basic/document.md"
  # tavily.example:8443/article
  
  Headingless raw content with depth=basic.
  
  Second paragraph.
  $ grep -q 'topsecret' "$PWD/tavily-fetch-basic/document.md"
  [1]
  $ grep -q 'tavily-extract-secret' "$PWD/tavily-fetch-basic/original.json" "$PWD/tavily-fetch-basic/manifest.json"
  [1]

tavily-fetch advanced depth preserves existing heading and redacts echoed keys:

  $ out=$(TAVILY_API_KEY="tavily-extract-secret" SANDWALK_TAVILY_ENDPOINT="$ORIGIN" \
  > SANDWALK_TAVILY_EXTRACT_DEPTH="advanced" PATH="$TEST_PATH" \
  > swq fetch "https://tavily.example/advanced" \
  >   --adapter ../adapters/tavily-fetch --out-dir "$PWD/tavily-fetch-adv")
  $ printf '%s\n' "$out" | jq -c '{ok, final_url: .result.final_url}'
  {"ok":true,"final_url":"https://tavily.example/advanced"}
  $ jq -r '[.adapter.name, .adapter.extract_depth] | @tsv' "$PWD/tavily-fetch-adv/manifest.json"
  tavily-extract	advanced
  $ cat "$PWD/tavily-fetch-adv/document.md"
  # Tavily Advanced Doc
  
  Extracted with depth=advanced.

  $ out=$(TAVILY_API_KEY="tavily-extract-secret" SANDWALK_TAVILY_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" swq fetch "https://tavily.example/echo-key" \
  >   --adapter ../adapters/tavily-fetch --out-dir "$PWD/tavily-fetch-echo")
  $ jq -r '.debug.key' "$PWD/tavily-fetch-echo/original.json"
  [redacted]
  $ grep -q 'tavily-extract-secret' "$PWD/tavily-fetch-echo/original.json" "$PWD/tavily-fetch-echo/manifest.json"
  [1]

tavily-fetch errors (invalid response shape exit 69, failed_results redaction,
redirect refusal, invalid depth, missing key, invalid endpoint, HTTP 429):

  $ mkdir -p tavily-err-fail tavily-err-429 tavily-err-shape
  $ TAVILY_API_KEY="tavily-extract-secret" SANDWALK_TAVILY_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/tavily-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://tavily.example/bad-shape","output_directory":"tavily-err-shape"}
  > EOF
  invalid Tavily Extract API response shape
  [69]
  $ test ! -e tavily-err-shape/manifest.json

  $ TAVILY_API_KEY="tavily-extract-secret" SANDWALK_TAVILY_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/tavily-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://tavily.example/extract-fail","output_directory":"tavily-err-fail"}
  > EOF
  Tavily Extract failed for target URL: Blocked by robots for [redacted]
  [65]
  $ test ! -e tavily-err-fail/manifest.json

  $ TAVILY_API_KEY="tavily-extract-secret" SANDWALK_TAVILY_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/tavily-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://tavily.example/redirect","output_directory":"tavily-redir"}
  > EOF
  Tavily Extract API request failed with HTTP 302
  [69]

  $ TAVILY_API_KEY="tavily-extract-secret" SANDWALK_TAVILY_EXTRACT_DEPTH="deep" \
  > ../adapters/tavily-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://tavily.example/article","output_directory":"tavily-baddepth"}
  > EOF
  invalid SANDWALK_TAVILY_EXTRACT_DEPTH: expected one of basic, advanced
  [64]

  $ env -u TAVILY_API_KEY ../adapters/tavily-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://tavily.example/article","output_directory":"tavily-nokey"}
  > EOF
  TAVILY_API_KEY is not set; get a free key at https://app.tavily.com/home
  [64]

  $ TAVILY_API_KEY="tavily-extract-secret" SANDWALK_TAVILY_ENDPOINT="https://api.tavily.com/extract" \
  > ../adapters/tavily-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://tavily.example/article","output_directory":"tavily-badep"}
  > EOF
  Tavily endpoint must be an HTTP(S) origin
  [64]

  $ TAVILY_API_KEY="tavily-extract-secret" SANDWALK_TAVILY_ENDPOINT="$ORIGIN" \
  > PATH="$TEST_PATH" ../adapters/tavily-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://tavily.example/http-429","output_directory":"tavily-err-429"}
  > EOF
  Tavily Extract API request failed with HTTP 429
  [69]

Verify none of the 5 adapters followed any redirect or leaked Authorization:

  $ test ! -e redirect.log

  $ kill "$SERVER_PID" 2>/dev/null || true
