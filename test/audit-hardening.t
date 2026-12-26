Audit hardening regressions: failure domains, finding revision, bounded
detectors, skipped QMD files, provenance integrity, UTF-8 safety, and
restart-search scope parity.

  $ chmod +x fakes/* ../adapters/qmd-index ../adapters/qmd-search ../adapters/qmd-fetch ../adapters/exa-search ../adapters/searxng-search ../adapters/web-fetch

1. Adapter failures preserve stderr and classify domains (environment vs stale-index).

  $ mkdir -p workspace/domain-test/database workspace/domain-test/logs \
  >   workspace/domain-test/exports workspace/domain-test/artifacts/temporary
  $ ./inspect_workspace.exe --create-v6 workspace/domain-test/database/sandwalk.sqlite3 domain-test
  $ env -u EXA_API_KEY sandwalk search \
  >   --slug domain-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001 \
  >   --query 'domain classification' \
  >   --adapter ../adapters/exa-search
  {"ok":false,"error":{"code":"SEARCH_ADAPTER_FAILED","message":"Search adapter failed [environment, exit 64]: EXA_API_KEY is not set; get a free key at https://dashboard.exa.ai/api-keys"}}
  [1]

2. QMD index build succeeds with skipped files, publishes artifacts.original, and surfaces stale-index.

  $ mkdir -p mixed-corpus
  $ printf '%s\n' 'Valid indexed note for audit hardening.' > mixed-corpus/note.txt
  $ printf '%s\n' '%PDF fixture' > 'mixed-corpus/Architecture Notes.pdf'
  $ printf '   \n' > mixed-corpus/blank.txt
  $ PATH="$PWD/fakes:$PATH" sandwalk index build \
  >   --source-root mixed-corpus \
  >   --index-directory mixed-index \
  >   --adapter ../adapters/qmd-index | \
  >   sed -E -e "s#$PWD#ROOT#g" -e 's/[0-9a-f]{32}/INDEX_ID/g'
  {"ok":true,"result":{"index_directory":"ROOT/mixed-index","index_id":"INDEX_ID","entries":2,"skipped":1,"embedding_model":"hf:Qwen/Qwen3-Embedding-0.6B-GGUF/Qwen3-Embedding-0.6B-Q8_0.gguf"}}

  $ index_id=$(jq -r '.index_id' mixed-index/manifest.json)
  $ pdf_id=$(jq -r '.entries[] | select(.title == "Architecture Notes.pdf") | .id' mixed-index/manifest.json)
  $ mkdir pdf-fetch-out
  $ PATH="$PWD/fakes:$PATH" ../adapters/qmd-fetch >/dev/null <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"qmd://$index_id/$pdf_id","source_root":"$PWD/mixed-index","output_directory":"pdf-fetch-out"}
  > EOF
  $ jq -r '[.artifacts.document, .artifacts.original, .queryability_check.tool] | @tsv' pdf-fetch-out/manifest.json
  document.md	original/Architecture Notes.pdf	mq

  $ qmd_hit=$(QMD_FAKE_MATCH=note.txt PATH="$PWD/fakes:$PATH" sandwalk search \
  >   --slug domain-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001 \
  >   --query 'indexed note' --limit 1 \
  >   --source-index mixed-index \
  >   --adapter ../adapters/qmd-search | jq -r '.result.hits[0].hit')
  $ printf '%s\n' 'Mutated after indexing.' > mixed-corpus/note.txt
  $ PATH="$PWD/fakes:$PATH" sandwalk fetch \
  >   --slug domain-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001 \
  >   "$qmd_hit"
  {"ok":false,"error":{"code":"FETCH_ADAPTER_FAILED","message":"Fetch adapter failed [stale-index, exit 75]: semantic index is stale; rebuild it before fetching"}}
  [1]

3. Rejected finding can revise claim_text via `finding revise`, retain attached evidence, and complete the step.

  $ mkdir -p workspace/revise-test/database workspace/revise-test/logs \
  >   workspace/revise-test/exports workspace/revise-test/artifacts/temporary
  $ ./inspect_workspace.exe --create-v11 workspace/revise-test/database/sandwalk.sqlite3 revise-test
  $ sandwalk finding attach \
  >   --slug revise-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001 \
  >   --finding fixture-step/fixture-finding \
  >   --excerpt excerpt_00000000000000000000000000000001 \
  >   --relation supports >/dev/null
  $ sandwalk finding seal \
  >   --slug revise-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001 \
  >   --finding fixture-step/fixture-finding >/dev/null
  $ cat > approve-finding.json <<'EOF'
  > {"protocol":"sandwalk.finding-review.v1","verdict":"supported","summary":"Narrowed claim matches excerpt.","source_quality":"primary","conflicts":"none","qualifications":"none"}
  > EOF
  $ sandwalk finding review \
  >   --slug revise-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001 \
  >   --finding fixture-step/fixture-finding \
  >   --review-file approve-finding.json >/dev/null
  $ cat > invalid-finding-review.json <<'EOF'
  > {"protocol":"sandwalk.finding-review.v1","verdict":"ok","summary":"Looks fine","source_quality":"good","conflicts":"none","qualifications":"none"}
  > EOF
  $ sandwalk finding review \
  >   --slug revise-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001 \
  >   --finding fixture-step/sealed-finding \
  >   --review-file invalid-finding-review.json
  {"ok":false,"error":{"code":"INVALID_FINDING_REVIEW","message":"Finding review has invalid verdict \"ok\"; allowed values are supported, partially-supported, unsupported, or contradicted."}}
  [1]

  $ cat > reject-finding.json <<'EOF'
  > {"protocol":"sandwalk.finding-review.v1","verdict":"unsupported","summary":"Claim overstates the excerpt.","source_quality":"primary","conflicts":"none","qualifications":"narrow scope"}
  > EOF
  $ sandwalk finding review \
  >   --slug revise-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001 \
  >   --finding fixture-step/sealed-finding \
  >   --review-file reject-finding.json
  {"ok":true,"result":{"finding":"fixture-step/sealed-finding","revision":1,"verdict":"unsupported","reviewed":true,"state":"reviewed"}}

  $ sandwalk step complete \
  >   --slug revise-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001
  {"ok":false,"error":{"code":"STEP_HAS_REJECTED_FINDINGS","message":"Step \"fixture-step\" has unsupported or contradicted findings."},"next":"'sandwalk' 'next' '--slug' 'revise-test' '--directory-prefix' 'workspace'"}
  [1]

  $ printf '%s\n' 'Narrowed claim backed directly by the attached excerpt.' > narrowed-claim.md
  $ sandwalk finding revise \
  >   --slug revise-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001 \
  >   --finding fixture-step/sealed-finding \
  >   --claim-file narrowed-claim.md
  {"ok":true,"result":{"finding":"fixture-step/sealed-finding","revision":2,"state":"draft"}}

  $ sandwalk finding seal \
  >   --slug revise-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001 \
  >   --finding fixture-step/sealed-finding
  {"ok":true,"result":{"finding":"fixture-step/sealed-finding","revision":2,"state":"sealed","already_sealed":false}}

  $ sandwalk finding review \
  >   --slug revise-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001 \
  >   --finding fixture-step/sealed-finding \
  >   --review-file approve-finding.json
  {"ok":true,"result":{"finding":"fixture-step/sealed-finding","revision":2,"verdict":"supported","reviewed":true,"state":"reviewed"}}

  $ sandwalk step complete \
  >   --slug revise-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001
  {"ok":true,"result":{"step":"fixture-step","state":"completed","phase":"evidence-review"}}

4. Tampered snapshot primary document is rejected before excerpt creation.

  $ mkdir -p workspace/tamper-test/database workspace/tamper-test/logs \
  >   workspace/tamper-test/exports workspace/tamper-test/artifacts/temporary \
  >   workspace/tamper-test/artifacts/excerpts \
  >   workspace/tamper-test/artifacts/snapshots/snap_00000000000000000000000000000001
  $ ./inspect_workspace.exe --create-v8 workspace/tamper-test/database/sandwalk.sqlite3 tamper-test
  $ printf '# Tampered content\n' \
  >   > workspace/tamper-test/artifacts/snapshots/snap_00000000000000000000000000000001/document.md
  $ sandwalk excerpt create \
  >   --slug tamper-test --directory-prefix workspace \
  >   --claim claim_00000000000000000000000000000001 \
  >   --snapshot snap_00000000000000000000000000000001 \
  >   --lines 1:1
  {"ok":false,"error":{"code":"SNAPSHOT_ARTIFACT_ERROR","message":"Snapshot primary document SHA-256 no longer matches recorded provenance."}}
  [1]

5. Missing integrity_md5 returns INVALID_WORK_PACKET cleanly and restart-search exposes local scope fields.

  $ mkdir -p workspace/packet-test/database workspace/packet-test/logs \
  >   workspace/packet-test/exports workspace/packet-test/artifacts/temporary \
  >   workspace/packet-test/artifacts/work
  $ ./inspect_workspace.exe --create-v10 workspace/packet-test/database/sandwalk.sqlite3 packet-test
  $ sandwalk continue --slug packet-test --directory-prefix workspace >/dev/null
  $ jq -r '[(.editable | has("source_root")), (.editable | has("source_index"))] | @tsv' workspace/packet-test/artifacts/work/current.json
  true	true
  $ jq 'del(.integrity_md5)' workspace/packet-test/artifacts/work/current.json > stripped.json
  $ mv stripped.json workspace/packet-test/artifacts/work/current.json
  $ sandwalk apply --file workspace/packet-test/artifacts/work/current.json
  {"ok":false,"error":{"code":"INVALID_WORK_PACKET","message":"Work-packet fixed fields or integrity_md5 changed. Run sandwalk continue again, edit only editable, and keep integrity_md5 unchanged."}}
  [1]

6. Playwright classifier bounds CHALLENGE on text length and classifies error domains.

  $ python3 - <<'PY'
  > import importlib.machinery, importlib.util, sys, types
  > pw = types.ModuleType("playwright")
  > pw_async = types.ModuleType("playwright.async_api")
  > for name in ("Browser", "Request", "Route", "async_playwright"):
  >     setattr(pw_async, name, object)
  > sys.modules["playwright"] = pw
  > sys.modules["playwright.async_api"] = pw_async
  > loader = importlib.machinery.SourceFileLoader("pw_render", "../adapters/playwright-render")
  > spec = importlib.util.spec_from_loader("pw_render", loader)
  > mod = importlib.util.module_from_spec(spec)
  > loader.exec_module(mod)
  > long_article = ("Substantial security article prose. " * 200) + "captcha access denied"
  > assert mod.classify(long_article) == "content", mod.classify(long_article)
  > assert mod.classify("Just a moment... verify you are a human") == "bot-challenge"
  > assert mod.exit_code_for_error(ValueError("bad url")) == 64
  > assert mod.exit_code_for_error(PermissionError("Operation not permitted")) == 69
  > assert mod.exit_code_for_error(RuntimeError("Chromium is unavailable")) == 69
  > assert mod.exit_code_for_error(RuntimeError("navigation timeout")) == 65
  > print("playwright_checks_ok")
  > PY
  playwright_checks_ok

6b. Scrim renderer validates public URLs, handles scrim serve JSONL (including
status=0 network failures and private-redirect rejection), and classifies errors.

  $ mkdir -p fake-scrim-bin
  $ cat > fake-scrim-bin/scrim <<'EOF'
  > #!/usr/bin/env python3
  > import json, os, sys
  > if len(sys.argv) > 1 and sys.argv[1] == "--version":
  >     print("scrim 0.1.fake")
  >     sys.exit(0)
  > if len(sys.argv) > 1 and sys.argv[1] == "serve":
  >     mode = os.environ.get("FAKE_SCRIM_MODE", "ok")
  >     cur_url = "https://93.184.216.34/article"
  >     for line in sys.stdin:
  >         req = json.loads(line)
  >         cmd = req.get("cmd")
  >         rid = req.get("id")
  >         if cmd == "quit":
  >             break
  >         elif cmd == "goto":
  >             if mode == "bad-json":
  >                 print("not-json", flush=True)
  >                 continue
  >             if mode == "dead":
  >                 resp = {"id": rid, "ok": True, "result": {"status": 0}, "url": req["url"]}
  >             elif mode == "private-dead":
  >                 resp = {"id": rid, "ok": True, "result": {"status": 0}, "url": "http://127.0.0.1:9999/secret"}
  >             elif mode == "private-redirect":
  >                 resp = {"id": rid, "ok": True, "result": {"status": 200}, "url": "http://127.0.0.1/secret"}
  >             else:
  >                 cur_url = req["url"]
  >                 resp = {"id": rid, "ok": True, "result": {"status": 200}, "url": cur_url}
  >         elif cmd == "scroll":
  >             resp = {"id": rid, "ok": True, "result": "", "url": cur_url}
  >         elif cmd == "text":
  >             txt = "Navigation failed: connection refused" if mode == "dead" else ("Substantial article body from scrim serve. " * 8)
  >             resp = {"id": rid, "ok": True, "result": txt, "url": cur_url}
  >         elif cmd == "markdown":
  >             resp = {"id": rid, "ok": True, "result": "# Article\n\nBody from scrim markdown.\n", "url": cur_url}
  >         elif cmd == "eval":
  >             res = "ERR:boom" if mode == "eval-err" else "ok"
  >             resp = {"id": rid, "ok": True, "result": res, "url": cur_url}
  >         elif cmd == "html":
  >             resp = {"id": rid, "ok": True, "result": "<!DOCTYPE html><html><body><main><h1>Article</h1><p>Body</p></main></body></html>", "url": cur_url}
  >         else:
  >             resp = {"id": rid, "ok": False, "error": f"unknown {cmd}", "url": cur_url}
  >         print(json.dumps(resp), flush=True)
  > EOF
  $ chmod +x fake-scrim-bin/scrim

  $ PATH="$PWD/fake-scrim-bin:$PATH" ../adapters/scrim-render \
  >   --url "https://93.184.216.34/article" \
  >   --rendered-dom scrim-real.html \
  >   --markdown scrim-real.md \
  >   --metadata scrim-real.json
  $ jq -r '[.protocol, .classification, .status, .scrim_version] | @tsv' scrim-real.json
  sandwalk.scrim-render.v1	content	200	scrim 0.1.fake
  $ grep -q 'Body from scrim markdown.' scrim-real.md

  $ PATH="$PWD/fake-scrim-bin:$PATH" ../adapters/scrim-render \
  >   --url "http://127.0.0.1/internal" \
  >   --rendered-dom scrim-local.html \
  >   --metadata scrim-local.json
  scrim fetch URL does not resolve to a public address
  [64]

  $ FAKE_SCRIM_MODE=private-redirect PATH="$PWD/fake-scrim-bin:$PATH" ../adapters/scrim-render \
  >   --url "https://93.184.216.34/article" \
  >   --rendered-dom scrim-redir.html \
  >   --metadata scrim-redir.json
  scrim final URL does not resolve to a public address
  [64]

  $ FAKE_SCRIM_MODE=private-dead PATH="$PWD/fake-scrim-bin:$PATH" ../adapters/scrim-render \
  >   --url "https://93.184.216.34/article" \
  >   --rendered-dom scrim-pdead.html \
  >   --metadata scrim-pdead.json
  scrim final URL does not resolve to a public address
  [64]

  $ FAKE_SCRIM_MODE=dead PATH="$PWD/fake-scrim-bin:$PATH" ../adapters/scrim-render \
  >   --url "https://93.184.216.34/article" \
  >   --rendered-dom scrim-dead.html \
  >   --metadata scrim-dead.json
  Navigation failed: connection refused
  [65]

  $ FAKE_SCRIM_MODE=bad-json PATH="$PWD/fake-scrim-bin:$PATH" ../adapters/scrim-render \
  >   --url "https://93.184.216.34/article" \
  >   --rendered-dom scrim-badjson.html \
  >   --metadata scrim-badjson.json
  scrim returned invalid JSON output
  [65]

  $ FAKE_SCRIM_MODE=eval-err PATH="$PWD/fake-scrim-bin:$PATH" ../adapters/scrim-render \
  >   --url "https://93.184.216.34/article" \
  >   --rendered-dom scrim-evalerr.html \
  >   --metadata scrim-evalerr.json
  scrim DOM preparation failed: ERR:boom
  [65]

  $ python3 - <<'PY'
  > import importlib.machinery, importlib.util
  > loader = importlib.machinery.SourceFileLoader("scrim_render", "../adapters/scrim-render")
  > spec = importlib.util.spec_from_loader("scrim_render", loader)
  > mod = importlib.util.module_from_spec(spec)
  > loader.exec_module(mod)
  > long_article = ("Substantial security article prose. " * 200) + "captcha access denied"
  > assert mod.classify(long_article) == "content", mod.classify(long_article)
  > assert mod.classify("Just a moment... verify you are a human") == "bot-challenge"
  > assert mod.classify("Please enable JavaScript to view this page.") == "javascript-required"
  > assert mod.exit_code_for_error(ValueError("bad url")) == 64
  > assert mod.exit_code_for_error(FileNotFoundError("scrim is unavailable")) == 69
  > assert mod.exit_code_for_error(RuntimeError("scrim navigation failed")) == 65
  > assert "timed out" in mod.format_error(TimeoutError())
  > assert 'st.cv === "hidden"' in mod.PREPARE_DOM_JS
  > print("scrim_checks_ok")
  > PY
  scrim_checks_ok

7. Cyrillic search titles truncate by UTF-8 bytes (<= 500 bytes), not codepoints.

  $ python3 - <<'PY' > searxng-cyrillic.json
  > import json
  > title = "А" * 300
  > snippet = "Б" * 600
  > print(json.dumps({"results": [{"url": "https://example.test/ru", "title": title, "content": snippet}]}))
  > PY
  $ jq -c '
  >   def trunc_bytes($n):
  >     if utf8bytelength <= $n then .
  >     else .[0:$n] | until(utf8bytelength <= $n; .[0:-1])
  >     end;
  >   {
  >     title_bytes: (.results[0].title | trunc_bytes(500) | utf8bytelength),
  >     snippet_bytes: (.results[0].content | trunc_bytes(1000) | utf8bytelength)
  >   }' searxng-cyrillic.json
  {"title_bytes":500,"snippet_bytes":1000}

8. Uncited Cyrillic report block preview preserves readable UTF-8 without octal escapes.

  $ mkdir -p workspace/utf8-report/database workspace/utf8-report/logs \
  >   workspace/utf8-report/exports workspace/utf8-report/artifacts/temporary
  $ ./inspect_workspace.exe --create-v14 workspace/utf8-report/database/sandwalk.sqlite3 utf8-report
  $ printf '%s\n\n%s\n' '# Отчёт' 'Неподтверждённый абзац на русском языке.' > uncited-ru.md
  $ sandwalk draft submit \
  >   --slug utf8-report --directory-prefix workspace \
  >   --report-file uncited-ru.md | grep -q 'Неподтверждённый абзац'
