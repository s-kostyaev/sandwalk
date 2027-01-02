Verify anti-block web-fetch behavior (429/404/410 non-escalation, per-host
cooldown, pacing, JS-shell hint with PDF exemption), Brave Search adapter,
Exa Contents fetch adapter, and SearXNG client-side pacing using local stub
HTTP servers (zero live internet calls).

Set up a local bin directory that uses real system curl alongside fake
ixprobe, pandoc, mq, and docling normalizer helpers so web-fetch exercises
real HTTP response status lines and headers.

  $ mkdir -p local-bin
  $ for tool in sandwalk-fetch-curl-pandoc sandwalk-fetch-ixprobe sandwalk-fetch-web ixprobe pandoc mq sandwalk-docling-normalize; do
  >   ln -s "$PWD/fakes/$tool" "local-bin/$tool"
  > done
  $ REAL_PATH="$PWD/local-bin:$PATH"

Start a local stub HTTP server handling web-fetch scenarios, Brave Search API,
and Exa Contents API.

  $ cat > stub_server.py <<'EOF'
  > import datetime
  > import email.utils
  > import http.server
  > import json
  > import sys
  > import urllib.parse
  > 
  > PORT_FILE = sys.argv[1]
  > LOG_FILE = sys.argv[2]
  > 
  > def log_hit(method, path):
  >     with open(LOG_FILE, "a", encoding="utf-8") as fh:
  >         fh.write(f"{method} {path}\n")
  > 
  > class Handler(http.server.BaseHTTPRequestHandler):
  >     def log_message(self, format, *args):
  >         pass
  > 
  >     def send_bytes(self, code, content_type, body, extra_headers=None):
  >         self.send_response(code)
  >         self.send_header("Content-Type", content_type)
  >         self.send_header("Content-Length", str(len(body)))
  >         if extra_headers:
  >             for k, v in extra_headers.items():
  >                 self.send_header(k, v)
  >         self.end_headers()
  >         self.wfile.write(body)
  > 
  >     def do_GET(self):
  >         log_hit("GET", self.path)
  >         parsed = urllib.parse.urlsplit(self.path)
  >         path = parsed.path
  >         qs = urllib.parse.parse_qs(parsed.query)
  > 
  >         if path == "/rate-limited":
  >             self.send_bytes(429, "text/plain", b"Too Many Requests", {"Retry-After": "45"})
  >             return
  >         if path == "/rate-limited-date":
  >             future = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(seconds=40)
  >             hdr = email.utils.format_datetime(future, usegmt=True)
  >             self.send_bytes(429, "text/plain", b"Too Many Requests", {"Retry-After": hdr})
  >             return
  >         if path == "/rate-limited-untrusted":
  >             self.send_bytes(429, "text/plain", b"Too Many Requests", {"Retry-After": "stale is not set"})
  >             return
  >         if path == "/redir-429":
  >             self.send_bytes(301, "text/plain", b"Moved", {"Location": "/rate-limited"})
  >             return
  >         if path == "/redir-404":
  >             self.send_bytes(301, "text/plain", b"Moved", {"Location": "/not-found"})
  >             return
  >         if path == "/not-found":
  >             self.send_bytes(404, "text/html", b"<h1>Not Found</h1>")
  >             return
  >         if path == "/gone":
  >             self.send_bytes(410, "text/html", b"<h1>Gone</h1>")
  >             return
  >         if path == "/forbidden":
  >             self.send_bytes(403, "text/html", b"<h1>Forbidden</h1>")
  >             return
  >         if path == "/static":
  >             self.send_bytes(200, "text/html", b"<!doctype html><html><body><h1>Static</h1><p>Hello world.</p></body></html>")
  >             return
  >         if path in ("/spa-one", "/spa-two"):
  >             self.send_bytes(200, "text/html", b'<!doctype html><html><body><div id="root"></div><script src="/app.js"></script></body></html>')
  >             return
  >         if path == "/doc.pdf":
  >             self.send_bytes(200, "application/pdf", b"%PDF-1.7 stub pdf document\n")
  >             return
  > 
  >         if path == "/res/v1/web/search":
  >             if self.headers.get("X-Subscription-Token") != "brave-test-key":
  >                 self.send_bytes(401, "application/json", b'{"error":"unauthorized"}')
  >                 return
  >             q = qs.get("q", [""])[0]
  >             count = qs.get("count", [""])[0]
  >             if q == "http-error":
  >                 self.send_bytes(429, "application/json", b'{"error":"rate limited"}')
  >                 return
  >             if q == "check-count":
  >                 if int(count) > 20:
  >                     self.send_bytes(422, "application/json", b'{"error":"count too large"}')
  >                     return
  >                 payload = {
  >                     "web": {
  >                         "results": [
  >                             {
  >                                 "url": "https://brave.example/count-ok",
  >                                 "title": "Count Capped",
  >                                 "description": f"count={count}",
  >                             }
  >                         ]
  >                     }
  >                 }
  >                 self.send_bytes(200, "application/json", json.dumps(payload).encode("utf-8"))
  >                 return
  >             payload = {
  >                 "web": {
  >                     "results": [
  >                         {
  >                             "url": "https://brave.example/web-doc",
  >                             "title": "Brave " + ("Ж" * 300),
  >                             "description": "Primary description\nwith newline.",
  >                             "extra_snippets": ["Extra snippet one", "Extra snippet two"],
  >                         },
  >                         {
  >                             "url": "ftp://ignored.example/bad",
  >                             "title": "Ignored",
  >                             "description": "Skip me",
  >                         },
  >                     ]
  >                 }
  >             }
  >             self.send_bytes(200, "application/json", json.dumps(payload, ensure_ascii=False).encode("utf-8"))
  >             return
  > 
  >         if path == "/res/v1/llm/context":
  >             if self.headers.get("X-Subscription-Token") != "brave-test-key":
  >                 self.send_bytes(401, "application/json", b'{"error":"unauthorized"}')
  >                 return
  >             payload = {
  >                 "grounding": {
  >                     "generic": [
  >                         {
  >                             "url": "https://brave.example/llm-doc",
  >                             "title": "Brave LLM Context",
  >                             "snippets": ["First grounding chunk.", "Second grounding chunk."],
  >                         }
  >                     ]
  >                 }
  >             }
  >             self.send_bytes(200, "application/json", json.dumps(payload, ensure_ascii=False).encode("utf-8"))
  >             return
  > 
  >         self.send_bytes(404, "text/plain", b"unknown path")
  > 
  >     def do_POST(self):
  >         log_hit("POST", self.path)
  >         length = int(self.headers.get("Content-Length", "0"))
  >         body = json.loads(self.rfile.read(length).decode("utf-8"))
  >         if self.path != "/contents":
  >             self.send_bytes(404, "application/json", b'{"error":"not found"}')
  >             return
  >         if self.headers.get("x-api-key") != "exa-contents-secret":
  >             self.send_bytes(401, "application/json", b'{"error":"unauthorized"}')
  >             return
  >         target = (body.get("urls") or [""])[0]
  >         if target.endswith("/http-error"):
  >             self.send_bytes(429, "application/json", b'{"error":"rate limited"}')
  >             return
  >         if target.endswith("/crawl-error"):
  >             payload = {
  >                 "results": [],
  >                 "statuses": [
  >                     {
  >                         "id": target,
  >                         "status": "error",
  >                         "error": {"tag": "CRAWL_NOT_FOUND", "httpStatusCode": 404},
  >                     }
  >                 ],
  >             }
  >             self.send_bytes(200, "application/json", json.dumps(payload).encode("utf-8"))
  >             return
  >         if target.endswith("/empty"):
  >             payload = {
  >                 "results": [{"url": target, "title": "Empty", "text": "   \n"}],
  >                 "statuses": [{"id": target, "status": "success"}],
  >             }
  >             self.send_bytes(200, "application/json", json.dumps(payload).encode("utf-8"))
  >             return
  >         if target.endswith("/headed"):
  >             payload = {
  >                 "results": [
  >                     {
  >                         "url": target,
  >                         "title": "Ignored Duplicate Title",
  >                         "text": "# Existing Heading\n\nAlready has a heading.\n",
  >                     }
  >                 ],
  >                 "statuses": [{"id": target, "status": "success"}],
  >             }
  >             self.send_bytes(200, "application/json", json.dumps(payload).encode("utf-8"))
  >             return
  >         payload = {
  >             "results": [
  >                 {
  >                     "url": target,
  >                     "title": "Exa Fetched Article",
  >                     "text": f"Livecrawl mode was {body.get('livecrawl')}.\n\nSecond paragraph.",
  >                 }
  >             ],
  >             "statuses": [{"id": target, "status": "success"}],
  >         }
  >         self.send_bytes(200, "application/json", json.dumps(payload).encode("utf-8"))
  > 
  > server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
  > with open(PORT_FILE, "w", encoding="utf-8") as fh:
  >     fh.write(str(server.server_port))
  > server.serve_forever()
  > EOF

  $ python3 stub_server.py stub.port stub.log &
  $ SERVER_PID=$!
  $ trap 'kill "$SERVER_PID" 2>/dev/null || true' EXIT
  $ i=0
  $ while [ ! -s stub.port ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  $ PORT=$(cat stub.port)
  $ ORIGIN="http://127.0.0.1:$PORT"

1. web-fetch: HTTP 429 (with Retry-After) does NOT escalate to ixprobe, records
host cooldown, and blocks an immediate second attempt without hitting the server.

  $ mkdir -p out-429-1 out-429-2
  $ SANDWALK_HOST_STATE_DIR="$PWD/hs-429" SANDWALK_HOST_MIN_INTERVAL_MS=0 \
  > IXPROBE_TEST_LOG="$PWD/ixprobe-429.log" PATH="$REAL_PATH" \
  > ../adapters/web-fetch >/dev/null <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"$ORIGIN/rate-limited","output_directory":"out-429-1"}
  > EOF
  HTTP 429 Too Many Requests from 127.0.0.1 (Retry-After: 45; host cooldown 45s)
  [75]
  $ test ! -e "$PWD/ixprobe-429.log"
  $ grep -c 'GET /rate-limited' stub.log
  1

