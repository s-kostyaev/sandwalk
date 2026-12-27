  $ PATH="$PWD/fakes:$PATH" ../adapters/ddgr-search <<'EOF'
  > {"protocol":"sandwalk.search.v1","query":"small topic","limit":1}
  > EOF
  {"protocol":"sandwalk.search-results.v1","adapter":{"name":"ddgr","protocol_version":1},"results":[{"url":"https://example.test/primary","title":"Primary result","snippet":"A deterministic search result."}]}

An inherited nonexistent TMPDIR falls back to the system temporary directory.

  $ TMPDIR="$PWD/does-not-exist" PATH="$PWD/fakes:$PATH" \
  >   ../adapters/ddgr-search <<'EOF'
  > {"protocol":"sandwalk.search.v1","query":"small topic","limit":1}
  > EOF
  {"protocol":"sandwalk.search-results.v1","adapter":{"name":"ddgr","protocol_version":1},"results":[{"url":"https://example.test/primary","title":"Primary result","snippet":"A deterministic search result."}]}

ddgr diagnostics with an empty result set are adapter failures.

  $ DDGR_FORCE_FAILURE=1 PATH="$PWD/fakes:$PATH" \
  >   ../adapters/ddgr-search >/dev/null <<'EOF'
  > {"protocol":"sandwalk.search.v1","query":"small topic","limit":1}
  > EOF
  network unavailable
  [69]

SearXNG search uses the JSON API, filters non-web locators, and returns only
sanitized active-service metadata.

  $ SANDWALK_SEARXNG_ENDPOINT=http://127.0.0.1:18888 \
  > SANDWALK_SEARXNG_MODE=managed \
  > SANDWALK_SEARXNG_IMAGE_DIGEST=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa \
  > SANDWALK_SEARXNG_PROFILE=research-v1 \
  > SANDWALK_SEARXNG_CONFIG_SHA256=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
  > PATH="$PWD/fakes:$PATH" ../adapters/searxng-search <<'EOF' | \
  > jq -c '{adapter, results}'
  > {"protocol":"sandwalk.search.v1","query":"typed agents","limit":2}
  > EOF
  {"adapter":{"name":"searxng","protocol_version":1,"search_profile":"research-v1","profile":"research-v1","mode":"managed","image_digest":"sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","config_sha256":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","endpoint_origin":"http://127.0.0.1:18888","unresponsive_engines":["example-engine"]},"results":[{"url":"https://example.test/searxng","title":"SearXNG result","snippet":"Bounded result content."}]}

The adapter does not fall back when SearXNG fails.

  $ SEARXNG_FAKE_FAILURE=1 \
  > SANDWALK_SEARXNG_ENDPOINT=http://127.0.0.1:18888 \
  > SANDWALK_SEARXNG_MODE=managed \
  > SANDWALK_SEARXNG_IMAGE_DIGEST=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa \
  > SANDWALK_SEARXNG_PROFILE=research-v1 \
  > SANDWALK_SEARXNG_CONFIG_SHA256=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
  > PATH="$PWD/fakes:$PATH" ../adapters/searxng-search >/dev/null <<'EOF'
  > {"protocol":"sandwalk.search.v1","query":"typed agents","limit":1}
  > EOF
  simulated SearXNG failure
  [69]

Texiq search collapses repeated matches in one Info node into a provenance-owned
node locator.

  $ mkdir -p info-fixture
  $ printf '%s\n' 'Fixture Info source.' > info-fixture/ellama.info
  $ TEXIQ_FAKE_SOURCE="$PWD/info-fixture/ellama.info" PATH="$PWD/fakes:$PATH" \
  >   ../adapters/texiq-search <<'EOF' | \
  >   jq -r '[.adapter.name, (.results | length), .results[0].title, (.results[0].url | startswith("info://texiq/"))] | @tsv'
  > {"protocol":"sandwalk.search.v1","query":"blueprint","limit":2}
  > EOF
  texiq	2	ellama — Blueprints and Community Prompts	true

Texiq fetch extracts only the selected node as plain text and retains its Info
metadata and source file.

  $ info_url=$(TEXIQ_FAKE_SOURCE="$PWD/info-fixture/ellama.info" \
  >   PATH="$PWD/fakes:$PATH" ../adapters/texiq-search <<'EOF' | \
  >   jq -r '.results[0].url'
  > {"protocol":"sandwalk.search.v1","query":"blueprint","limit":1}
  > EOF
  > )
  $ mkdir texiq-output
  $ PATH="$PWD/fakes:$PATH" ../adapters/texiq-fetch <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"$info_url","output_directory":"texiq-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"texiq-output/manifest.json"}

  $ cat texiq-output/document.txt
  2.9 Blueprints and Community Prompts
  Blueprints are reusable prompt templates with variables.

  $ jq -r '[.adapter.name, .adapter.extraction_profile, .artifacts.document, .artifacts.metadata, .document_media_type, .queryability_check.tool] | @tsv' \
  >   texiq-output/manifest.json
  texiq	exact-info-node-text-v1	document.txt	node.json	text/plain	rg

  $ test -s texiq-output/original/ellama.info

  $ mkdir fetch-output
  $ PANDOC_TEST_LOG="$PWD/curl-pandoc.log" MQ_TEST_LOG="$PWD/mq.log" PATH="$PWD/fakes:$PATH" \
  >   ../adapters/curl-pandoc-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/start","output_directory":"fetch-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"fetch-output/manifest.json"}

  $ grep -q 'web-html-filter\.lua' curl-pandoc.log
  $ jq -e '.adapter.filter_sha256 | test("^[0-9a-f]{64}$")' fetch-output/manifest.json >/dev/null

  $ cat fetch-output/document.md
  # Fetched title
  
  Queryable body.

  $ cat mq.log
  fetch-output/document.md|.tree

  $ jq -c '{protocol, requested_url, final_url, redirect_count, http, queryability_check}' \
  >   fetch-output/manifest.json
  {"protocol":"sandwalk.fetch-manifest.v1","requested_url":"https://example.test/start","final_url":"https://example.test/final","redirect_count":1,"http":{"status":200,"content_type":"text/html","request_accept":"text/markdown, text/html;q=0.9, application/pdf;q=0.8","headers_artifact":"headers.txt"},"queryability_check":{"tool":"mq","query":".tree","ok":true}}

  $ jq -r '.adapter.extraction_profile' fetch-output/manifest.json
  html-to-gfm-no-raw-html-v1

Server-provided Markdown bypasses pandoc.

  $ mkdir markdown-output
  $ CURL_FAKE_MARKDOWN=1 PANDOC_FORCE_FAILURE=1 \
  >   MQ_TEST_LOG="$PWD/mq.log" PATH="$PWD/fakes:$PATH" \
  >   ../adapters/curl-pandoc-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/markdown","output_directory":"markdown-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"markdown-output/manifest.json"}

  $ cmp markdown-output/original markdown-output/document.md

  $ jq -r '[.http.content_type, .adapter.extraction_profile] | @tsv' \
  >   markdown-output/manifest.json
  text/markdown; charset=utf-8	server-markdown-direct-v1

