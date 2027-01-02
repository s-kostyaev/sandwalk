open! Core
open Sandwalk_domain_api

let show_route url =
  Route.match_url url |> [%sexp_of: Route.t option] |> Sexp.to_string_hum |> print_endline
;;

let%expect_test "route matching: GitHub blob, readme, issue, PR, and rejections" =
  show_route "https://github.com/ocaml/dune/blob/main/src/dune_rules/main.ml?plain=1#L10";
  show_route "https://www.github.com/s-kostyaev/sandwalk/blob/v1.0/README.md";
  show_route "https://github.com/s-kostyaev/sandwalk";
  show_route "https://github.com/s-kostyaev/sandwalk/";
  show_route "https://github.com/ocaml/ocaml/issues/12345#issuecomment-1";
  show_route "https://github.com/ocaml/ocaml/pull/9876/";
  (* Rejections *)
  show_route "https://github.com/s-kostyaev/sandwalk/blob/main/paper.pdf";
  show_route "https://github.com/s-kostyaev/sandwalk/blob/main/logo.PNG";
  show_route "https://github.com/s-kostyaev/sandwalk/blob/main/mod.wasm";
  show_route "https://github.com/s-kostyaev/sandwalk/blob/main/../etc/passwd";
  show_route "https://github.com/s-kostyaev/sandwalk/blob/main/%2e%2e/secret.txt";
  show_route "https://github.com/s-kostyaev/sandwalk/blob/main/dir//file.ml";
  show_route "https://github.com/s-kostyaev/sandwalk/blob/main/dir/";
  show_route "https://github.com/settings/profile";
  show_route "https://github.com/marketplace/actions";
  show_route "https://github.com/explore/topics";
  show_route "https://github.com/about/careers";
  show_route "https://github.com/readme/featured";
  show_route "https://github.com/ocaml/ocaml/pull/9876/files";
  show_route "https://github.com/ocaml/ocaml/pull/9876/commits";
  show_route "https://github.com/ocaml/ocaml/issues/new";
  show_route "https://github.com/ocaml/ocaml/issues/0";
  [%expect
    {|
    ((Github_blob (owner ocaml) (repo dune) (ref_ main)
      (path src/dune_rules/main.ml)))
    ((Github_blob (owner s-kostyaev) (repo sandwalk) (ref_ v1.0)
      (path README.md)))
    ((Github_readme (owner s-kostyaev) (repo sandwalk)))
    ((Github_readme (owner s-kostyaev) (repo sandwalk)))
    ((Github_issue (owner ocaml) (repo ocaml) (kind Issue) (number 12345)))
    ((Github_issue (owner ocaml) (repo ocaml) (kind Pull) (number 9876)))
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    |}]
;;