Immediate second attempt to the same host fails fast during cooldown without
contacting the server:

  $ err_cd=$(SANDWALK_HOST_STATE_DIR="$PWD/hs-429" SANDWALK_HOST_MIN_INTERVAL_MS=0 \
  > IXPROBE_TEST_LOG="$PWD/ixprobe-429.log" PATH="$REAL_PATH" \
  > ../adapters/web-fetch 2>&1 >/dev/null <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"$ORIGIN/static","output_directory":"out-429-2"}
  > EOF
  > )
  [75]
  $ printf '%s\n' "$err_cd" | sed -E 's/[0-9]+s remaining/Ns remaining/'
  HTTP 429 host cooldown active for 127.0.0.1 (Ns remaining)
  $ test ! -e "$PWD/ixprobe-429.log"
  $ grep -c 'GET /static' stub.log
  0
  [1]

Through swq fetch, HTTP 429 cooldown maps to the target error domain (exit 75):

  $ out=$(SANDWALK_HOST_STATE_DIR="$PWD/hs-429" SANDWALK_HOST_MIN_INTERVAL_MS=0 \
  > PATH="$REAL_PATH" swq fetch "$ORIGIN/static" --out-dir "$PWD/swq-429-out")
  [1]
  $ printf '%s\n' "$out" | jq -c '{ok, code: .error.code, is_target_75: (.error.message | contains("[target, exit 75]"))}'
  {"ok":false,"code":"FETCH_ADAPTER_FAILED","is_target_75":true}