The manifest is not published when mq cannot query the Markdown.

  $ mkdir rejected-output
  $ MQ_TEST_LOG="$PWD/mq.log" MQ_FORCE_FAILURE=1 PATH="$PWD/fakes:$PATH" \
  >   ../adapters/curl-pandoc-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/rejected","output_directory":"rejected-output"}
  > EOF
  [1]

  $ test ! -e rejected-output/manifest.json

Scrim fetch publishes the rendered DOM, scrim metadata, and normalized Markdown
through the ordinary fetch protocol.

  $ mkdir scrim-output
  $ PANDOC_TEST_LOG="$PWD/scrim-pandoc.log" SCRIM_TEST_LOG="$PWD/scrim.log" PATH="$PWD/fakes:$PATH" \
  >   ../adapters/scrim-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/application","output_directory":"scrim-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"scrim-output/manifest.json"}

  $ grep -q 'web-html-filter\.lua' scrim-pandoc.log
  $ jq -r '[.adapter.name, .adapter.extraction_profile, (.adapter.filter_sha256 | test("^[0-9a-f]{64}$")), .browser.classification, .artifacts.rendered_dom, .queryability_check.ok] | @tsv' scrim-output/manifest.json
  scrim	scrim-rendered-dom-to-gfm-no-raw-html-v1	true	content	rendered-dom.html	true

  $ cat scrim.log
  https://example.test/application

Scrim challenge, login, javascript-required, and HTTP-error classifications
fail before publishing a manifest.

  $ mkdir scrim-challenge-output
  $ SCRIM_FAKE_CLASSIFICATION=bot-challenge PATH="$PWD/fakes:$PATH" \
  >   ../adapters/scrim-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/challenge","output_directory":"scrim-challenge-output"}
  > EOF
  scrim result classified as bot-challenge
  [65]

  $ test ! -e scrim-challenge-output/manifest.json

  $ mkdir scrim-forbidden-output
  $ SCRIM_FAKE_STATUS=403 PATH="$PWD/fakes:$PATH" \
  >   ../adapters/scrim-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/forbidden","output_directory":"scrim-forbidden-output"}
  > EOF
  scrim result classified as bot-challenge
  [65]

  $ test ! -e scrim-forbidden-output/manifest.json

  $ mkdir scrim-network-error-output
  $ SCRIM_FAKE_STATUS=0 PATH="$PWD/fakes:$PATH" \
  >   ../adapters/scrim-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/dead","output_directory":"scrim-network-error-output"}
  > EOF
  scrim result classified as network-error
  [65]

  $ test ! -e scrim-network-error-output/manifest.json

When Pandoc collapses rendered HTML into `[TABLE]`, scrim-fetch falls back to
scrim's native Markdown when available and rejects degraded output otherwise.

  $ mkdir scrim-degraded-fallback-output
  $ PANDOC_FAKE_TABLE_DEGRADATION=1 PATH="$PWD/fakes:$PATH" \
  >   ../adapters/scrim-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/table-layout","output_directory":"scrim-degraded-fallback-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"scrim-degraded-fallback-output/manifest.json"}

  $ jq -r '[.adapter.extraction_profile, .browser.normalization_fallback] | @tsv' scrim-degraded-fallback-output/manifest.json
  scrim-native-markdown-fallback-v1	pandoc-degraded-to-scrim-markdown

  $ grep -q 'scrim native markdown fallback' scrim-degraded-fallback-output/document.md

  $ mkdir scrim-degraded-no-fallback-output
  $ PANDOC_FAKE_TABLE_DEGRADATION=1 SCRIM_FAKE_NO_MARKDOWN=1 PATH="$PWD/fakes:$PATH" \
  >   ../adapters/scrim-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/table-layout","output_directory":"scrim-degraded-no-fallback-output"}
  > EOF
  scrim fetch pandoc normalization degraded with no usable markdown fallback
  [65]

  $ test ! -e scrim-degraded-no-fallback-output/manifest.json

