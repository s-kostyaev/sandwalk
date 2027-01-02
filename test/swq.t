Verify the stateless swq CLI for search and fetch across SearXNG default,
Exa adapter override, error handling, output directory invariants, and
manifest SHA-256 verification.

Default search uses sandwalk-search-searxng just like sandwalk:

  $ export SANDWALK_HOST_STATE_DIR="$PWD/host-state"
  $ export SANDWALK_HOST_MIN_INTERVAL_MS=0
  $ export SANDWALK_SEARXNG_MIN_INTERVAL_MS=0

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

Invalid --cache-ttl and SWQ_CACHE_TTL values fail closed:

  $ swq fetch "https://example.test/ttl" --cache-ttl -5 | jq -c '{ok, code: .error.code}'
  {"ok":false,"code":"INVALID_CACHE_TTL"}

  $ SWQ_CACHE_TTL=not-a-number swq fetch "https://example.test/ttl" | jq -c '{ok, code: .error.code}'
  {"ok":false,"code":"INVALID_CACHE_TTL"}

Stateless TTL URL cache applies when --out-dir is omitted, verifies SHA-256 on
hit, recovers from corruption, and isolates different adapters and flags:

  $ cat > counting-fetch <<'EOF'
  > #!/bin/sh
  > set -eu
  > request=$(cat)
  > out=$(printf '%s' "$request" | jq -er '.output_directory')
  > url=$(printf '%s' "$request" | jq -er '.url')
  > count_file="${COUNT_FILE:?}"
  > count=0
  > [ -f "$count_file" ] && count=$(cat "$count_file")
  > count=$((count + 1))
  > printf '%s\n' "$count" >"$count_file"
  > mkdir -p "$out"
  > printf '# Cached Title %s\n\nBody %s.\n' "$count" "$count" >"$out/document.md"
  > sha=$(shasum -a 256 "$out/document.md" | awk '{print $1}')
  > jq -n --arg url "$url" --arg sha "$sha" '{
  >   protocol: "sandwalk.fetch-manifest.v1",
  >   final_url: $url,
  >   document_media_type: "text/markdown",
  >   hashes: {
  >     input_sha256: $sha,
  >     normalized_document_sha256: $sha
  >   },
  >   artifacts: { document: "document.md" },
  >   queryability_check: { tool: "mq", query: ".tree", ok: true }
  > }' >"$out/manifest.json"
  > jq -nc --arg m "$out/manifest.json" '{protocol: "sandwalk.fetch-result.v1", manifest: $m}'
  > EOF
  $ chmod +x counting-fetch
  $ cp counting-fetch counting-fetch-alt
  $ chmod +x counting-fetch-alt

  $ c1=$(COUNT_FILE="$PWD/fetch.count" SWQ_CACHE_DIR="$PWD/ttl-cache" \
  >   swq fetch "https://example.test/ttl-page" --adapter "$PWD/counting-fetch")
  $ printf '%s\n' "$c1" | jq -c '{ok, cached: .result.cached}'
  {"ok":true,"cached":false}
  $ cat "$PWD/fetch.count"
  1
  $ dir1=$(printf '%s' "$c1" | jq -r '.result.output_directory')

Second identical fetch hits the TTL cache without re-invoking the adapter:

  $ c2=$(COUNT_FILE="$PWD/fetch.count" SWQ_CACHE_DIR="$PWD/ttl-cache" \
  >   swq fetch "https://example.test/ttl-page" --adapter "$PWD/counting-fetch")
  $ printf '%s\n' "$c2" | jq -c --arg d "$dir1" '{ok, cached: .result.cached, same_dir: (.result.output_directory == $d)}'
  {"ok":true,"cached":true,"same_dir":true}
  $ cat "$PWD/fetch.count"
  1

--no-cache and --cache-ttl 0 (or SWQ_CACHE_TTL=0) bypass cache reads:

  $ c3=$(COUNT_FILE="$PWD/fetch.count" SWQ_CACHE_DIR="$PWD/ttl-cache" \
  >   swq fetch "https://example.test/ttl-page" --adapter "$PWD/counting-fetch" --no-cache)
  $ printf '%s\n' "$c3" | jq -c --arg d "$dir1" '{ok, cached: .result.cached, new_dir: (.result.output_directory != $d)}'
  {"ok":true,"cached":false,"new_dir":true}
  $ cat "$PWD/fetch.count"
  2

  $ c4=$(COUNT_FILE="$PWD/fetch.count" SWQ_CACHE_DIR="$PWD/ttl-cache" \
  >   swq fetch "https://example.test/ttl-page" --adapter "$PWD/counting-fetch" --cache-ttl 0)
  $ printf '%s\n' "$c4" | jq -c '{ok, cached: .result.cached}'
  {"ok":true,"cached":false}
  $ cat "$PWD/fetch.count"
  3

  $ c5=$(COUNT_FILE="$PWD/fetch.count" SWQ_CACHE_DIR="$PWD/ttl-cache" SWQ_CACHE_TTL=0 \
  >   swq fetch "https://example.test/ttl-page" --adapter "$PWD/counting-fetch")
  $ printf '%s\n' "$c5" | jq -c '{ok, cached: .result.cached}'
  {"ok":true,"cached":false}
  $ cat "$PWD/fetch.count"
  4