HTTP-date Retry-After, untrusted Retry-After sanitization, and 301->429/404
redirects are handled without escalating to ixprobe:

  $ mkdir -p out-429-date out-429-untrusted out-redir-429 out-redir-404
  $ err_date=$(SANDWALK_HOST_STATE_DIR="$PWD/hs-429-date" SANDWALK_HOST_MIN_INTERVAL_MS=0 \
  > IXPROBE_TEST_LOG="$PWD/ixprobe-date.log" PATH="$REAL_PATH" \
  > ../adapters/web-fetch 2>&1 >/dev/null <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"$ORIGIN/rate-limited-date","output_directory":"out-429-date"}
  > EOF
  > )
  [75]
  $ printf '%s\n' "$err_date" | sed -E 's/Retry-After: [^;]+;/Retry-After: HTTP_DATE;/; s/host cooldown [0-9]+s/host cooldown Ns/'
  HTTP 429 Too Many Requests from 127.0.0.1 (Retry-After: HTTP_DATE; host cooldown Ns)
  $ test ! -e "$PWD/ixprobe-date.log"

  $ SANDWALK_HOST_STATE_DIR="$PWD/hs-429-untrusted" SANDWALK_HOST_MIN_INTERVAL_MS=0 \
  > IXPROBE_TEST_LOG="$PWD/ixprobe-untrusted.log" PATH="$REAL_PATH" \
  > ../adapters/web-fetch 2>&1 >/dev/null <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"$ORIGIN/rate-limited-untrusted","output_directory":"out-429-untrusted"}
  > EOF
  HTTP 429 Too Many Requests from 127.0.0.1 (host cooldown 30s)
  [75]
  $ test ! -e "$PWD/ixprobe-untrusted.log"

  $ SANDWALK_HOST_STATE_DIR="$PWD/hs-redir-429" SANDWALK_HOST_MIN_INTERVAL_MS=0 \
  > IXPROBE_TEST_LOG="$PWD/ixprobe-redir-429.log" PATH="$REAL_PATH" \
  > ../adapters/web-fetch 2>&1 >/dev/null <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"$ORIGIN/redir-429","output_directory":"out-redir-429"}
  > EOF
  HTTP 429 Too Many Requests from 127.0.0.1 (Retry-After: 45; host cooldown 45s)
  [75]
  $ test ! -e "$PWD/ixprobe-redir-429.log"

  $ SANDWALK_HOST_STATE_DIR="$PWD/hs-redir-404" SANDWALK_HOST_MIN_INTERVAL_MS=0 \
  > IXPROBE_TEST_LOG="$PWD/ixprobe-redir-404.log" PATH="$REAL_PATH" \
  > ../adapters/web-fetch >/dev/null 2>err-redir-404.txt <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"$ORIGIN/redir-404","output_directory":"out-redir-404"}
  > EOF
  [65]
  $ grep -q '404' err-redir-404.txt
  $ test ! -e "$PWD/ixprobe-redir-404.log"