Degraded native Markdown fallbacks and whitespace-only Pandoc output are also
rejected.

  $ mkdir scrim-degraded-bad-fallback-output
  $ PANDOC_FAKE_TABLE_DEGRADATION=1 SCRIM_FAKE_DEGRADED_MARKDOWN=1 PATH="$PWD/fakes:$PATH" \
  >   ../adapters/scrim-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/table-layout","output_directory":"scrim-degraded-bad-fallback-output"}
  > EOF
  scrim fetch pandoc normalization degraded with no usable markdown fallback
  [65]

  $ mkdir scrim-whitespace-output
  $ PANDOC_FAKE_WHITESPACE=1 SCRIM_FAKE_NO_MARKDOWN=1 PATH="$PWD/fakes:$PATH" \
  >   ../adapters/scrim-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/blank","output_directory":"scrim-whitespace-output"}
  > EOF
  scrim fetch pandoc normalization degraded with no usable markdown fallback
  [65]

Playwright fetch also rejects degraded Pandoc `[TABLE]` and whitespace-only
collapses before publishing a manifest.

  $ mkdir browser-degraded-output
  $ PANDOC_FAKE_TABLE_DEGRADATION=1 PATH="$PWD/fakes:$PATH" \
  >   ../adapters/playwright-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/table-layout","output_directory":"browser-degraded-output"}
  > EOF
  browser fetch pandoc normalization degraded
  [65]

  $ test ! -e browser-degraded-output/manifest.json

  $ mkdir browser-whitespace-output
  $ PANDOC_FAKE_WHITESPACE=1 PATH="$PWD/fakes:$PATH" \
  >   ../adapters/playwright-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/blank","output_directory":"browser-whitespace-output"}
  > EOF
  browser fetch pandoc normalization degraded
  [65]

Playwright fetch publishes the rendered DOM, browser metadata, and normalized
Markdown through the ordinary fetch protocol.

  $ mkdir browser-output
  $ PANDOC_TEST_LOG="$PWD/playwright-pandoc.log" PLAYWRIGHT_TEST_LOG="$PWD/playwright.log" PATH="$PWD/fakes:$PATH" \
  >   ../adapters/playwright-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/application","output_directory":"browser-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"browser-output/manifest.json"}

  $ grep -q 'web-html-filter\.lua' playwright-pandoc.log
  $ jq -r '[.adapter.name, .adapter.extraction_profile, (.adapter.filter_sha256 | test("^[0-9a-f]{64}$")), .browser.classification, .artifacts.rendered_dom, .queryability_check.ok] | @tsv' browser-output/manifest.json
  playwright	playwright-rendered-dom-to-gfm-no-raw-html-v1	true	content	rendered-dom.html	true

  $ cat playwright.log
  https://example.test/application

Browser challenge, login, and paywall classifications fail before publishing a
manifest.

  $ mkdir browser-challenge-output
  $ PLAYWRIGHT_FAKE_CLASSIFICATION=bot-challenge PATH="$PWD/fakes:$PATH" \
  >   ../adapters/playwright-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/challenge","output_directory":"browser-challenge-output"}
  > EOF
  browser result classified as bot-challenge
  [65]

  $ test ! -e browser-challenge-output/manifest.json

  $ mkdir browser-forbidden-output
  $ PLAYWRIGHT_FAKE_STATUS=403 PATH="$PWD/fakes:$PATH" \
  >   ../adapters/playwright-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/forbidden","output_directory":"browser-forbidden-output"}
  > EOF
  browser result classified as bot-challenge
  [65]

  $ test ! -e browser-forbidden-output/manifest.json

The default web dispatcher keeps a successful static curl result without
starting scrim or Chromium.

  $ mkdir web-static-output
  $ SCRIM_TEST_LOG="$PWD/static-scrim.log" \
  >   PLAYWRIGHT_TEST_LOG="$PWD/static-playwright.log" PATH="$PWD/fakes:$PATH" \
  >   ../adapters/web-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/static","output_directory":"web-static-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"web-static-output/manifest.json"}

  $ jq -r '[.adapter.name, (.fallback // null)] | @tsv' web-static-output/manifest.json
  curl-pandoc	

  $ test ! -e static-scrim.log
  $ test ! -e static-playwright.log

Substantial static articles whose raw HTML includes inline CAPTCHA widgets,
embedded mount points, or noscript notices stay on curl-pandoc without falling
back to scrim or Chromium.

  $ mkdir web-static-widgets-output
  $ CURL_FAKE_STATIC_WITH_WIDGETS=1 PANDOC_FAKE_LARGE_DOCUMENT=1 \
  >   SCRIM_TEST_LOG="$PWD/widgets-scrim.log" \
  >   PLAYWRIGHT_TEST_LOG="$PWD/widgets-playwright.log" \
  >   PATH="$PWD/fakes:$PATH" ../adapters/web-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/article-with-widgets","output_directory":"web-static-widgets-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"web-static-widgets-output/manifest.json"}

  $ jq -r '[.adapter.name, (.fallback // null)] | @tsv' web-static-widgets-output/manifest.json
  curl-pandoc	

  $ test ! -e widgets-scrim.log
  $ test ! -e widgets-playwright.log