let%expect_test "route matching: Wikipedia articles, colons, mobile, view queries, and excluded namespaces" =
  show_route "https://en.wikipedia.org/wiki/OCaml";
  show_route "https://de.m.wikipedia.org/wiki/Star_Wars:_Episode_IV#Plot";
  show_route "https://fr.wikipedia.org/wiki/Caf%C3%A9";
  show_route "https://en.wikipedia.org/wiki/AC%2FDC";
  (* Revision/view query params must fall back *)
  show_route "https://fr.wikipedia.org/wiki/Caf%C3%A9?oldid=1";
  show_route "https://en.wikipedia.org/wiki/OCaml?diff=prev";
  show_route "https://en.wikipedia.org/wiki/OCaml?action=history";
  show_route "https://zh.wikipedia.org/wiki/OCaml?variant=zh-hant";
  (* Excluded English and localized namespaces & invalid *)
  show_route "https://en.wikipedia.org/wiki/Special:Search";
  show_route "https://en.wikipedia.org/wiki/file:Example.png";
  show_route "https://en.wikipedia.org/wiki/Category:OCaml";
  show_route "https://en.wikipedia.org/wiki/User_talk:Someone";
  show_route "https://en.wikipedia.org/wiki/User%20talk:Someone";
  show_route "https://en.wikipedia.org/wiki/Wikipedia:About";
  show_route "https://en.wikipedia.org/wiki/Template:Cite_web";
  show_route "https://en.wikipedia.org/wiki/Draft:Unpublished";
  show_route "https://de.wikipedia.org/wiki/Kategorie:Informatik";
  show_route "https://de.wikipedia.org/wiki/Datei:Logo.png";
  show_route "https://ru.wikipedia.org/wiki/%D0%9A%D0%B0%D1%82%D0%B5%D0%B3%D0%BE%D1%80%D0%B8%D1%8F:OCaml";
  show_route "https://ru.wikipedia.org/wiki/%D0%A1%D0%BB%D1%83%D0%B6%D0%B5%D0%B1%D0%BD%D0%B0%D1%8F:%D0%9F%D0%BE%D0%B8%D1%81%D0%BA";
  show_route "https://fr.wikipedia.org/wiki/Cat%C3%A9gorie:Informatique";
  show_route "https://fr.wikipedia.org/wiki/Sp%C3%A9cial:Recherche";
  show_route "https://es.wikipedia.org/wiki/Categor%C3%ADa:Inform%C3%A1tica";
  show_route "https://es.wikipedia.org/wiki/Especial:Buscar";
  show_route "https://www.wikipedia.org/wiki/OCaml";
  show_route "https://en.wikipedia.org/wiki/../Secret";
  [%expect
    {|
    ((Wikipedia (lang en) (title OCaml) (encoded_title OCaml)))
    ((Wikipedia (lang de) (title Star_Wars:_Episode_IV)
      (encoded_title Star_Wars:_Episode_IV)))
    ((Wikipedia (lang fr) (title "Caf\195\169") (encoded_title Caf%C3%A9)))
    ((Wikipedia (lang en) (title AC/DC) (encoded_title AC%2FDC)))
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    ()
    |}]
;;

let%expect_test "route matching: slash-branch GitHub blob URLs resolve cleanly" =
  let url = "https://github.com/o/r/blob/feat/foo/bar.ml" in
  match Route.match_url url with
  | Some (Route.Github_blob { owner; repo; ref_; path } as route) ->
    print_s [%sexp (route : Route.t)];
    print_endline
      (Route.github_raw_blob_url
         ~origin:Endpoint.default_github_raw
         ~owner
         ~repo
         ~ref_
         ~path);
    print_endline (Route.canonical_url route);
    [%expect
      {|
      (Github_blob (owner o) (repo r) (ref_ feat) (path foo/bar.ml))
      https://raw.githubusercontent.com/o/r/feat/foo/bar.ml
      https://github.com/o/r/blob/feat/foo/bar.ml
      |}]
  | _ -> assert false
;;

let%expect_test "route matching: Hacker News and Stack Exchange" =
  show_route "https://news.ycombinator.com/item?id=41234567";
  show_route "https://news.ycombinator.com/item?p=2&id=99#412";
  show_route "https://news.ycombinator.com/item?id=abc";
  show_route "https://news.ycombinator.com/newest?id=123";
  show_route "https://stackoverflow.com/questions/123456/how-to-parse";
  show_route "https://www.stackoverflow.com/questions/789/";
  show_route "https://unix.stackexchange.com/questions/55555/awk-field";
  show_route "https://meta.stackexchange.com/questions/42/how-meta-works";
  show_route "https://superuser.com/questions/101/ssd-trim";
  show_route "https://serverfault.com/questions/202/nginx-proxy";
  show_route "https://askubuntu.com/questions/303/apt-update";
  show_route "https://mathoverflow.net/questions/404/prime-gaps";
  (* Negative *)
  show_route "https://stackoverflow.com/questions/tagged/ocaml";
  show_route "https://api.stackexchange.com/questions/123/test";
  show_route "https://example.org/questions/123/test";
  [%expect
    {|
    ((Hacker_news (id 41234567)))
    ((Hacker_news (id 99)))
    ()
    ()
    ((Stack_exchange (site stackoverflow) (question_id 123456)))
    ((Stack_exchange (site stackoverflow) (question_id 789)))
    ((Stack_exchange (site unix) (question_id 55555)))
    ((Stack_exchange (site meta) (question_id 42)))
    ((Stack_exchange (site superuser) (question_id 101)))
    ((Stack_exchange (site serverfault) (question_id 202)))
    ((Stack_exchange (site askubuntu) (question_id 303)))
    ((Stack_exchange (site mathoverflow) (question_id 404)))
    ()
    ()
    ()
    |}]