Backward wall-clock jump (future last_request_at / cooldown_until) does not
hang or permanently lock out a host:

  $ mkdir -p "$PWD/hs-clock" out-clock
  $ python3 - "$PWD/hs-clock" <<'PY'
  > import hashlib, json, os, sys, time
  > h = hashlib.sha256(b"127.0.0.1").hexdigest()
  > path = os.path.join(sys.argv[1], f"{h}.json")
  > with open(path, "w", encoding="utf-8") as fh:
  >     json.dump({"host": "127.0.0.1", "last_request_at": time.time() + 7200, "cooldown_until": time.time() + 7200}, fh)
  > PY
  $ SANDWALK_HOST_STATE_DIR="$PWD/hs-clock" SANDWALK_HOST_MIN_INTERVAL_MS=500 \
  > SANDWALK_HOST_COOLDOWN_MAX_SECONDS=120 PATH="$REAL_PATH" \
  > ../adapters/web-fetch <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"$ORIGIN/static","output_directory":"out-clock"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"out-clock/manifest.json"}

2. web-fetch: HTTP 404 and 410 do NOT escalate to ixprobe (exit 65 target);
HTTP 403 still falls back to ixprobe.

  $ mkdir -p out-404 out-410 out-403
  $ SANDWALK_HOST_STATE_DIR="$PWD/hs-status" SANDWALK_HOST_MIN_INTERVAL_MS=0 \
  > IXPROBE_TEST_LOG="$PWD/ixprobe-404.log" PATH="$REAL_PATH" \
  > ../adapters/web-fetch >/dev/null 2>err-404.txt <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"$ORIGIN/not-found","output_directory":"out-404"}
  > EOF
  [65]
  $ grep -q '404' err-404.txt
  $ test ! -e "$PWD/ixprobe-404.log"

  $ SANDWALK_HOST_STATE_DIR="$PWD/hs-status" SANDWALK_HOST_MIN_INTERVAL_MS=0 \
  > IXPROBE_TEST_LOG="$PWD/ixprobe-410.log" PATH="$REAL_PATH" \
  > ../adapters/web-fetch >/dev/null 2>err-410.txt <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"$ORIGIN/gone","output_directory":"out-410"}
  > EOF
  [65]
  $ grep -q '410' err-410.txt
  $ test ! -e "$PWD/ixprobe-410.log"

  $ SANDWALK_HOST_STATE_DIR="$PWD/hs-status" SANDWALK_HOST_MIN_INTERVAL_MS=0 \
  > IXPROBE_TEST_LOG="$PWD/ixprobe-403.log" PATH="$REAL_PATH" \
  > ../adapters/web-fetch <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"$ORIGIN/forbidden","output_directory":"out-403"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"out-403/manifest.json"}
  $ jq -r '[.adapter.name, .fallback.reason, .fallback.attempts] | @tsv' out-403/manifest.json
  ixprobe	primary-adapter-failed	2
  $ wc -l < "$PWD/ixprobe-403.log" | tr -d ' '
  1