Bot challenges and HTML application shells fall back to scrim first without
starting Chromium and record the typed reason in the selected manifest.

  $ mkdir web-challenge-output
  $ CURL_FAKE_CHALLENGE=1 SCRIM_TEST_LOG="$PWD/challenge-scrim.log" \
  >   PLAYWRIGHT_TEST_LOG="$PWD/challenge-playwright.log" \
  >   PATH="$PWD/fakes:$PATH" ../adapters/web-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/challenge","output_directory":"web-challenge-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"web-challenge-output/manifest.json"}

  $ jq -r '[.adapter.name, .fallback.from, .fallback.to, .fallback.reason, .fallback.attempts] | @tsv' web-challenge-output/manifest.json
  scrim	curl-pandoc	scrim	bot-challenge	2

  $ wc -l < challenge-scrim.log | tr -d ' '
  1

  $ test ! -e challenge-playwright.log

  $ mkdir web-shell-output
  $ CURL_FAKE_DYNAMIC_SHELL=1 PATH="$PWD/fakes:$PATH" \
  >   ../adapters/web-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/application","output_directory":"web-shell-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"web-shell-output/manifest.json"}

  $ jq -r '[.adapter.name, .fallback.reason, .fallback.attempts] | @tsv' web-shell-output/manifest.json
  scrim	html-application-shell	2

When scrim is unavailable or hits a recoverable browser condition, web-fetch
escalates once to ixprobe by default and records the three-step fallback chain.

  $ mkdir web-escalate-ixprobe-output
  $ CURL_FAKE_CHALLENGE=1 SCRIM_FAKE_CLASSIFICATION=bot-challenge \
  >   IXPROBE_TEST_LOG="$PWD/escalate-ixprobe.log" \
  >   PLAYWRIGHT_TEST_LOG="$PWD/escalate-ixprobe-pw.log" \
  >   PATH="$PWD/fakes:$PATH" ../adapters/web-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/challenge","output_directory":"web-escalate-ixprobe-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"web-escalate-ixprobe-output/manifest.json"}

  $ jq -r '[.adapter.name, .fallback.from, .fallback.via, .fallback.to, .fallback.reason, .fallback.attempts] | @tsv' web-escalate-ixprobe-output/manifest.json
  ixprobe	curl-pandoc	scrim	ixprobe	bot-challenge	3

  $ wc -l < escalate-ixprobe.log | tr -d ' '
  1

  $ test ! -e escalate-ixprobe-pw.log

When browser_session or browser_headed is set, web-fetch routes directly to
sandwalk-fetch-ixprobe (skipping curl and scrim) and records session/headed in
the manifest.

  $ mkdir web-ixprobe-session-output
  $ IXPROBE_TEST_LOG="$PWD/direct-ixprobe.log" \
  >   SCRIM_TEST_LOG="$PWD/direct-scrim.log" \
  >   PATH="$PWD/fakes:$PATH" ../adapters/web-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/members","output_directory":"web-ixprobe-session-output","browser_session":"reddit-play","browser_headed":true}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"web-ixprobe-session-output/manifest.json"}

  $ jq -r '[.adapter.name, .browser.session, .browser.headed, (.fallback // null)] | @tsv' web-ixprobe-session-output/manifest.json
  ixprobe	reddit-play	true	

  $ cat direct-ixprobe.log
  https://example.test/members	session=reddit-play	headed=true	public=true	media=true

  $ test ! -e direct-scrim.log

Ixprobe login-wall and headless bot-challenge classifications surface
actionable handoff/headed hints before publishing a manifest.

  $ mkdir ixprobe-login-output
  $ IXPROBE_FAKE_CLASSIFICATION=login-wall PATH="$PWD/fakes:$PATH" \
  >   ../adapters/ixprobe-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/account","output_directory":"ixprobe-login-output","browser_session":"my-site"}
  > EOF
  ixprobe result classified as login-wall (sign in via `ixprobe handoff --session my-site --url https://example.test/account` and retry with --browser-session my-site)
  [65]

  $ mkdir ixprobe-challenge-output
  $ IXPROBE_FAKE_CLASSIFICATION=bot-challenge PATH="$PWD/fakes:$PATH" \
  >   ../adapters/ixprobe-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/protected","output_directory":"ixprobe-challenge-output"}
  > EOF
  ixprobe result classified as bot-challenge (retry with --headed)
  [65]

When ixprobe is unavailable, web-fetch falls back to Playwright and records the
three-step fallback chain.

  $ mkdir web-escalate-challenge-output
  $ CURL_FAKE_CHALLENGE=1 SCRIM_FAKE_CLASSIFICATION=bot-challenge \
  >   IXPROBE_FAKE_UNAVAILABLE=1 \
  >   PLAYWRIGHT_TEST_LOG="$PWD/escalate-playwright.log" \
  >   PATH="$PWD/fakes:$PATH" ../adapters/web-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/challenge","output_directory":"web-escalate-challenge-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"web-escalate-challenge-output/manifest.json"}

  $ jq -r '[.adapter.name, .fallback.from, .fallback.via, .fallback.to, .fallback.reason, .fallback.attempts] | @tsv' web-escalate-challenge-output/manifest.json
  playwright	curl-pandoc	scrim	playwright	bot-challenge	3

  $ wc -l < escalate-playwright.log | tr -d ' '
  1

  $ mkdir web-escalate-unavailable-output
  $ CURL_FAKE_DYNAMIC_SHELL=1 SCRIM_FAKE_UNAVAILABLE=1 \
  >   IXPROBE_FAKE_UNAVAILABLE=1 \
  >   PATH="$PWD/fakes:$PATH" ../adapters/web-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/application","output_directory":"web-escalate-unavailable-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"web-escalate-unavailable-output/manifest.json"}

  $ jq -r '[.adapter.name, .fallback.via, .fallback.to, .fallback.attempts] | @tsv' web-escalate-unavailable-output/manifest.json
  playwright	scrim	playwright	3

