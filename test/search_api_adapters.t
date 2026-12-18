Verify the Exa, Tavily, and Serper search adapters against a local mock HTTP
server and verify SANDWALK_SEARCH_ADAPTER default web-search selection.

  $ mkdir -p workspace/api-test/database workspace/api-test/logs \
  >   workspace/api-test/exports workspace/api-test/artifacts/temporary
  $ ./inspect_workspace.exe --create-v6 workspace/api-test/database/sandwalk.sqlite3 api-test

  $ cat > mock_search_server.py <<'EOF'
  > import http.server
  > import json
  > import os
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
  >         if self.path != "/search":
  >             self.send_response(404)
  >             self.end_headers()
  >             return
  >         if self.headers.get("x-api-key") == "exa-test-secret":
  >             if body.get("query") == "rate-limit":
  >                 self.send_response(429)
  >                 self.end_headers()
  >                 return
  >             resp = {
  >                 "results": [
  >                     {
  >                         "url": "https://exa.example/doc",
  >                         "title": "Exa " + ("Ж" * 300),
  >                         "highlights": ["Line one\nline two", "Second excerpt"],
  >                     },
  >                     {
  >                         "url": "ftp://ignored.example/bad",
  >                         "title": "Ignored",
  >                         "highlights": ["skip"],
  >                     },
  >                 ]
  >             }
  >         elif self.headers.get("Authorization") == "Bearer tavily-test-secret":
  >             resp = {
  >                 "results": [
  >                     {
  >                         "url": "https://tavily.example/guide",
  >                         "title": "Tavily Guide",
  >                         "content": "Clean\ttavily\nsnippet",
  >                     }
  >                 ]
  >             }
  >         elif self.headers.get("X-API-KEY") == "serper-test-secret":
  >             resp = {
  >                 "organic": [
  >                     {
  >                         "link": "https://serper.example/google",
  >                         "title": "Serper Google Hit",
  >                         "snippet": f"q={body.get('q')} gl={body.get('gl', '')} hl={body.get('hl', '')}",
  >                     }
  >                 ]
  >             }
  >         else:
  >             self.send_response(401)
  >             self.end_headers()
  >             return
  >         encoded = json.dumps(resp, ensure_ascii=False).encode("utf-8")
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

  $ python3 mock_search_server.py server.port &
  $ SERVER_PID=$!
  $ trap 'kill "$SERVER_PID" 2>/dev/null || true' EXIT
  $ i=0
  $ while [ ! -s server.port ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  $ PORT=$(cat server.port)
  $ ORIGIN="http://127.0.0.1:$PORT"

Exa adapter handles highlights, filters non-HTTP URLs, and bounds UTF-8 bytes:

  $ EXA_API_KEY="exa-test-secret" SANDWALK_EXA_ENDPOINT="$ORIGIN" SANDWALK_EXA_TYPE="lite" \
  > sandwalk search --slug api-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001 \
  >   --query "company brain" --limit 5 \
  >   --adapter ../adapters/exa-search | \
  > jq -r '[.ok, .result.count, .result.hits[0].url, (.result.hits[0].title | utf8bytelength <= 500), .result.hits[0].snippet] | @tsv'
  true	1	https://exa.example/doc	true	Line one line two Second excerpt

Tavily adapter works via SANDWALK_SEARCH_ADAPTER when --adapter is omitted:

  $ TAVILY_API_KEY="tavily-test-secret" SANDWALK_TAVILY_ENDPOINT="$ORIGIN" \
  > SANDWALK_TAVILY_DEPTH="advanced" SANDWALK_SEARCH_ADAPTER="../adapters/tavily-search" \
  > sandwalk search --slug api-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001 \
  >   --query "agent memory" --limit 3 | \
  > jq -r '[.ok, .result.count, .result.hits[0].url, .result.hits[0].title, .result.hits[0].snippet] | @tsv'
  true	1	https://tavily.example/guide	Tavily Guide	Clean tavily snippet

Serper adapter forwards query, gl, and hl parameters:

  $ SERPER_API_KEY="serper-test-secret" SANDWALK_SERPER_ENDPOINT="$ORIGIN" \
  > SANDWALK_SERPER_GL="de" SANDWALK_SERPER_HL="en" \
  > sandwalk search --slug api-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001 \
  >   --query "knowledge graph" --limit 5 \
  >   --adapter ../adapters/serper-search | \
  > jq -r '[.ok, .result.count, .result.hits[0].url, .result.hits[0].title, .result.hits[0].snippet] | @tsv'
  true	1	https://serper.example/google	Serper Google Hit	q=knowledge graph gl=de hl=en

Stored adapter metadata records clean origins and modes without leaking API keys:

  $ ./inspect_workspace.exe --inspect-search-metadata workspace/api-test/database/sandwalk.sqlite3 | \
  > sed -E "s#127\\.0\\.0\\.1:$PORT#127.0.0.1:PORT#g"
  {"name":"exa","protocol_version":1,"mode":"lite","endpoint_origin":"http://127.0.0.1:PORT"}
  {"name":"tavily","protocol_version":1,"mode":"advanced","endpoint_origin":"http://127.0.0.1:PORT"}
  {"name":"serper","protocol_version":1,"endpoint_origin":"http://127.0.0.1:PORT"}

Missing API key and upstream HTTP errors fail cleanly without exposing secrets:

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"test","limit":2}' | \
  > env -u EXA_API_KEY ../adapters/exa-search 2>&1
  EXA_API_KEY is not set; get a free key at https://dashboard.exa.ai/api-keys
  [64]

  $ printf '%s' '{"protocol":"sandwalk.search.v1","query":"rate-limit","limit":2}' | \
  > EXA_API_KEY="exa-test-secret" SANDWALK_EXA_ENDPOINT="$ORIGIN" \
  > ../adapters/exa-search 2>&1
  Exa API request failed with HTTP 429
  [69]

  $ kill "$SERVER_PID" 2>/dev/null || true