3. web-fetch: JS-shell hint skips curl on subsequent HTML URLs to the same
host, but NEVER skips curl for .pdf URLs.

  $ mkdir -p out-spa-1 out-spa-2 out-spa-pdf
  $ SANDWALK_HOST_STATE_DIR="$PWD/hs-spa" SANDWALK_HOST_MIN_INTERVAL_MS=0 \
  > SANDWALK_HOST_JS_HINT_TTL_SECONDS=600 \
  > IXPROBE_TEST_LOG="$PWD/ixprobe-spa.log" PATH="$REAL_PATH" \
  > ../adapters/web-fetch <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"$ORIGIN/spa-one","output_directory":"out-spa-1"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"out-spa-1/manifest.json"}
  $ jq -r '[.adapter.name, .fallback.reason, .fallback.attempts] | @tsv' out-spa-1/manifest.json
  ixprobe	html-application-shell	2
  $ grep -c 'GET /spa-one' stub.log
  1

Second HTML URL to the same host skips curl completely (0 hits on /spa-two):

  $ SANDWALK_HOST_STATE_DIR="$PWD/hs-spa" SANDWALK_HOST_MIN_INTERVAL_MS=0 \
  > SANDWALK_HOST_JS_HINT_TTL_SECONDS=600 \
  > IXPROBE_TEST_LOG="$PWD/ixprobe-spa.log" PATH="$REAL_PATH" \
  > ../adapters/web-fetch <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"$ORIGIN/spa-two","output_directory":"out-spa-2"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"out-spa-2/manifest.json"}
  $ jq -r '[.adapter.name, .fallback.reason, .fallback.attempts] | @tsv' out-spa-2/manifest.json
  ixprobe	host-js-hint	1
  $ grep -c 'GET /spa-two' stub.log
  0
  [1]

A .pdf URL on the same host still runs curl-pandoc + Docling and does not
invoke ixprobe:

  $ SANDWALK_HOST_STATE_DIR="$PWD/hs-spa" SANDWALK_HOST_MIN_INTERVAL_MS=0 \
  > SANDWALK_HOST_JS_HINT_TTL_SECONDS=600 \
  > IXPROBE_TEST_LOG="$PWD/ixprobe-spa-pdf.log" PATH="$REAL_PATH" \
  > ../adapters/web-fetch <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"$ORIGIN/doc.pdf","output_directory":"out-spa-pdf"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"out-spa-pdf/manifest.json"}
  $ jq -r '[.adapter.name, (.fallback // null)] | @tsv' out-spa-pdf/manifest.json
  curl-docling	
  $ grep -c 'GET /doc.pdf' stub.log
  1
  $ test ! -e "$PWD/ixprobe-spa-pdf.log"