Scrim login-wall, paywall, and contract rejections never escalate to Playwright.

  $ mkdir web-scrim-login-output
  $ CURL_FAKE_CHALLENGE=1 SCRIM_FAKE_CLASSIFICATION=login-wall \
  >   PLAYWRIGHT_TEST_LOG="$PWD/login-playwright.log" \
  >   PATH="$PWD/fakes:$PATH" ../adapters/web-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/login","output_directory":"web-scrim-login-output"}
  > EOF
  fallback scrim: scrim result classified as login-wall
  [65]

  $ test ! -e login-playwright.log

  $ mkdir web-scrim-paywall-output
  $ CURL_FAKE_CHALLENGE=1 SCRIM_FAKE_CLASSIFICATION=paywall \
  >   PLAYWRIGHT_TEST_LOG="$PWD/paywall-playwright.log" \
  >   PATH="$PWD/fakes:$PATH" ../adapters/web-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/paywall","output_directory":"web-scrim-paywall-output"}
  > EOF
  fallback scrim: scrim result classified as paywall
  [65]

  $ test ! -e paywall-playwright.log

  $ mkdir web-scrim-contract-output
  $ CURL_FAKE_CHALLENGE=1 SCRIM_FAKE_CONTRACT_ERROR=1 \
  >   PLAYWRIGHT_TEST_LOG="$PWD/contract-playwright.log" \
  >   PATH="$PWD/fakes:$PATH" ../adapters/web-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/private","output_directory":"web-scrim-contract-output"}
  > EOF
  fallback scrim: scrim fetch URL does not resolve to a public address
  [64]

  $ test ! -e contract-playwright.log

When scrim is unavailable and Playwright fails with a target error, web-fetch
reports `fallback scrim: unavailable` so Sandwalk preserves Playwright's target
domain rather than misclassifying it as environment.

  $ mkdir web-no-scrim-pw-target-output
  $ CURL_FAKE_CHALLENGE=1 SCRIM_FAKE_UNAVAILABLE=1 \
  >   IXPROBE_FAKE_UNAVAILABLE=1 \
  >   PLAYWRIGHT_FAKE_CLASSIFICATION=bot-challenge \
  >   PATH="$PWD/fakes:$PATH" ../adapters/web-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/challenge","output_directory":"web-no-scrim-pw-target-output"}
  > EOF
  fallback scrim: unavailable
  fallback playwright: browser result classified as bot-challenge
  [65]

When both scrim and Playwright are unavailable for a bot-challenge, web-fetch
rejects the challenge instead of publishing the curl result.

  $ mkdir web-challenge-no-browsers-output
  $ CURL_FAKE_CHALLENGE=1 SCRIM_FAKE_UNAVAILABLE=1 \
  >   IXPROBE_FAKE_UNAVAILABLE=1 \
  >   PLAYWRIGHT_FAKE_UNAVAILABLE=1 \
  >   PATH="$PWD/fakes:$PATH" ../adapters/web-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/challenge","output_directory":"web-challenge-no-browsers-output"}
  > EOF
  fallback scrim: scrim is unavailable; install it with `brew install strelov1/scrim/scrim`
  fallback playwright: Chromium is unavailable; run `uv run --with playwright==1.65.2 playwright install chromium`
  [69]

  $ test ! -e web-challenge-no-browsers-output/manifest.json

When scrim runs and fails with a target error while Playwright is unavailable,
web-fetch preserves scrim's target exit status instead of blaming Chromium.

  $ mkdir web-scrim-target-no-pw-output
  $ CURL_FAKE_CHALLENGE=1 SCRIM_FAKE_CLASSIFICATION=bot-challenge \
  >   IXPROBE_FAKE_UNAVAILABLE=1 \
  >   PLAYWRIGHT_FAKE_UNAVAILABLE=1 \
  >   PATH="$PWD/fakes:$PATH" ../adapters/web-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/challenge","output_directory":"web-scrim-target-no-pw-output"}
  > EOF
  fallback scrim: scrim result classified as bot-challenge
  fallback playwright: unavailable
  [65]

When both scrim and Playwright are unavailable for an html-application-shell,
web-fetch falls back to publishing the curl result.

  $ mkdir web-shell-no-browsers-output
  $ CURL_FAKE_DYNAMIC_SHELL=1 SCRIM_FAKE_UNAVAILABLE=1 \
  >   IXPROBE_FAKE_UNAVAILABLE=1 \
  >   PLAYWRIGHT_FAKE_UNAVAILABLE=1 \
  >   PATH="$PWD/fakes:$PATH" ../adapters/web-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/application","output_directory":"web-shell-no-browsers-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"web-shell-no-browsers-output/manifest.json"}

  $ jq -r '.adapter.name' web-shell-no-browsers-output/manifest.json
  curl-pandoc