;;

let%expect_test "endpoint origin validation" =
  let check raw =
    Endpoint.validate_origin ~name:"TEST_EP" ~default:"https://default.test" raw
    |> [%sexp_of: (string, string) Result.t]
    |> Sexp.to_string_hum
    |> print_endline
  in
  check None;
  check (Some "");
  check (Some "   ");
  check (Some "http://127.0.0.1:8080");
  check (Some "https://api.example.org");
  check (Some "http://[::1]:9000");
  check (Some "https://api.example.org/v1");
  check (Some "https://user:pass@api.example.org");
  check (Some "https://api.example.org?x=1");
  check (Some "https://api.example.org#frag");
  check (Some "https://api.example.org\\evil");
  check (Some "ftp://api.example.org");
  [%expect
    {|
    (Ok https://default.test)
    (Ok https://default.test)
    (Ok https://default.test)
    (Ok http://127.0.0.1:8080)
    (Ok https://api.example.org)
    (Ok http://[::1]:9000)
    (Error
     "invalid TEST_EP: expected http(s) origin without path, query, fragment, credentials, or backslash")
    (Error
     "invalid TEST_EP: expected http(s) origin without path, query, fragment, credentials, or backslash")
    (Error
     "invalid TEST_EP: expected http(s) origin without path, query, fragment, credentials, or backslash")
    (Error
     "invalid TEST_EP: expected http(s) origin without path, query, fragment, credentials, or backslash")
    (Error
     "invalid TEST_EP: expected http(s) origin without path, query, fragment, credentials, or backslash")
    (Error
     "invalid TEST_EP: expected http(s) origin without path, query, fragment, credentials, or backslash")
    |}]
;;

let%expect_test "GitHub blob rendering: code fence escaping, markdown, and NUL binary rejection" =
  let code_body = "let s = \"```triple```\"\nlet x = 1\n" in
  (match
     Render.github_blob
       ~owner:"acme"
       ~repo:"demo"
       ~ref_:"main"
       ~path:"lib/foo.ml"
       ~body:code_body
   with
   | Ok md -> print_string md
   | Error e -> print_s [%sexp (e : Render.text_error)]);
  print_endline "---";
  (match
     Render.github_blob
       ~owner:"acme"
       ~repo:"demo"
       ~ref_:"main"
       ~path:"docs/guide.md"
       ~body:"Just prose without heading."
   with
   | Ok md -> print_string md
   | Error e -> print_s [%sexp (e : Render.text_error)]);
  print_endline "---";
  (match
     Render.github_blob
       ~owner:"acme"
       ~repo:"demo"
       ~ref_:"main"
       ~path:"docs/headed.MD"
       ~body:"# Already Headed\n\nBody text."
   with
   | Ok md -> print_string md
   | Error e -> print_s [%sexp (e : Render.text_error)]);
  print_endline "---";
  (match
     Render.github_blob
       ~owner:"acme"
       ~repo:"demo"
       ~ref_:"main"
       ~path:"bin/blob.txt"
       ~body:"abc\000def"
   with
   | Ok _ -> print_endline "unexpected ok"
   | Error e -> print_s [%sexp (e : Render.text_error)]);
  print_endline "---";
  List.iter
    [ "a.mli"; "b.py"; "c.rs"; "d.tsx"; "e.jsx"; "f.go"; "g.hpp"; "h.zsh"; "i.el"; "sub/dune" ]
    ~f:(fun p -> printf "%s -> %s\n" p (Render.infer_language p));
  [%expect
    {|
    # acme/demo: lib/foo.ml (main)

    ````ocaml
    let s = "```triple```"
    let x = 1
    ````
    ---
    # acme/demo: docs/guide.md

    Just prose without heading.
    ---
    # Already Headed

    Body text.
    ---
    Binary_content
    ---
    a.mli -> ocaml
    b.py -> python
    c.rs -> rust
    d.tsx -> typescript
    e.jsx -> javascript
    f.go -> go
    g.hpp -> cpp
    h.zsh -> sh
    i.el -> elisp
    sub/dune -> dune
    |}]
;;

let%expect_test "GitHub README raw and base64 JSON fallback" =
  let raw = Render.github_readme ~owner:"acme" ~repo:"proj" ~body:"Plain overview." in
  print_endline (Result.ok_or_failwith (Result.map_error raw ~f:(fun _ -> "err")));
  (* Base64 of "# Base64 Title\n\nHello.\n" *)
  let b64_json =
    {|{"encoding":"base64","content":"IyBCYXNlNjQgVGl0bGUKCkhlbGxvLgo="}|}
  in
  let decoded = Render.github_readme ~owner:"acme" ~repo:"proj" ~body:b64_json in
  print_endline (Result.ok_or_failwith (Result.map_error decoded ~f:(fun _ -> "err")));
  (* Empty or malformed base64 JSON must fail with Empty_content, not emit raw JSON *)
  let empty_b64 = {|{"encoding":"base64","content":""}|} in
  print_s
    [%sexp
      (Render.github_readme ~owner:"acme" ~repo:"proj" ~body:empty_b64
       : (string, Render.text_error) Result.t)];
  let bad_b64 = {|{"encoding":"base64","content":"!!!not-base64!!!"}|} in
  print_s
    [%sexp
      (Render.github_readme ~owner:"acme" ~repo:"proj" ~body:bad_b64
       : (string, Render.text_error) Result.t)];
  [%expect
    {|
    # acme/proj

    Plain overview.

    # Base64 Title

    Hello.

    (Error Empty_content)
    (Error Empty_content)
    |}]
;;

let%expect_test "GitHub issue and comments rendering with 100-comment cap" =
  let issue_json =
    Yojson.Safe.from_string
      {|{
        "title": "Fix parser edge case",
        "state": "open",
        "user": {"login": "alice"},
        "labels": [{"name": "bug"}, {"name": "parser"}],
        "created_at": "2026-01-01T10:00:00Z",
        "updated_at": "2026-01-02T12:00:00Z",
        "body": "Steps to reproduce:\n\n1. Pass empty input."
      }|}
  in
  let comments_json =
    `List
      (List.init 105 ~f:(fun i ->
         `Assoc
           [ "user", `Assoc [ "login", `String (sprintf "user%d" (i + 1)) ]
           ; "created_at", `String "2026-01-02T13:00:00Z"
           ; "body", `String (sprintf "Comment #%d" (i + 1))
           ]))
  in
  let md =
    Render.github_issue
      ~owner:"acme"
      ~repo:"proj"
      ~kind:`Pull
      ~number:42
      ~issue_json
      ~comments_json
    |> Result.ok_or_failwith
  in
  let lines = String.split_lines md in
  List.take lines 18 |> String.concat ~sep:"\n" |> print_endline;
  print_endline "...";
  List.drop lines (List.length lines - 4) |> String.concat ~sep:"\n" |> print_endline;
  printf "has comment 100: %b\n" (String.is_substring md ~substring:"Comment #100");
  printf "has comment 101: %b\n" (String.is_substring md ~substring:"Comment #101");
  (* Reported comments > fetched page length still emits accurate truncation notice *)
  let issue_many =
    Yojson.Safe.from_string
      {|{
        "title": "High-traffic issue",
        "state": "open",
        "comments": 150,
        "user": {"login": "alice"},
        "body": "Body."
      }|}
  in
  let two_comments =
    Yojson.Safe.from_string
      {|[
        {"user": {"login": "u1"}, "body": "First"},
        {"user": {"login": "u2"}, "body": "Second"}
      ]|}
  in
  let md_many =
    Render.github_issue
      ~owner:"acme"
      ~repo:"proj"
      ~kind:`Issue
      ~number:7
      ~issue_json:issue_many
      ~comments_json:two_comments
    |> Result.ok_or_failwith
  in
  printf
    "reported notice present: %b\n"
    (String.is_substring md_many ~substring:"_(Showing first 2 of 150 comments.)_");
  [%expect
    {|
    # #42: Fix parser edge case

    - Repository: acme/proj
    - Kind: Pull Request
    - State: open
    - Author: @alice
    - Labels: bug, parser
    - Created: 2026-01-01T10:00:00Z
    - Updated: 2026-01-02T12:00:00Z

    Steps to reproduce:

    1. Pass empty input.

    ## Comments

    ### @user1 (2026-01-02T13:00:00Z)

    ...

    Comment #100

    _(Showing first 100 of 105 comments.)_
    has comment 100: true
    has comment 101: false
    reported notice present: true
    |}]
;;

let%expect_test "Hacker News rendering, HTML conversion, and depth/count bounds" =
  let sample_html =
    "Intro &amp; &lt;tags&gt; with &quot;quotes&quot;, &#x27;single&#x27;, &#x2F;slash&#x2F;, &#8212; dash.<p>See <a href=\"https://example.org/doc?a=1&amp;b=2\">the docs</a> and <i>emphasis</i> and <code>x &lt; y</code>.<pre><code>let f x = x + 1\n</code></pre>"
  in
  print_endline (Render.hn_html_to_markdown sample_html);
  print_endline "===";
  let rec deep_chain depth =
    if depth > 8
    then []
    else
      [ `Assoc
          [ "author", `String (sprintf "d%d" depth)
          ; "created_at", `String "2026-01-01T00:00:00Z"
          ; "text", `String (sprintf "Depth %d text" depth)
          ; "children", `List (deep_chain (depth + 1))
          ]
      ]
  in
  let story =
    `Assoc
      [ "id", `Int 4242
      ; "title", `String "Show HN: Pure &amp; Fast"
      ; "author", `String "pg"
      ; "points", `Int 314
      ; "url", `String "https://example.org/show"
      ; "created_at", `String "2026-01-01T00:00:00Z"
      ; "text", `Null
      ; "children", `List (deep_chain 1)
      ]
  in
  let md = Render.hacker_news story |> Result.ok_or_failwith in
  print_string md;
  printf "has depth 6: %b\n" (String.is_substring md ~substring:"Depth 6 text");
  printf "has depth 7: %b\n" (String.is_substring md ~substring:"Depth 7 text");
  (* Test 200-comment cap *)
  let wide =
    `Assoc
      [ "id", `Int 9999
      ; "title", `String "Wide Thread"
      ; "children", `List
                      (List.init 210 ~f:(fun i ->
                         `Assoc
                           [ "author", `String (sprintf "u%d" (i + 1))
                           ; "text", `String (sprintf "Msg %d" (i + 1))
                           ; "children", `List []
                           ]))
      ]
  in
  let wide_md = Render.hacker_news wide |> Result.ok_or_failwith in
  printf "has msg 200: %b\n" (String.is_substring wide_md ~substring:"Msg 200");
  printf "has msg 201: %b\n" (String.is_substring wide_md ~substring:"Msg 201");
  (* Test attribute boundary (ignore data-href) and Markdown link escaping *)
  print_endline
    (Render.hn_html_to_markdown
       {|<a data-href="https://evil.test" href="https://good.test/a(b)">label [1]</a> and <a href="https://good.test/x)y">text]here</a>|});
  [%expect
    {|
    Intro & <tags> with "quotes", 'single', /slash/, — dash.

    See [the docs](https://example.org/doc?a=1&b=2) and *emphasis* and `x < y`.

    ```
    let f x = x + 1
    ```
    ===
    # Show HN: Pure & Fast

    - Author: @pg
    - Points: 314
    - Created: 2026-01-01T00:00:00Z
    - URL: <https://example.org/show>
    - HN Link: <https://news.ycombinator.com/item?id=4242>

    ## Comments

    ### @d1 (2026-01-01T00:00:00Z)

    Depth 1 text

    > **@d2** (2026-01-01T00:00:00Z)
    >
    > Depth 2 text

    >> **@d3** (2026-01-01T00:00:00Z)
    >>
    >> Depth 3 text

    >>> **@d4** (2026-01-01T00:00:00Z)
    >>>
    >>> Depth 4 text

    >>>> **@d5** (2026-01-01T00:00:00Z)
    >>>>
    >>>> Depth 5 text

    >>>>> **@d6** (2026-01-01T00:00:00Z)
    >>>>>
    >>>>> Depth 6 text

    _(Comments bounded at max depth 6 and max 200 comments.)_
    has depth 6: true
    has depth 7: false
    has msg 200: true
    has msg 201: false
    [label \[1\]](https://good.test/a%28b%29) and [text\]here](https://good.test/x%29y)
    |}]
;;

let%expect_test "Stack Exchange HTML assembly and sorting" =
  let q_json =
    Yojson.Safe.from_string
      {|{
        "items": [{
          "question_id": 123,
          "title": "How to &quot;quote&quot; &lt;tags&gt; in OCaml?",
          "body": "<p>Question body with <code>code</code>.</p>",
          "score": 15,
          "tags": ["ocaml", "dune"],
          "creation_date": 1704067200,
          "owner": {"display_name": "Alice &amp; Co"},
          "link": "https://stackoverflow.com/questions/123/how-to-quote"
        }]
      }|}
  in
  let a_json =
    Yojson.Safe.from_string
      {|{
        "items": [
          {"score": 50, "is_accepted": false, "creation_date": 1704153600, "owner": {"display_name": "Bob"}, "body": "<p>High votes.</p>"},
          {"score": 10, "is_accepted": true, "creation_date": 1704070800, "owner": {"display_name": "Carol"}, "body": "<p>Accepted answer.</p>"}
        ]
      }|}
  in
  let html, final_url =
    Render.stack_exchange_html
      ~site:"stackoverflow"
      ~question_id:123
      ~question_json:q_json
      ~answers_json:a_json
    |> Result.ok_or_failwith
  in
  printf "final_url: %s\n" final_url;
  print_string html;
  (* Out-of-range timestamps must be ignored rather than raising *)
  let bad_ts_q =
    Yojson.Safe.from_string
      {|{
        "items": [{
          "question_id": 124,
          "title": "Extreme timestamp",
          "body": "<p>Body.</p>",
          "score": 1,
          "creation_date": 999999999999999,
          "owner": {"display_name": "Zed"}
        }]
      }|}
  in
  let bad_ts_a =
    Yojson.Safe.from_string
      {|{
        "items": [{
          "score": 2,
          "is_accepted": false,
          "creation_date": -999999999999999,
          "owner": {"display_name": "Yen"},
          "body": "<p>Answer.</p>"
        }]
      }|}
  in
  let bad_ts_html, _ =
    Render.stack_exchange_html
      ~site:"stackoverflow"
      ~question_id:124
      ~question_json:bad_ts_q
      ~answers_json:bad_ts_a
    |> Result.ok_or_failwith
  in
  printf
    "extreme timestamps safe: %b\n"
    (String.is_substring bad_ts_html ~substring:"Site: stackoverflow | Score: 1 | Author: Zed</p>");
  [%expect
    {|
    final_url: https://stackoverflow.com/questions/123/how-to-quote
    <!doctype html>
    <html>
    <head><meta charset="utf-8"><title>How to &quot;quote&quot; &lt;tags&gt; in OCaml?</title></head>
    <body>
    <h1>How to &quot;quote&quot; &lt;tags&gt; in OCaml?</h1>
    <p>Site: stackoverflow | Score: 15 | Author: Alice &amp; Co | Tags: ocaml, dune | Asked: 2024-01-01</p>
    <p>Question body with <code>code</code>.</p>
    <h2>Answers</h2>
    <h3>Answer 1 (Accepted, Score: 10, Author: Carol, 2024-01-01)</h3>
    <p>Accepted answer.</p>
    <h3>Answer 2 (Score: 50, Author: Bob, 2024-01-02)</h3>
    <p>High votes.</p>
    </body>
    </html>
    extreme timestamps safe: true
    |}]
;;

let%expect_test "GITHUB_TOKEN secret redaction in strings and JSON" =
  let secret = Some "ghp_super_secret_token_12345" in
  print_endline
    (Redact.string ~secret "Auth failed with Bearer ghp_super_secret_token_12345 on host");
  let payload =
    `Assoc
      [ "ghp_super_secret_token_12345", `String "nested ghp_super_secret_token_12345"
      ; "arr", `List [ `String "ok"; `String "leak=ghp_super_secret_token_12345" ]
      ; "num", `Int 7
      ]
  in
  print_endline (Yojson.Safe.to_string (Redact.json ~secret payload));
  [%expect
    {|
    Auth failed with Bearer [REDACTED] on host
    {"[REDACTED]":"nested [REDACTED]","arr":["ok","leak=[REDACTED]"],"num":7}
    |}]
;;