If ixprobe becomes unavailable while a host JS-shell hint is cached, web-fetch
clears the stale hint and falls back to curl-pandoc cleanly for static pages:

  $ mkdir -p out-spa-fallback
  $ SANDWALK_HOST_STATE_DIR="$PWD/hs-spa" SANDWALK_HOST_MIN_INTERVAL_MS=0 \
  > SANDWALK_HOST_JS_HINT_TTL_SECONDS=600 IXPROBE_FAKE_UNAVAILABLE=1 \
  > PATH="$REAL_PATH" ../adapters/web-fetch <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"$ORIGIN/static","output_directory":"out-spa-fallback"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"out-spa-fallback/manifest.json"}
  $ jq -r '.adapter.name' out-spa-fallback/manifest.json
  curl-pandoc

Per-host pacing enforces minimum interval between requests and validates env:

  $ SANDWALK_HOST_STATE_DIR="$PWD/hs-pace" SANDWALK_HOST_MIN_INTERVAL_MS=bad \
  > ../adapters/web-fetch 2>&1 >/dev/null <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"$ORIGIN/static","output_directory":"out-pace-bad"}
  > EOF
  invalid SANDWALK_HOST_MIN_INTERVAL_MS: expected integer 0..600000
  [64]

  $ mkdir -p out-pace-1 out-pace-2
  $ python3 - "$ORIGIN" "$PWD/hs-pace" "$REAL_PATH" <<'PY'
  > import json, os, subprocess, sys, time
  > origin, state_dir, path_env = sys.argv[1], sys.argv[2], sys.argv[3]
  > env = os.environ.copy()
  > env["PATH"] = path_env
  > env["SANDWALK_HOST_STATE_DIR"] = state_dir
  > env["SANDWALK_HOST_MIN_INTERVAL_MS"] = "250"
  > req1 = json.dumps({"protocol": "sandwalk.fetch.v1", "url": f"{origin}/static", "output_directory": "out-pace-1"})
  > req2 = json.dumps({"protocol": "sandwalk.fetch.v1", "url": f"{origin}/static", "output_directory": "out-pace-2"})
  > t0 = time.monotonic()
  > subprocess.run(["../adapters/web-fetch"], input=req1, text=True, env=env, check=True, stdout=subprocess.DEVNULL)
  > t1 = time.monotonic()
  > subprocess.run(["../adapters/web-fetch"], input=req2, text=True, env=env, check=True, stdout=subprocess.DEVNULL)
  > t2 = time.monotonic()
  > assert (t2 - t1) >= 0.20, f"expected pacing >= 0.20s, got {t2 - t1:.3f}s"
  > print("host_pacing_ok")
  > PY
  host_pacing_ok

4. sandwalk-search-brave: web mode, llm-context mode, missing key, HTTP error.

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"typed agents","limit":5}' | \
  > BRAVE_API_KEY="brave-test-key" SANDWALK_BRAVE_ENDPOINT="$ORIGIN" \
  > ../adapters/brave-search | \
  > jq -c '{
  >   protocol,
  >   name: .adapter.name,
  >   mode: .adapter.mode,
  >   has_key: (. | tostring | contains("brave-test-key")),
  >   count: (.results | length),
  >   url: .results[0].url,
  >   title_ok: (.results[0].title | utf8bytelength <= 500),
  >   snippet: .results[0].snippet
  > }'
  {"protocol":"sandwalk.search-results.v1","name":"brave","mode":"web","has_key":false,"count":1,"url":"https://brave.example/web-doc","title_ok":true,"snippet":"Primary description with newline. Extra snippet one Extra snippet two"}

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"typed agents","limit":5}' | \
  > BRAVE_API_KEY="brave-test-key" SANDWALK_BRAVE_ENDPOINT="$ORIGIN" \
  > SANDWALK_BRAVE_MODE="llm-context" \
  > ../adapters/brave-search | \
  > jq -c '{name: .adapter.name, mode: .adapter.mode, first: .results[0]}'
  {"name":"brave","mode":"llm-context","first":{"url":"https://brave.example/llm-doc","title":"Brave LLM Context","snippet":"First grounding chunk. Second grounding chunk."}}