Tampering with the cached document or cache pointer transparently re-fetches
and refreshes the cache entry:

  $ cached_doc=$(printf '%s' "$c5" | jq -r '.result.document_path')
  $ printf 'tampered!\n' >"$cached_doc"
  $ c6=$(COUNT_FILE="$PWD/fetch.count" SWQ_CACHE_DIR="$PWD/ttl-cache" \
  >   swq fetch "https://example.test/ttl-page" --adapter "$PWD/counting-fetch")
  $ printf '%s\n' "$c6" | jq -c '{ok, cached: .result.cached}'
  {"ok":true,"cached":false}
  $ cat "$PWD/fetch.count"
  5

  $ c7=$(COUNT_FILE="$PWD/fetch.count" SWQ_CACHE_DIR="$PWD/ttl-cache" \
  >   swq fetch "https://example.test/ttl-page" --adapter "$PWD/counting-fetch")
  $ printf '%s\n' "$c7" | jq -c '{ok, cached: .result.cached}'
  {"ok":true,"cached":true}
  $ cat "$PWD/fetch.count"
  5

  $ for f in "$PWD"/ttl-cache/url-cache/*.json; do printf '{corrupt\n' >"$f"; done
  $ c8=$(COUNT_FILE="$PWD/fetch.count" SWQ_CACHE_DIR="$PWD/ttl-cache" \
  >   swq fetch "https://example.test/ttl-page" --adapter "$PWD/counting-fetch")
  $ printf '%s\n' "$c8" | jq -c '{ok, cached: .result.cached}'
  {"ok":true,"cached":false}
  $ cat "$PWD/fetch.count"
  6

Different adapter, --headed, or --browser-session values never collide in cache:

  $ COUNT_FILE="$PWD/fetch.count" SWQ_CACHE_DIR="$PWD/ttl-cache" \
  >   swq fetch "https://example.test/ttl-page" --adapter "$PWD/counting-fetch-alt" | \
  >   jq -c '{ok, cached: .result.cached}'
  {"ok":true,"cached":false}
  $ COUNT_FILE="$PWD/fetch.count" SWQ_CACHE_DIR="$PWD/ttl-cache" \
  >   swq fetch "https://example.test/ttl-page" --adapter "$PWD/counting-fetch" --headed | \
  >   jq -c '{ok, cached: .result.cached}'
  {"ok":true,"cached":false}
  $ COUNT_FILE="$PWD/fetch.count" SWQ_CACHE_DIR="$PWD/ttl-cache" \
  >   swq fetch "https://example.test/ttl-page" --adapter "$PWD/counting-fetch" --browser-session sess-a | \
  >   jq -c '{ok, cached: .result.cached}'
  {"ok":true,"cached":false}
  $ COUNT_FILE="$PWD/fetch.count" SWQ_CACHE_DIR="$PWD/ttl-cache" \
  >   swq fetch "https://example.test/ttl-page" --adapter "$PWD/counting-fetch" --browser-session sess-b | \
  >   jq -c '{ok, cached: .result.cached}'
  {"ok":true,"cached":false}
  $ cat "$PWD/fetch.count"
  10

Relative SWQ_CACHE_DIR resolves to absolute paths and hits cache cleanly:

  $ rel1=$(COUNT_FILE="$PWD/rel.count" SWQ_CACHE_DIR="rel-ttl-cache" \
  >   swq fetch "https://example.test/rel-page" --adapter "$PWD/counting-fetch")
  $ printf '%s\n' "$rel1" | jq -c '{ok, cached: .result.cached}'
  {"ok":true,"cached":false}
  $ rel2=$(COUNT_FILE="$PWD/rel.count" SWQ_CACHE_DIR="rel-ttl-cache" \
  >   swq fetch "https://example.test/rel-page" --adapter "$PWD/counting-fetch")
  $ printf '%s\n' "$rel2" | jq -c '{ok, cached: .result.cached}'
  {"ok":true,"cached":true}
  $ cat "$PWD/rel.count"
  1

Expired TTL cache entries transparently re-fetch:

  $ python3 - "$PWD/rel-ttl-cache/url-cache" <<'PY'
  > import glob, json, os, sys
  > for path in glob.glob(os.path.join(sys.argv[1], "*.json")):
  >     data = json.load(open(path, "r", encoding="utf-8"))
  >     data["cached_at_epoch"] -= 3600
  >     with open(path, "w", encoding="utf-8") as fh:
  >         json.dump(data, fh)
  > PY
  $ COUNT_FILE="$PWD/rel.count" SWQ_CACHE_DIR="rel-ttl-cache" \
  >   swq fetch "https://example.test/rel-page" --adapter "$PWD/counting-fetch" --cache-ttl 60 | \
  >   jq -c '{ok, cached: .result.cached}'
  {"ok":true,"cached":false}
  $ cat "$PWD/rel.count"
  2

Explicit --out-dir never reads from or writes to the URL cache:

  $ COUNT_FILE="$PWD/rel.count" SWQ_CACHE_DIR="rel-ttl-cache" \
  >   swq fetch "https://example.test/rel-page" --adapter "$PWD/counting-fetch" --out-dir "$PWD/explicit-out-1" | \
  >   jq -c '{ok, cached: .result.cached}'
  {"ok":true,"cached":false}
  $ cat "$PWD/rel.count"
  3
  $ COUNT_FILE="$PWD/rel.count" SWQ_CACHE_DIR="out-only-cache" \
  >   swq fetch "https://example.test/out-only" --adapter "$PWD/counting-fetch" --out-dir "$PWD/explicit-out-2" | \
  >   jq -c '{ok, cached: .result.cached}'
  {"ok":true,"cached":false}
  $ test ! -e "$PWD/out-only-cache/url-cache"

  $ ls -A "$PWD/swq-cache-bad"
  $ kill "$SERVER_PID" 2>/dev/null || true
