Verify the stateless swq CLI for search and fetch across SearXNG default,
Exa adapter override, error handling, output directory invariants, and
manifest SHA-256 verification.

Default search uses sandwalk-search-searxng just like sandwalk:

  $ PATH="$PWD/fakes:$PATH" SANDWALK_SEARXNG_STATE_DIRECTORY="$PWD/searx-state" \
  > swq search "default metasearch" --limit 1 | \
  > jq -c '{ok, query: .result.query, adapter: .result.adapter.name, count: .result.count, first: .result.results[0]}'
  {"ok":true,"query":"default metasearch","adapter":"searxng","count":1,"first":{"rank":1,"url":"https://example.test/primary","title":"Primary result","snippet":"A deterministic search result."}}

Start a local mock HTTP server to verify Exa via SANDWALK_SEARCH_ADAPTER:

  $ cat > mock_exa.py <<'EOF'
  > import http.server
  > import json
  > import sys
  > 
  > PORT_FILE = sys.argv[1]
  > 
  > class Handler(http.server.BaseHTTPRequestHandler):
  >     def log_message(self, format, *args):
  >         pass
  > 
  >     def do_POST(self):
  >         length = int(self.headers.get("Content-Length", "0"))
  >         body = json.loads(self.rfile.read(length).decode("utf-8"))
  >         if self.path != "/search" or self.headers.get("x-api-key") != "exa-swq-secret":
  >             self.send_response(401)
  >             self.end_headers()
  >             return
  >         if body.get("query") == "rate-limit":
  >             self.send_response(429)
  >             self.end_headers()
  >             return
  >         resp = {
  >             "results": [
  >                 {
  >                     "url": "https://exa.example/spec",
  >                     "title": "Exa Result",
  >                     "highlights": [f"type={body.get('type')}"],
  >                 }
  >             ]
  >         }
  >         encoded = json.dumps(resp).encode("utf-8")
  >         self.send_response(200)
  >         self.send_header("Content-Type", "application/json")
  >         self.send_header("Content-Length", str(len(encoded)))
  >         self.end_headers()
  >         self.wfile.write(encoded)
  > 
  > server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
  > with open(PORT_FILE, "w", encoding="utf-8") as fh:
  >     fh.write(str(server.server_port))
  > server.serve_forever()
  > EOF

  $ python3 mock_exa.py exa.port &
  $ SERVER_PID=$!
  $ trap 'kill "$SERVER_PID" 2>/dev/null || true' EXIT
  $ i=0
  $ while [ ! -s exa.port ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  $ PORT=$(cat exa.port)
  $ ORIGIN="http://127.0.0.1:$PORT"

Exa defaults SANDWALK_EXA_TYPE to auto and never leaks EXA_API_KEY:

  $ EXA_API_KEY="exa-swq-secret" SANDWALK_EXA_ENDPOINT="$ORIGIN" \
  > SANDWALK_SEARCH_ADAPTER="../adapters/exa-search" \
  > swq search "typed agents" --limit 5 | \
  > jq -c '{ok, name: .result.adapter.name, mode: .result.adapter.mode, first: .result.results[0]}'
  {"ok":true,"name":"exa","mode":"auto","first":{"rank":1,"url":"https://exa.example/spec","title":"Exa Result","snippet":"type=auto"}}

Upstream adapter errors return bounded failure envelopes:

  $ out=$(EXA_API_KEY="exa-swq-secret" SANDWALK_EXA_ENDPOINT="$ORIGIN" \
  >   swq search "rate-limit" --adapter ../adapters/exa-search)
  [1]
  $ printf '%s\n' "$out" | jq -c '{ok, code: .error.code, has_status: (.error.message | contains("HTTP 429"))}'
  {"ok":false,"code":"SEARCH_ADAPTER_FAILED","has_status":true}

Validation errors fail before invoking an adapter:

  $ out=$(swq search "   ")
  [1]
  $ printf '%s\n' "$out" | jq -c '{ok, code: .error.code}'
  {"ok":false,"code":"INVALID_QUERY"}

  $ out=$(swq search "typed agents" --limit 0)
  [1]
  $ printf '%s\n' "$out" | jq -c '{ok, code: .error.code}'
  {"ok":false,"code":"INVALID_LIMIT"}

  $ out=$(swq search "typed agents" --source-root docs --source-index idx)
  [1]
  $ printf '%s\n' "$out" | jq -c '{ok, code: .error.code}'
  {"ok":false,"code":"CONFLICTING_SOURCE_OPTIONS"}

Fetch returns artifact pointers and media type without printing document text:

  $ out=$(swq fetch "https://example.test/video" --out-dir "$PWD/fetch-out" --adapter fakes/sandwalk-fetch-text)
  $ printf '%s\n' "$out" | jq -c '{ok, final_url: .result.final_url, media_type: .result.document_media_type, doc: (.result.document_path | split("/") | last), bytes_ok: (.result.document_bytes > 0), has_body: (. | tostring | contains("Opening context"))}'
  {"ok":true,"final_url":"https://example.test/video","media_type":"text/plain","doc":"transcript.txt","bytes_ok":true,"has_body":false}
  $ cat "$PWD/fetch-out/transcript.txt"
  [00:00] Opening context.
  [00:42] Exact plain-text evidence.

Non-empty --out-dir is rejected without overwriting existing files:

  $ out=$(swq fetch "https://example.test/video" --out-dir "$PWD/fetch-out" --adapter fakes/sandwalk-fetch-text)
  [1]
  $ printf '%s\n' "$out" | jq -c '{ok, code: .error.code}'
  {"ok":false,"code":"INVALID_OUTPUT_DIRECTORY"}

Unsupported URL scheme fails cleanly when --adapter is omitted:

  $ out=$(swq fetch "ftp://example.test/file")
  [1]
  $ printf '%s\n' "$out" | jq -c '{ok, code: .error.code}'
  {"ok":false,"code":"INVALID_URL"}

When --out-dir is omitted, swq uses SWQ_CACHE_DIR and removes owned dirs on error:

  $ SWQ_CACHE_DIR="$PWD/swq-cache" \
  > swq fetch "https://example.test/cached" --adapter fakes/sandwalk-fetch-text | \
  > jq -c '{ok, under_cache: (.result.output_directory | contains("swq-cache/fetch-"))}'
  {"ok":true,"under_cache":true}

  $ cat > bad-sha-fetch <<'EOF'
  > #!/bin/sh
  > set -eu
  > request=$(cat)
  > out=$(printf '%s' "$request" | jq -er '.output_directory')
  > mkdir -p "$out"
  > printf 'tampered\n' >"$out/document.md"
  > jq -n '{
  >   protocol: "sandwalk.fetch-manifest.v1",
  >   final_url: "https://example.test/tampered",
  >   document_media_type: "text/markdown",
  >   hashes: {
  >     input_sha256: "0000000000000000000000000000000000000000000000000000000000000000",
  >     normalized_document_sha256: "1111111111111111111111111111111111111111111111111111111111111111"
  >   },
  >   artifacts: { document: "document.md" },
  >   queryability_check: { tool: "mq", query: ".", ok: true }
  > }' >"$out/manifest.json"
  > jq -nc --arg m "$out/manifest.json" '{protocol: "sandwalk.fetch-result.v1", manifest: $m}'
  > EOF
  $ chmod +x bad-sha-fetch

  $ out=$(SWQ_CACHE_DIR="$PWD/swq-cache-bad" \
  >   swq fetch "https://example.test/tampered" --adapter "$PWD/bad-sha-fetch")
  [1]
  $ printf '%s\n' "$out" | jq -c '{ok, code: .error.code}'
  {"ok":false,"code":"FETCH_ARTIFACT_ERROR"}