Brave web mode caps count at 20 even when Sandwalk requests limit=25:

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"check-count","limit":25}' | \
  > BRAVE_API_KEY="brave-test-key" SANDWALK_BRAVE_ENDPOINT="$ORIGIN" \
  > ../adapters/brave-search | \
  > jq -c '{url: .results[0].url, snippet: .results[0].snippet}'
  {"url":"https://brave.example/count-ok","snippet":"count=20"}

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"test","limit":2}' | \
  > env -u BRAVE_API_KEY ../adapters/brave-search 2>&1
  BRAVE_API_KEY is not set; get an API key at https://api-dashboard.search.brave.com
  [64]

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"test","limit":2}' | \
  > BRAVE_API_KEY="brave-test-key" SANDWALK_BRAVE_MODE="invalid" ../adapters/brave-search 2>&1
  invalid SANDWALK_BRAVE_MODE: expected one of web, llm-context
  [64]

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"http-error","limit":2}' | \
  > BRAVE_API_KEY="brave-test-key" SANDWALK_BRAVE_ENDPOINT="$ORIGIN" \
  > ../adapters/brave-search 2>&1
  Brave API request failed with HTTP 429
  [69]

5. sandwalk-fetch-exa: happy path (manifest, document.md, SHA-256, mq .tree),
heading preservation, error/empty status handling, missing key, HTTP error.

  $ out=$(EXA_API_KEY="exa-contents-secret" SANDWALK_EXA_ENDPOINT="$ORIGIN" \
  > PATH="$REAL_PATH" swq fetch "https://example.org/article" \
  >   --adapter ../adapters/exa-fetch --out-dir "$PWD/exa-fetch-out")
  $ printf '%s\n' "$out" | jq -c '{ok, final_url: .result.final_url, media_type: .result.document_media_type, cached: .result.cached}'
  {"ok":true,"final_url":"https://example.org/article","media_type":"text/markdown","cached":false}
  $ jq -r '[.adapter.name, .adapter.livecrawl, .artifacts.document, .artifacts.original, .queryability_check.tool, .queryability_check.ok] | @tsv' \
  >   "$PWD/exa-fetch-out/manifest.json"
  exa-contents	fallback	document.md	original.json	mq	true
  $ cat "$PWD/exa-fetch-out/document.md"
  # Exa Fetched Article
  
  Livecrawl mode was fallback.
  
  Second paragraph.
  $ test -s "$PWD/exa-fetch-out/original.json"
  $ grep -q 'exa-contents-secret' "$PWD/exa-fetch-out/original.json" "$PWD/exa-fetch-out/manifest.json"
  [1]

When returned text already starts with a Markdown heading, do not duplicate it:

  $ EXA_API_KEY="exa-contents-secret" SANDWALK_EXA_ENDPOINT="$ORIGIN" \
  > SANDWALK_EXA_LIVECRAWL="always" PATH="$REAL_PATH" \
  > ../adapters/exa-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.org/headed","output_directory":"exa-headed-out"}
  > EOF
  $ cat exa-headed-out/document.md
  # Existing Heading
  
  Already has a heading.

Crawl error status, empty text, missing key, invalid livecrawl, and HTTP error:

  $ mkdir -p exa-err-out exa-empty-out
  $ EXA_API_KEY="exa-contents-secret" SANDWALK_EXA_ENDPOINT="$ORIGIN" \
  > PATH="$REAL_PATH" ../adapters/exa-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.org/crawl-error","output_directory":"exa-err-out"}
  > EOF
  Exa Contents failed for target URL: CRAWL_NOT_FOUND HTTP 404
  [65]
  $ test ! -e exa-err-out/manifest.json

  $ EXA_API_KEY="exa-contents-secret" SANDWALK_EXA_ENDPOINT="$ORIGIN" \
  > PATH="$REAL_PATH" ../adapters/exa-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.org/empty","output_directory":"exa-empty-out"}
  > EOF
  Exa Contents returned empty document text
  [65]
  $ test ! -e exa-empty-out/manifest.json

  $ env -u EXA_API_KEY ../adapters/exa-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.org/article","output_directory":"exa-nokey-out"}
  > EOF
  EXA_API_KEY is not set; get a free key at https://dashboard.exa.ai/api-keys
  [64]

  $ EXA_API_KEY="exa-contents-secret" SANDWALK_EXA_LIVECRAWL="bogus" \
  > ../adapters/exa-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.org/article","output_directory":"exa-badlc-out"}
  > EOF
  invalid SANDWALK_EXA_LIVECRAWL: expected one of never, fallback, always, preferred, auto
  [64]

  $ EXA_API_KEY="exa-contents-secret" SANDWALK_EXA_ENDPOINT="$ORIGIN" \
  > PATH="$REAL_PATH" ../adapters/exa-fetch 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.org/http-error","output_directory":"exa-429-out"}
  > EOF
  Exa Contents API request failed with HTTP 429
  [69]