A non-PDF primary adapter failure can fall back, while a PDF failure never
starts scrim or Chromium.

  $ mkdir web-failure-output
  $ CURL_FORCE_FAILURE=1 PATH="$PWD/fakes:$PATH" ../adapters/web-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/article","output_directory":"web-failure-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"web-failure-output/manifest.json"}

  $ jq -r '[.adapter.name, .fallback.reason] | @tsv' web-failure-output/manifest.json
  scrim	primary-adapter-failed

  $ mkdir web-pdf-failure-output
  $ CURL_FAKE_PDF_FAILURE=1 SCRIM_TEST_LOG="$PWD/pdf-scrim.log" \
  >   PLAYWRIGHT_TEST_LOG="$PWD/pdf-playwright.log" \
  >   PATH="$PWD/fakes:$PATH" ../adapters/web-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/paper.pdf","output_directory":"web-pdf-failure-output"}
  > EOF
  simulated PDF normalization failure
  [65]

  $ test ! -e pdf-scrim.log
  $ test ! -e pdf-playwright.log

YouTube snapshots use source-provided chapters as Markdown structure.

  $ mkdir youtube-chapters-output
  $ PATH="$PWD/fakes:$PATH" ../adapters/youtube-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://www.youtube.com/watch?v=chapter-test","output_directory":"youtube-chapters-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"youtube-chapters-output/manifest.json"}

  $ jq -r '[.artifacts.document, .document_media_type, .youtube.caption_kind, .youtube.chapter_count, .queryability_check.tool] | @tsv' \
  >   youtube-chapters-output/manifest.json
  document.md	text/markdown	manual	2	mq

  $ grep '^## ' youtube-chapters-output/document.md
  ## [00:00] Introduction
  ## [01:00] Main result

  $ grep -F 'youtube.com/watch?v=chapter-test&t=70s' \
  >   youtube-chapters-output/document.md
  [01:10](https://www.youtube.com/watch?v=chapter-test&t=70s) The main result follows. The conclusion is bounded.

Without source chapters the same constructor publishes plain text and no
Markdown alias.

  $ mkdir youtube-flat-output
  $ PATH="$PWD/fakes:$PATH" ../adapters/youtube-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://youtu.be/flat-test","output_directory":"youtube-flat-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"youtube-flat-output/manifest.json"}

  $ jq -r '[.artifacts.document, .document_media_type, .youtube.caption_kind, .youtube.chapter_count, .queryability_check.tool] | @tsv' \
  >   youtube-flat-output/manifest.json
  transcript.txt	text/plain	automatic	0	rg

  $ find youtube-flat-output -maxdepth 1 -type f -exec basename {} \; | sort
  blocks.jsonl
  captions.json3
  manifest.json
  metadata.json
  transcript.txt

  $ grep '^#' youtube-flat-output/transcript.txt
  [1]

Remote PDFs are normalized by the same pinned Docling profile as local PDFs.

  $ mkdir remote-pdf-output
  $ CURL_FAKE_PDF=1 DOCLING_TEST_LOG="$PWD/remote-docling.log" \
  >   PATH="$PWD/fakes:$PATH" ../adapters/curl-pandoc-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://example.test/paper.pdf","output_directory":"remote-pdf-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"remote-pdf-output/manifest.json"}

  $ jq -r '[.adapter.name, .adapter.extraction_profile, .artifacts.structure, .http.content_type] | @tsv' \
  >   remote-pdf-output/manifest.json
  curl-docling	standard-native-hierarchy-bookmark-095-v2	document.json	application/pdf

  $ cat remote-pdf-output/document.md
  # Architecture Notes
  
  ## Adapter protocol
  
  Typed adapter architecture.

arXiv keeps the exact-version PDF for readers while normalizing the article
container from HTML.

  $ mkdir arxiv-output
  $ CURL_FAKE_ARXIV=1 CURL_TEST_LOG="$PWD/arxiv-curl.log" \
  >   PATH="$PWD/fakes:$PATH" ../adapters/curl-pandoc-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://arxiv.org/abs/2402.07630","output_directory":"arxiv-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"arxiv-output/manifest.json"}

  $ jq -r '[.adapter.name, .final_url, .arxiv.normalization_source, .artifacts.pdf] | @tsv' \
  >   arxiv-output/manifest.json
  arxiv-html	https://arxiv.org/abs/2402.07630v3	html	source.pdf

  $ file arxiv-output/source.pdf | sed 's/.*: //'
  PDF document, version 1.7

  $ cat arxiv-curl.log
  https://arxiv.org/html/2402.07630|text/html
  https://arxiv.org/pdf/2402.07630v3|application/pdf

An unavailable or structurally rejected arXiv HTML representation falls back
to the already downloaded PDF without losing it as a reader artifact.

  $ mkdir arxiv-fallback-output
  $ CURL_FAKE_ARXIV=1 CURL_FAKE_ARXIV_HTML_FAILURE=1 \
  >   PATH="$PWD/fakes:$PATH" ../adapters/curl-pandoc-fetch <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://arxiv.org/abs/2402.07630v3","output_directory":"arxiv-fallback-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"arxiv-fallback-output/manifest.json"}

  $ jq -r '[.adapter.name, .arxiv.normalization_source, .arxiv.fallback_reason, .artifacts.pdf] | @tsv' \
  >   arxiv-fallback-output/manifest.json
  arxiv-pdf-docling	pdf	html-unavailable-or-quality-gate	source.pdf

  $ test -s arxiv-fallback-output/source.pdf
  $ test ! -e arxiv-fallback-output/original

The reader PDF is mandatory; a partial HTML-only snapshot is never published.

  $ mkdir arxiv-missing-pdf-output
  $ CURL_FAKE_ARXIV=1 CURL_FAKE_ARXIV_PDF_FAILURE=1 \
  >   PATH="$PWD/fakes:$PATH" ../adapters/curl-pandoc-fetch >/dev/null <<'EOF'
  > {"protocol":"sandwalk.fetch.v1","url":"https://arxiv.org/abs/2402.07630v3","output_directory":"arxiv-missing-pdf-output"}
  > EOF
  arXiv PDF unavailable
  [22]

  $ test ! -e arxiv-missing-pdf-output/manifest.json

Local discovery emits bounded file locators without consulting ~/.ugrep.

  $ mkdir -p "local documents"
  $ touch "local documents/Architecture Notes.pdf"
  $ PATH="$PWD/fakes:$PATH" ../adapters/ugrep-search <<EOF \
  > | sed "s#file://$PWD#file://ROOT#"
  > {"protocol":"sandwalk.search.v1","query":"adapter architecture","limit":1,"source_root":"$PWD/local documents"}
  > EOF
  {"protocol":"sandwalk.search-results.v1","adapter":{"name":"ugrep+","protocol_version":1,"search_profile":"fixed-string-recursive-sorted-v1"},"results":[{"url":"file://ROOT/local%20documents/Architecture%20Notes.pdf","title":"Architecture Notes.pdf","snippet":"Typed adapter architecture Adapter protocol details"}]}

Local file fetch preserves ordinary source text as a plain-text primary
artifact, even when the file is not named *.txt.

  $ cat > "local documents/source.el" <<'EOF'
  > (defun sandwalk-example ()
  >   "Plain source evidence."
  >   t)
  > EOF
  $ PATH="$PWD/fakes:$PATH" ../adapters/file-fetch <<EOF \
  > | sed "s#file://$PWD#file://ROOT#"
  > {"protocol":"sandwalk.fetch.v1","url":"file://$PWD/local%20documents/source.el","source_root":"$PWD/local documents","output_directory":"file-text-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"file-text-output/manifest.json"}

  $ jq -r '[.adapter.name, .adapter.extraction_profile, .artifacts.document, .document_media_type, .queryability_check.tool] | @tsv' \
  >   file-text-output/manifest.json
  file-text	plain-text-mime-v1	document.el	text/plain	rg

  $ cat file-text-output/document.el
  (defun sandwalk-example ()
    "Plain source evidence."
    t)

Rich local document formats are delegated to Docling before plain-text
classification, so ASCII-looking RTF is not treated as source text.

  $ printf '{\\rtf1\\ansi Rich text evidence.}\n' > "local documents/Rich.rtf"
  $ PATH="$PWD/fakes:$PATH" ../adapters/file-fetch <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"file://$PWD/local%20documents/Rich.rtf","source_root":"$PWD/local documents","output_directory":"file-rich-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"file-rich-output/manifest.json"}

  $ jq -r '[.adapter.name, .artifacts.document, .document_media_type, .queryability_check.tool] | @tsv' \
  >   file-rich-output/manifest.json
  docling	document.md	text/markdown	mq

Docling fetch uses the pinned non-LLM hierarchy profile and retains quality
metrics alongside the structured source model.

  $ mkdir docling-output
  $ DOCLING_TEST_LOG="$PWD/docling.log" PATH="$PWD/fakes:$PATH" \
  >   ../adapters/docling-fetch <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"file://$PWD/local%20documents/Architecture%20Notes.pdf","source_root":"$PWD/local documents","output_directory":"docling-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"docling-output/manifest.json"}

  $ cat docling-output/document.md
  # Architecture Notes
  
  ## Adapter protocol
  
  Typed adapter architecture.

  $ jq -r '[.artifacts.structure, .artifacts.quality, .adapter.extraction_profile, .queryability_check.ok] | @tsv' \
  >   docling-output/manifest.json
  document.json	quality.json	standard-native-hierarchy-bookmark-095-v2	true

  $ jq -r '[.heading_count, .top_level_bookmarks.coverage, (.warnings | length)] | @tsv' \
  >   docling-output/quality.json
  2	1.0	0

Normalization reads the retained extension-preserving original directly, and
the explicit profile is removed.

  $ sed "s#$PWD#ROOT#g" docling.log
  docling-output/original/Architecture Notes.pdf|docling-output/docling-profile.json

  $ test -f "docling-output/original/Architecture Notes.pdf"
  $ test ! -e docling-output/docling-profile.json

X-Berg remains an explicit fast adapter, uses the current v1 profile without
ambient config or result caches, and retains structure plus quality metrics.

  $ mkdir local-output
  $ XBERG_TEST_LOG="$PWD/xberg.log" PATH="$PWD/fakes:$PATH" \
  >   ../adapters/xberg-fetch <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"file://$PWD/local%20documents/Architecture%20Notes.pdf","source_root":"$PWD/local documents","output_directory":"local-output"}
  > EOF
  {"protocol":"sandwalk.fetch-result.v1","manifest":"local-output/manifest.json"}

  $ cat local-output/document.md
  # Architecture Notes
  
  ## Adapter protocol
  
  Typed adapter architecture.

  $ jq -r '[.artifacts.structure, .artifacts.quality, .adapter.extraction_profile, .queryability_check.ok] | @tsv' \
  >   local-output/manifest.json
  document.json	quality.json	markdown-hierarchy-tables-tesseract-v2	true

  $ jq -r '[.structured_heading_count, .markdown_heading_count, .structured_table_count, .synthetic_root_heading, (.warnings | length)] | @tsv' \
  >   local-output/quality.json
  2	2	0	false	0

  $ cat xberg.log
  {"include_document_structure":true,"output_format":"markdown","pdf_options":{"extract_images":false,"extract_tables":true,"hierarchy":{"enabled":true,"include_bbox":true,"k_clusters":6},"ocr_inline_images":false,"reading_order":false},"use_layout_for_markdown":false}
  no-cache=true

  $ jq -r '.result.document.nodes[] | [.content.node_type, (.content.level // 0)] | @tsv' \
  >   local-output/document.json
  title	0
  heading	2
  paragraph	0

  $ test ! -e "local-output/input-Architecture Notes.pdf"

Retained source artifacts are independent files, not hardlink aliases.

  $ find docling-output local-output remote-pdf-output arxiv-fallback-output \
  >   -type f -links +1 -print

Flattening recognized subheadings fails before snapshot publication.

  $ mkdir flat-output
  $ XBERG_FLAT_MARKDOWN=1 PATH="$PWD/fakes:$PATH" \
  >   ../adapters/xberg-fetch >/dev/null <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"file://$PWD/local%20documents/Architecture%20Notes.pdf","source_root":"$PWD/local documents","output_directory":"flat-output"}
  > EOF
  xberg flattened Markdown subheadings
  [65]

  $ test ! -e flat-output/manifest.json
  $ test ! -e flat-output/xberg-config.json