Default web fetch in swq automatically routes through sandwalk-fetch-web and
falls back directly to ixprobe (without invoking scrim):

  $ out=$(CURL_FAKE_CHALLENGE=1 SCRIM_TEST_LOG="$PWD/swq-default-scrim.log" \
  >   PATH="$PWD/fakes:$PATH" \
  >   swq fetch "https://example.test/challenge" --out-dir "$PWD/fetch-ixprobe-out")
  $ printf '%s\n' "$out" | jq -c '{ok, final_url: .result.final_url, media_type: .result.document_media_type}'
  {"ok":true,"final_url":"https://example.test/ixprobe-rendered","media_type":"text/markdown"}
  $ jq -r '[.adapter.name, .fallback.from, .fallback.to, .fallback.reason] | @tsv' "$PWD/fetch-ixprobe-out/manifest.json"
  ixprobe	curl-pandoc	ixprobe	bot-challenge
  $ test ! -e "$PWD/swq-default-scrim.log"

When ixprobe fails with a target error, swq keeps the target error domain:

  $ out=$(CURL_FAKE_CHALLENGE=1 \
  >   IXPROBE_FAKE_CLASSIFICATION=bot-challenge \
  >   PATH="$PWD/fakes:$PATH" \
  >   swq fetch "https://example.test/challenge" --out-dir "$PWD/fetch-ixprobe-target-out")
  [1]
  $ printf '%s\n' "$out" | jq -c '{ok, code: .error.code, is_target: (.error.message | contains("[target, exit 65]"))}'
  {"ok":false,"code":"FETCH_ADAPTER_FAILED","is_target":true}

Scrim remains available when selected explicitly via --adapter:

  $ out=$(PATH="$PWD/fakes:$PATH" \
  >   swq fetch "https://example.test/challenge" --adapter sandwalk-fetch-scrim --out-dir "$PWD/fetch-explicit-scrim-out")
  $ jq -r '.adapter.name' "$PWD/fetch-explicit-scrim-out/manifest.json"
  scrim

Explicit --browser-session and --headed route directly to ixprobe:

  $ out=$(IXPROBE_TEST_LOG="$PWD/swq-ixprobe.log" PATH="$PWD/fakes:$PATH" \
  >   swq fetch "https://example.test/members" --browser-session reddit-play --headed --out-dir "$PWD/fetch-ixprobe-sess-out")
  $ printf '%s\n' "$out" | jq -c '{ok, final_url: .result.final_url}'
  {"ok":true,"final_url":"https://example.test/ixprobe-rendered"}
  $ jq -r '[.adapter.name, .browser.session, .browser.headed] | @tsv' "$PWD/fetch-ixprobe-sess-out/manifest.json"
  ixprobe	reddit-play	true
  $ cat "$PWD/swq-ixprobe.log"
  https://example.test/members	session=reddit-play	headed=true	public=true	media=true

Invalid --browser-session slugs fail closed before running any adapter:

  $ swq fetch "https://example.test/members" --browser-session Bad_Slug | jq -c '{ok, code: .error.code}'
  {"ok":false,"code":"INVALID_BROWSER_SESSION"}

  $ ls -A "$PWD/swq-cache-bad"
  $ kill "$SERVER_PID" 2>/dev/null || true