6. searxng-search: client-side pacing env validation and behavior.

  $ SANDWALK_SEARXNG_ENDPOINT=http://127.0.0.1:18888 \
  > SANDWALK_SEARXNG_MODE=managed \
  > SANDWALK_SEARXNG_IMAGE_DIGEST=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa \
  > SANDWALK_SEARXNG_PROFILE=research-v1 \
  > SANDWALK_SEARXNG_CONFIG_SHA256=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
  > SANDWALK_SEARXNG_MIN_INTERVAL_MS=invalid \
  > PATH="$PWD/fakes:$PATH" ../adapters/searxng-search 2>&1 >/dev/null <<'EOF'
  > {"protocol":"sandwalk.search.v1","query":"pacing","limit":1}
  > EOF
  invalid SANDWALK_SEARXNG_MIN_INTERVAL_MS: expected integer 0..600000
  [64]

  $ python3 - "$PWD/fakes:$PATH" "$PWD/searx-pace-state" <<'PY'
  > import os, subprocess, sys, time
  > path_env, state_dir = sys.argv[1], sys.argv[2]
  > env = os.environ.copy()
  > env["PATH"] = path_env
  > env["SANDWALK_SEARXNG_STATE_DIRECTORY"] = state_dir
  > env["SANDWALK_SEARXNG_ENDPOINT"] = "http://127.0.0.1:18888"
  > env["SANDWALK_SEARXNG_MODE"] = "managed"
  > env["SANDWALK_SEARXNG_IMAGE_DIGEST"] = "sha256:" + ("a" * 64)
  > env["SANDWALK_SEARXNG_PROFILE"] = "research-v1"
  > env["SANDWALK_SEARXNG_CONFIG_SHA256"] = "b" * 64
  > env["SANDWALK_SEARXNG_MIN_INTERVAL_MS"] = "250"
  > req = '{"protocol":"sandwalk.search.v1","query":"pacing","limit":1}'
  > subprocess.run(["../adapters/searxng-search"], input=req, text=True, env=env, check=True, stdout=subprocess.DEVNULL)
  > t1 = time.monotonic()
  > subprocess.run(["../adapters/searxng-search"], input=req, text=True, env=env, check=True, stdout=subprocess.DEVNULL)
  > t2 = time.monotonic()
  > assert (t2 - t1) >= 0.20, f"expected searxng pacing >= 0.20s, got {t2 - t1:.3f}s"
  > assert os.path.isfile(os.path.join(state_dir, "search-pace.ts"))
  > print("searxng_pacing_ok")
  > PY
  searxng_pacing_ok

swq search forwards SANDWALK_SEARXNG_STATE_DIRECTORY to sandwalk-search-searxng:

  $ mkdir -p searx-dispatch-bin
  $ ln -s "$PWD/../adapters/searxng-search" searx-dispatch-bin/sandwalk-search-searxng
  $ ln -s "$PWD/fakes/sandwalk-searxng-service" searx-dispatch-bin/sandwalk-searxng-service
  $ ln -s "$PWD/fakes/curl" searx-dispatch-bin/curl
  $ XDG_STATE_HOME="$PWD/xdg-searx-state" SANDWALK_SEARXNG_MIN_INTERVAL_MS=50 \
  > PATH="$PWD/searx-dispatch-bin:$PATH" \
  > swq search "dispatch pacing" --limit 1 | \
  > jq -c '{ok, adapter: .result.adapter.name, count: .result.count}'
  {"ok":true,"adapter":"searxng","count":1}
  $ test -f "$PWD/xdg-searx-state/sandwalk/searxng/search-pace.ts"

  $ kill "$SERVER_PID" 2>/dev/null || true