Structured tables that disappear from Markdown fail the quality gate.

  $ mkdir flat-table-output
  $ XBERG_FLAT_TABLE=1 PATH="$PWD/fakes:$PATH" \
  >   ../adapters/xberg-fetch >/dev/null <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"file://$PWD/local%20documents/Architecture%20Notes.pdf","source_root":"$PWD/local documents","output_directory":"flat-table-output"}
  > EOF
  xberg reported tables but flattened the Markdown output
  [65]

  $ test ! -e flat-table-output/manifest.json
  $ test ! -e flat-table-output/xberg-config.json

Canonicalization prevents a file locator from escaping the authorized root.

  $ mkdir outside
  $ touch outside/secret.pdf
  $ PATH="$PWD/fakes:$PATH" ../adapters/xberg-fetch >/dev/null <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"file://$PWD/outside/secret.pdf","source_root":"$PWD/local documents","output_directory":"escape-output"}
  > EOF
  local source resolves outside its authorized root
  [77]

The bundled visual renderer uses the same bounded Poppler raster profile for
the paginated rich-document families after an isolated LibreOffice conversion.
The private LibreOffice profile is removed, while a bounded render-input PDF is
left in the staging directory for Sandwalk to hash-check and delete before
publishing the closed evidence directory.

  $ visual_formats="rtf docx pptx xlsx odt odp ods epub fb2 vsdx pub"
  $ for extension in $visual_formats; do
  >   printf 'rich visual fixture\n' > "visual-source.$extension"
  >   PATH="$PWD/fakes:$PATH" ../adapters/document-page-render <<EOF > "visual-$extension.json"
  > {"protocol":"sandwalk.visual-render.v1","source_document":"$PWD/visual-source.$extension","source_format":"$extension","output_directory":"visual-$extension","page":2}
  > EOF
  >   jq -e --arg extension "$extension" \
  >     '.source_format == $extension and .page == 2 and .page_count == 3 and .render_profile == "libreoffice-pdf-poppler-png-144dpi-v1"' \
  >     "visual-$extension.json" >/dev/null
  >   test "$(find "visual-$extension" -mindepth 1 -maxdepth 1 -type f | wc -l | tr -d ' ')" = 3
  >   test "$(find "visual-$extension" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')" = 0
  > done
  $ printf '%s\n' "$visual_formats"
  rtf docx pptx xlsx odt odp ods epub fb2 vsdx pub

  $ jq -r '[.source_format, .render_profile, .renderer_version] | @tsv' \
  >   visual-docx/manifest.json
  docx	libreoffice-pdf-poppler-png-144dpi-v1	LibreOffice fake-1.0; pdftocairo fake-1.0

Formats without stable page semantics are rejected before an output directory
is created.

  $ printf 'message fixture\n' > visual-source.msg
  $ PATH="$PWD/fakes:$PATH" ../adapters/document-page-render >/dev/null <<EOF
  > {"protocol":"sandwalk.visual-render.v1","source_document":"$PWD/visual-source.msg","source_format":"msg","output_directory":"visual-msg","page":1}
  > EOF
  unsupported visual-render source format
  [64]
  $ test ! -e visual-msg

  $ ln -s "$PWD/outside/secret.pdf" "local documents/linked-secret.pdf"
  $ PATH="$PWD/fakes:$PATH" ../adapters/xberg-fetch >/dev/null <<EOF
  > {"protocol":"sandwalk.fetch.v1","url":"file://$PWD/local%20documents/linked-secret.pdf","source_root":"$PWD/local documents","output_directory":"symlink-output"}
  > EOF
  local source resolves outside its authorized root
  [77]
