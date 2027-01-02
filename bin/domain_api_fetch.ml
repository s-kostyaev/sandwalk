open! Core
open! Async

let max_response_bytes = 10_485_760

let search_path () =
  Sys.getenv "PATH"
  |> Option.value ~default:""
  |> String.split ~on:':'
  |> List.filter ~f:(Fn.non String.is_empty)
;;

let compact_line text =
  text
  |> String.split_lines
  |> List.concat_map ~f:(String.split ~on:' ')
  |> List.filter ~f:(Fn.non String.is_empty)
  |> String.concat ~sep:" "
  |> Sandwalk_core.Utf8.truncate_bytes ~max_bytes:500
;;

let print_redacted_error ~secret message =
  let safe =
    message |> Sandwalk_domain_api.Redact.string ~secret |> compact_line
  in
  if not (String.is_empty safe) then Core.eprintf "%s\n%!" safe
;;

let parse_request stdin_text =
  match Or_error.try_with (fun () -> Yojson.Safe.from_string stdin_text) with
  | Error _ -> Error "invalid fetch request JSON"
  | Ok (`Assoc fields) ->
    let string_field name =
      match List.Assoc.find fields name ~equal:String.equal with
      | Some (`String v) -> Some v
      | _ -> None
    in
    (match string_field "protocol" with
     | None -> Error "missing fetch protocol"
     | Some proto when not (String.equal proto "sandwalk.fetch.v1") ->
       Error "unsupported fetch protocol"
     | Some _ ->
       (match string_field "url" with
        | None -> Error "missing fetch URL"
        | Some raw_url ->
          let url = String.strip raw_url in
          let lower_prefix =
            String.prefix url (Int.min 8 (String.length url)) |> String.lowercase
          in
          if String.is_empty url
             || String.length url > 2048
             || not
                  (String.is_prefix lower_prefix ~prefix:"http://"
                   || String.is_prefix lower_prefix ~prefix:"https://")
          then Error "fetch URL must use HTTP or HTTPS"
          else (
            match string_field "output_directory" with
            | None -> Error "missing fetch output directory"
            | Some raw_dir ->
              let output_directory = String.strip raw_dir in
              if String.is_empty output_directory
              then Error "fetch output directory must not be empty"
              else Ok (url, output_directory))))
  | Ok _ -> Error "fetch request must be a JSON object"
;;

type endpoints =
  { github_api : string
  ; github_raw : string
  ; wikipedia_override : string option
  ; hn_api : string
  ; stackexchange_api : string
  }

let load_endpoints () =
  let open Result.Let_syntax in
  let open Sandwalk_domain_api.Endpoint in
  let%bind github_api =
    validate_origin
      ~name:"SANDWALK_GITHUB_API_ENDPOINT"
      ~default:default_github_api
      (Sys.getenv "SANDWALK_GITHUB_API_ENDPOINT")
  in
  let%bind github_raw =
    validate_origin
      ~name:"SANDWALK_GITHUB_RAW_ENDPOINT"
      ~default:default_github_raw
      (Sys.getenv "SANDWALK_GITHUB_RAW_ENDPOINT")
  in
  let%bind wikipedia_override =
    validate_optional_origin
      ~name:"SANDWALK_WIKIPEDIA_ENDPOINT"
      (Sys.getenv "SANDWALK_WIKIPEDIA_ENDPOINT")
  in
  let%bind hn_api =
    validate_origin
      ~name:"SANDWALK_HN_API_ENDPOINT"
      ~default:default_hn_api
      (Sys.getenv "SANDWALK_HN_API_ENDPOINT")
  in
  let%bind stackexchange_api =
    validate_origin
      ~name:"SANDWALK_STACKEXCHANGE_ENDPOINT"
      ~default:default_stackexchange_api
      (Sys.getenv "SANDWALK_STACKEXCHANGE_ENDPOINT")
  in
  Ok
    { github_api
    ; github_raw
    ; wikipedia_override
    ; hn_api
    ; stackexchange_api
    }
;;

let load_github_token () =
  match Sys.getenv "GITHUB_TOKEN" with
  | None -> Ok None
  | Some raw ->
    let trimmed = String.strip raw in
    if String.is_empty trimmed
    then Ok None
    else if String.exists trimmed ~f:(fun c ->
              let code = Char.to_int c in
              code < 32 || code = 127)
    then Error "invalid GITHUB_TOKEN: control characters are not allowed"
    else Ok (Some trimmed)
;;

let escape_curl_config_value value =
  let buf = Buffer.create (String.length value) in
  String.iter value ~f:(function
    | '\\' -> Buffer.add_string buf "\\\\"
    | '"' -> Buffer.add_string buf "\\\""
    | c -> Buffer.add_char buf c);
  Buffer.contents buf
;;

let format_curl_config ~headers =
  headers
  |> List.map ~f:(fun (k, v) ->
    sprintf "header = \"%s: %s\"\n" (escape_curl_config_value k) (escape_curl_config_value v))
  |> String.concat ~sep:""
;;

let unlink_quiet path =
  try Core_unix.unlink path with
  | _ -> ()
;;

type http_response =
  { status : int
  ; content_type : string
  ; body : string
  }

let fetch_http
      ~secret
      ~temp_dir
      ~temp_name
      ~url
      ~headers
      ()
  : (http_response, int * string) Deferred.Result.t
  =
  let body_path = Filename.concat temp_dir temp_name in
  let stdin_config = format_curl_config ~headers in
  let proto_redir =
    if String.is_prefix (String.lowercase url) ~prefix:"https://"
    then "=https"
    else "=http,https"
  in
  let args =
    [ "--silent"
    ; "--show-error"
    ; "--compressed"
    ; "--connect-timeout"
    ; "10"
    ; "--max-time"
    ; "30"
    ; "--max-redirs"
    ; "3"
    ; "--location"
    ; "--proto"
    ; "=http,https"
    ; "--proto-redir"
    ; proto_redir
    ; "--max-filesize"
    ; Int.to_string max_response_bytes
    ; "--output"
    ; body_path
    ; "--write-out"
    ; "%{http_code}\t%{content_type}"
    ; "--config"
    ; "-"
    ; url
    ]
  in
  let%bind created =
    Deferred.Or_error.try_with (fun () ->
      Process.create_exn
        ~prog_search_path:(search_path ())
        ~stdin:stdin_config
        ~prog:"curl"
        ~args
        ())
  in
  match created with
  | Error error ->
    unlink_quiet body_path;
    Deferred.return
      (Error
         ( 68
         , sprintf
             "curl failed to start: %s"
             (Sandwalk_domain_api.Redact.string ~secret (Error.to_string_hum error))
         ))
  | Ok process ->
    let output_deferred = Process.collect_output_and_wait process in
    let%bind result =
      Clock.with_timeout (Time_float.Span.of_sec 40.) output_deferred
    in
    (match result with
     | `Timeout ->
       Process.send_signal process Signal.kill;
       let%map _ = output_deferred in
       unlink_quiet body_path;
       Error (68, "domain API request timed out")
     | `Result output ->
       (match output.exit_status with
        | Error _ ->
          unlink_quiet body_path;
          let detail =
            Sandwalk_domain_api.Redact.string ~secret output.stderr
            |> compact_line
          in
          let msg =
            if String.is_empty detail
            then "domain API HTTP transport failed"
            else sprintf "domain API HTTP transport failed: %s" detail
          in
          Deferred.return (Error (68, msg))
        | Ok () ->
          let status, content_type =
            match String.lsplit2 (String.strip output.stdout) ~on:'\t' with
            | Some (code_s, ct) ->
              Int.of_string_opt (String.strip code_s) |> Option.value ~default:0, String.strip ct
            | None ->
              Int.of_string_opt (String.strip output.stdout) |> Option.value ~default:0, ""
          in
          if status < 200 || status >= 300
          then (
            unlink_quiet body_path;
            Deferred.return
              (Error (68, sprintf "domain API returned HTTP %d" status)))
          else (
            let%map read_result =
              In_thread.run (fun () ->
                Exn.protect
                  ~f:(fun () ->
                    let stat = Core_unix.stat body_path in
                    let size = Int64.to_int_trunc stat.st_size in
                    if size <= 0
                    then Error (68, "domain API returned an empty response body")
                    else if size > max_response_bytes
                    then Error (68, "domain API response exceeded 10 MiB limit")
                    else Ok (In_channel.read_all body_path))
                  ~finally:(fun () -> unlink_quiet body_path))
            in
            match read_result with
            | Error _ as err -> err
            | Ok body -> Ok { status; content_type; body })))
;;

let run_process_capture ~prog ~args ~timeout ~max_stdout =
  let%bind created =
    Deferred.Or_error.try_with (fun () ->
      Process.create_exn
        ~prog_search_path:(search_path ())
        ~prog
        ~args
        ())
  in
  match created with
  | Error error ->
    Deferred.return (Error (`Not_found (Error.to_string_hum error)))
  | Ok process ->
    let output_deferred = Process.collect_output_and_wait process in
    let%bind timed = Clock.with_timeout timeout output_deferred in
    (match timed with
     | `Timeout ->
       Process.send_signal process Signal.kill;
       let%map _ = output_deferred in
       Error (`Timeout (sprintf "%s timed out" prog))
     | `Result output ->
       (match output.exit_status with
        | Error _ ->
          Deferred.return (Error (`Failed (compact_line output.stderr)))
        | Ok () ->
          if String.length output.stdout > max_stdout
          then Deferred.return (Error (`Failed (sprintf "%s output too large" prog)))
          else Deferred.return (Ok output.stdout)))
;;

let first_line_version ~prog =
  let%map result =
    run_process_capture
      ~prog
      ~args:[ "--version" ]
      ~timeout:(Time_float.Span.of_sec 10.)
      ~max_stdout:4_096
  in
  match result with
  | Ok stdout ->
    stdout
    |> String.split_lines
    |> List.hd
    |> Option.map ~f:String.strip
    |> Option.value ~default:prog
  | Error _ -> prog
;;

let is_regular_file path =
  try
    let stat = Core_unix.stat path in
    Poly.equal stat.st_kind Core_unix.S_REG
  with
  | _ -> false
;;

let dedup_preserve_order items =
  let seen = String.Hash_set.create () in
  List.filter items ~f:(fun item ->
    if String.is_empty item || Hash_set.mem seen item
    then false
    else (
      Hash_set.add seen item;
      true))
;;

let readlink_dir path =
  try
    let target = Core_unix.readlink path in
    let resolved =
      if Filename.is_absolute target
      then target
      else Filename.concat (Filename.dirname path) target
    in
    Some (Filename.dirname resolved)
  with
  | _ -> None
;;

let resolve_web_html_filter () =
  match Sys.getenv "SANDWALK_WEB_HTML_FILTER" with
  | Some explicit when not (String.is_empty (String.strip explicit)) ->
    let path = String.strip explicit in
    if is_regular_file path
    then Ok path
    else Error "SANDWALK_WEB_HTML_FILTER does not point to a readable file"
  | _ ->
    let argv0 = (Sys.get_argv ()).(0) in
    let argv_dirs =
      if String.mem argv0 '/'
      then
        List.filter_opt
          [ Some (Filename.dirname argv0); readlink_dir argv0 ]
      else []
    in
    let exec_name = Sys_unix.executable_name in
    let exec_dirs =
      if String.mem exec_name '/'
      then
        List.filter_opt
          [ Some (Filename.dirname exec_name); readlink_dir exec_name ]
      else []
    in
    let primary_dirs = dedup_preserve_order (argv_dirs @ exec_dirs) in
    let share_dirs =
      List.map primary_dirs ~f:(fun d ->
        Filename.concat (Filename.dirname d) "share/sandwalk")
    in
    let ordered_dirs =
      dedup_preserve_order (primary_dirs @ share_dirs @ search_path ())
    in
    let candidates =
      List.concat_map ordered_dirs ~f:(fun dir ->
        [ Filename.concat dir "sandwalk-web-html-filter.lua"
        ; Filename.concat dir "web-html-filter.lua"
        ])
    in
    (match List.find candidates ~f:is_regular_file with
     | Some path -> Ok path
     | None -> Error "installed web HTML Pandoc filter was not found")
;;

let normalize_html_with_pandoc ~filter_path ~html_path =
  let%map result =
    run_process_capture
      ~prog:"pandoc"
      ~args:
        [ "--from=html"
        ; "--to=gfm-raw_html"
        ; "--wrap=none"
        ; "--lua-filter=" ^ filter_path
        ; html_path
        ]
      ~timeout:(Time_float.Span.of_sec 60.)
      ~max_stdout:max_response_bytes
  in
  match result with
  | Error (`Not_found msg) -> Error (69, sprintf "pandoc is unavailable: %s" msg)
  | Error (`Timeout msg) -> Error (68, msg)
  | Error (`Failed msg) -> Error (68, sprintf "pandoc failed: %s" msg)
  | Ok markdown ->
    let trimmed = String.strip markdown in
    if String.is_empty trimmed || String.equal trimmed "[TABLE]"
    then Error (68, "pandoc produced empty or degraded Markdown")
    else Ok markdown
;;

let check_mq ~document_path =
  let%map result =
    run_process_capture
      ~prog:"mq"
      ~args:[ document_path; ".tree" ]
      ~timeout:(Time_float.Span.of_sec 60.)
      ~max_stdout:1_048_576
  in
  match result with
  | Error (`Not_found msg) -> Error (69, sprintf "mq is unavailable: %s" msg)
  | Error (`Timeout msg) -> Error (68, msg)
  | Error (`Failed msg) -> Error (68, sprintf "mq queryability check failed: %s" msg)
  | Ok _ -> Ok ()
;;

let parse_json_or_fallback ~label text =
  match Or_error.try_with (fun () -> Yojson.Safe.from_string text) with
  | Ok json -> Ok json
  | Error _ -> Error (68, sprintf "invalid %s JSON response" label)
;;

let github_headers ~accept ~token =
  let base =
    [ "User-Agent", "sandwalk-fetch-domain-api/1"
    ; "Accept", accept
    ; "X-GitHub-Api-Version", "2022-11-28"
    ]
  in
  match token with
  | Some tok -> base @ [ "Authorization", "Bearer " ^ tok ]
  | None -> base
;;

let github_raw_headers ~token =
  let base =
    [ "User-Agent", "sandwalk-fetch-domain-api/1"
    ; "Accept", "text/plain, text/markdown;q=0.9, */*;q=0.1"
    ]
  in
  match token with
  | Some tok -> base @ [ "Authorization", "Bearer " ^ tok ]
  | None -> base
;;

type fetch_artifacts =
  { original_filename : string
  ; original_content : string
  ; markdown : string
  ; final_url : string
  ; endpoint_origin : string
  ; http_status : int
  ; http_content_type : string
  ; pandoc_filter_path : string option
  }

let execute_route ~route ~endpoints ~github_token ~output_directory =
  let open Deferred.Result.Let_syntax in
  match route with
  | Sandwalk_domain_api.Route.Github_blob { owner; repo; ref_; path } ->
    let target_url =
      Sandwalk_domain_api.Route.github_raw_blob_url
        ~origin:endpoints.github_raw
        ~owner
        ~repo
        ~ref_
        ~path
    in
    let%bind resp =
      fetch_http
        ~secret:github_token
        ~temp_dir:output_directory
        ~temp_name:".domain-api-blob.tmp"
        ~url:target_url
        ~headers:(github_raw_headers ~token:github_token)
        ()
    in
    let safe_body =
      Sandwalk_domain_api.Redact.string ~secret:github_token resp.body
    in
    (match
       Sandwalk_domain_api.Render.github_blob
         ~owner
         ~repo
         ~ref_
         ~path
         ~body:safe_body
     with
     | Error Binary_content ->
       Deferred.return
         (Error (68, "GitHub blob appears to be binary (contains NUL bytes)"))
     | Error Empty_content ->
       Deferred.return (Error (68, "GitHub blob is empty"))
     | Ok markdown ->
       Deferred.return
         (Ok
            { original_filename = "original.txt"
            ; original_content = safe_body
            ; markdown
            ; final_url = Sandwalk_domain_api.Route.canonical_url route
            ; endpoint_origin = endpoints.github_raw
            ; http_status = resp.status
            ; http_content_type = resp.content_type
            ; pandoc_filter_path = None
            }))
  | Github_readme { owner; repo } ->
    let target_url =
      Sandwalk_domain_api.Route.github_readme_url
        ~origin:endpoints.github_api
        ~owner
        ~repo
    in
    let%bind resp =
      fetch_http
        ~secret:github_token
        ~temp_dir:output_directory
        ~temp_name:".domain-api-readme.tmp"
        ~url:target_url
        ~headers:
          (github_headers
             ~accept:"application/vnd.github.raw+json"
             ~token:github_token)
        ()
    in
    let safe_body =
      Sandwalk_domain_api.Redact.string ~secret:github_token resp.body
    in
    (match
       Sandwalk_domain_api.Render.github_readme ~owner ~repo ~body:safe_body
     with
     | Error Binary_content ->
       Deferred.return (Error (68, "GitHub README appears to be binary"))
     | Error Empty_content ->
       Deferred.return (Error (68, "GitHub README is empty"))
     | Ok raw_markdown ->
       let markdown =
         Sandwalk_domain_api.Redact.string ~secret:github_token raw_markdown
       in
       let is_json =
         String.is_substring
           (String.lowercase resp.content_type)
           ~substring:"application/json"
       in
       let original_filename =
         if is_json then "original.json" else "original.txt"
       in
       let original_content =
         if is_json && not (String.equal markdown raw_markdown)
         then (
           match Or_error.try_with (fun () -> Yojson.Safe.from_string safe_body) with
           | Ok (`Assoc fields) ->
             let scrubbed =
               `Assoc
                 (List.map fields ~f:(fun (k, v) ->
                    if String.equal k "content"
                    then k, `String "[REDACTED]"
                    else k, Sandwalk_domain_api.Redact.json ~secret:github_token v))
             in
             Yojson.Safe.to_string scrubbed ^ "\n"
           | _ -> safe_body)
         else safe_body
       in
       Deferred.return
         (Ok
            { original_filename
            ; original_content
            ; markdown
            ; final_url = Sandwalk_domain_api.Route.canonical_url route
            ; endpoint_origin = endpoints.github_api
            ; http_status = resp.status
            ; http_content_type = resp.content_type
            ; pandoc_filter_path = None
            }))
  | Github_issue { owner; repo; kind; number } ->
    let issue_url =
      Sandwalk_domain_api.Route.github_issue_url
        ~origin:endpoints.github_api
        ~owner
        ~repo
        ~number
    in
    let comments_url =
      Sandwalk_domain_api.Route.github_issue_comments_url
        ~origin:endpoints.github_api
        ~owner
        ~repo
        ~number
    in
    let headers =
      github_headers
        ~accept:"application/vnd.github+json"
        ~token:github_token
    in
    let%bind issue_resp =
      fetch_http
        ~secret:github_token
        ~temp_dir:output_directory
        ~temp_name:".domain-api-issue.tmp"
        ~url:issue_url
        ~headers
        ()
    in
    let%bind issue_json =
      Deferred.return (parse_json_or_fallback ~label:"GitHub issue" issue_resp.body)
    in
    let has_zero_comments =
      match issue_json with
      | `Assoc fields ->
        (match List.Assoc.find fields "comments" ~equal:String.equal with
         | Some (`Int 0) -> true
         | _ -> false)
      | _ -> false
    in
    let%bind comments_json =
      if has_zero_comments
      then Deferred.return (Ok (`List []))
      else (
        let%bind comments_resp =
          fetch_http
            ~secret:github_token
            ~temp_dir:output_directory
            ~temp_name:".domain-api-comments.tmp"
            ~url:comments_url
            ~headers
            ()
        in
        Deferred.return
          (parse_json_or_fallback ~label:"GitHub comments" comments_resp.body))
    in
    let safe_issue =
      Sandwalk_domain_api.Redact.json ~secret:github_token issue_json
    in
    let safe_comments =
      Sandwalk_domain_api.Redact.json ~secret:github_token comments_json
    in
    let combined_json =
      `Assoc [ "issue", safe_issue; "comments", safe_comments ]
    in
    (match
       Sandwalk_domain_api.Render.github_issue
         ~owner
         ~repo
         ~kind
         ~number
         ~issue_json:safe_issue
         ~comments_json:safe_comments
     with
     | Error msg -> Deferred.return (Error (68, msg))
     | Ok markdown ->
       Deferred.return
         (Ok
            { original_filename = "original.json"
            ; original_content = Yojson.Safe.to_string combined_json ^ "\n"
            ; markdown
            ; final_url = Sandwalk_domain_api.Route.canonical_url route
            ; endpoint_origin = endpoints.github_api
            ; http_status = issue_resp.status
            ; http_content_type = issue_resp.content_type
            ; pandoc_filter_path = None
            }))
  | Wikipedia { lang; title; encoded_title } ->
    let%bind filter_path =
      Deferred.return
        (resolve_web_html_filter () |> Result.map_error ~f:(fun msg -> 66, msg))
    in
    let endpoint_origin, target_url =
      Sandwalk_domain_api.Route.wikipedia_rest_html_url
        ~origin_override:endpoints.wikipedia_override
        ~lang
        ~encoded_title
    in
    let%bind resp =
      fetch_http
        ~secret:None
        ~temp_dir:output_directory
        ~temp_name:".domain-api-wiki.tmp"
        ~url:target_url
        ~headers:
          [ ( "User-Agent"
            , "sandwalk-fetch-domain-api/1 (+https://github.com/s-kostyaev/sandwalk)" )
          ; "Accept", "text/html; charset=utf-8"
          ]
        ()
    in
    let html_path = Filename.concat output_directory ".domain-api-wiki.html" in
    let%bind () =
      Deferred.map
        (Sandwalk_runtime.Atomic_file.write
           ~path:html_path
           ~temporary_suffix:"wiki"
           resp.body)
        ~f:(Result.map_error ~f:(fun err -> 68, Error.to_string_hum err))
    in
    let%bind raw_markdown =
      Monitor.protect
        (fun () -> normalize_html_with_pandoc ~filter_path ~html_path)
        ~finally:(fun () ->
          unlink_quiet html_path;
          Deferred.unit)
    in
    let display_title =
      String.map title ~f:(function
        | '_' -> ' '
        | c -> c)
    in
    let markdown =
      Sandwalk_domain_api.Render.ensure_h1_heading
        ~title:display_title
        raw_markdown
    in
    Deferred.return
      (Ok
         { original_filename = "original.html"
         ; original_content = resp.body
         ; markdown
         ; final_url = Sandwalk_domain_api.Route.canonical_url route
         ; endpoint_origin
         ; http_status = resp.status
         ; http_content_type = resp.content_type
         ; pandoc_filter_path = Some filter_path
         })
  | Hacker_news { id } ->
    let target_url =
      Sandwalk_domain_api.Route.hn_item_url ~origin:endpoints.hn_api ~id
    in
    let%bind resp =
      fetch_http
        ~secret:None
        ~temp_dir:output_directory
        ~temp_name:".domain-api-hn.tmp"
        ~url:target_url
        ~headers:
          [ "User-Agent", "sandwalk-fetch-domain-api/1"
          ; "Accept", "application/json"
          ]
        ()
    in
    let%bind item_json =
      Deferred.return (parse_json_or_fallback ~label:"Hacker News" resp.body)
    in
    (match Sandwalk_domain_api.Render.hacker_news item_json with
     | Error msg -> Deferred.return (Error (68, msg))
     | Ok markdown ->
       Deferred.return
         (Ok
            { original_filename = "original.json"
            ; original_content = resp.body
            ; markdown
            ; final_url = Sandwalk_domain_api.Route.canonical_url route
            ; endpoint_origin = endpoints.hn_api
            ; http_status = resp.status
            ; http_content_type = resp.content_type
            ; pandoc_filter_path = None
            }))
  | Stack_exchange { site; question_id } ->
    let%bind filter_path =
      Deferred.return
        (resolve_web_html_filter () |> Result.map_error ~f:(fun msg -> 66, msg))
    in
    let question_url =
      Sandwalk_domain_api.Route.stackexchange_question_url
        ~origin:endpoints.stackexchange_api
        ~site
        ~question_id
    in
    let answers_url =
      Sandwalk_domain_api.Route.stackexchange_answers_url
        ~origin:endpoints.stackexchange_api
        ~site
        ~question_id
    in
    let headers =
      [ "User-Agent", "sandwalk-fetch-domain-api/1"
      ; "Accept", "application/json"
      ]
    in
    let%bind q_resp =
      fetch_http
        ~secret:None
        ~temp_dir:output_directory
        ~temp_name:".domain-api-se-q.tmp"
        ~url:question_url
        ~headers
        ()
    in
    let%bind a_resp =
      fetch_http
        ~secret:None
        ~temp_dir:output_directory
        ~temp_name:".domain-api-se-a.tmp"
        ~url:answers_url
        ~headers
        ()
    in
    let%bind q_json =
      Deferred.return
        (parse_json_or_fallback ~label:"Stack Exchange question" q_resp.body)
    in
    let%bind a_json =
      Deferred.return
        (parse_json_or_fallback ~label:"Stack Exchange answers" a_resp.body)
    in
    let%bind html, final_url =
      Deferred.return
        (Sandwalk_domain_api.Render.stack_exchange_html
           ~site
           ~question_id
           ~question_json:q_json
           ~answers_json:a_json
         |> Result.map_error ~f:(fun msg -> 68, msg))
    in
    let html_path = Filename.concat output_directory ".domain-api-se.html" in
    let%bind () =
      Deferred.map
        (Sandwalk_runtime.Atomic_file.write
           ~path:html_path
           ~temporary_suffix:"se"
           html)
        ~f:(Result.map_error ~f:(fun err -> 68, Error.to_string_hum err))
    in
    let%bind markdown =
      Monitor.protect
        (fun () -> normalize_html_with_pandoc ~filter_path ~html_path)
        ~finally:(fun () ->
          unlink_quiet html_path;
          Deferred.unit)
    in
    let combined_json = `Assoc [ "question", q_json; "answers", a_json ] in
    Deferred.return
      (Ok
         { original_filename = "original.json"
         ; original_content = Yojson.Safe.to_string combined_json ^ "\n"
         ; markdown
         ; final_url
         ; endpoint_origin = endpoints.stackexchange_api
         ; http_status = q_resp.status
         ; http_content_type = q_resp.content_type
         ; pandoc_filter_path = Some filter_path
         })
;;

let run_inner ~url ~output_directory ~route ~endpoints ~github_token =
  let open Deferred.Result.Let_syntax in
  let%bind () =
    Deferred.map
      (Deferred.Or_error.try_with (fun () ->
         In_thread.run (fun () -> Core_unix.mkdir_p output_directory)))
      ~f:(Result.map_error ~f:(fun err ->
        69, sprintf "cannot create output directory: %s" (Error.to_string_hum err)))
  in
  let%bind artifacts =
    execute_route ~route ~endpoints ~github_token ~output_directory
  in
  let%bind () =
    if String.is_empty (String.strip artifacts.markdown)
    then Deferred.return (Error (68, "normalized document is empty"))
    else Deferred.return (Ok ())
  in
  let original_path =
    Filename.concat output_directory artifacts.original_filename
  in
  let document_path = Filename.concat output_directory "document.md" in
  let manifest_path = Filename.concat output_directory "manifest.json" in
  let write_file ~path ~suffix content =
    Deferred.map
      (Sandwalk_runtime.Atomic_file.write ~path ~temporary_suffix:suffix content)
      ~f:(Result.map_error ~f:(fun err -> 69, Error.to_string_hum err))
  in
  let%bind () =
    write_file ~path:original_path ~suffix:"orig" artifacts.original_content
  in
  let%bind () =
    write_file ~path:document_path ~suffix:"doc" artifacts.markdown
  in
  let%bind () = check_mq ~document_path in
  let sha256_file path =
    Deferred.map
      (Sandwalk_runtime.File_digest.sha256 ~path)
      ~f:(Result.map_error ~f:(fun err -> 69, Error.to_string_hum err))
  in
  let%bind input_sha256 = sha256_file original_path in
  let%bind document_sha256 = sha256_file document_path in
  let%bind filter_sha256 =
    match artifacts.pandoc_filter_path with
    | None -> Deferred.return (Ok None)
    | Some path ->
      let%map digest = sha256_file path in
      Some digest
  in
  let adapter_name = Sandwalk_domain_api.Route.adapter_name route in
  let extraction_profile = Sandwalk_domain_api.Route.extraction_profile route in
  let config_payload =
    sprintf
      "%s\n%s\n%s\n%s\n"
      adapter_name
      extraction_profile
      artifacts.endpoint_origin
      (Option.value filter_sha256 ~default:"")
  in
  let%bind config_sha256 =
    Deferred.map
      (Sandwalk_runtime.File_digest.sha256_string config_payload)
      ~f:(Result.map_error ~f:(fun err -> 69, Error.to_string_hum err))
  in
  let%bind mq_version =
    Deferred.map (first_line_version ~prog:"mq") ~f:(fun v -> Ok v)
  in
  let%bind pandoc_version =
    match artifacts.pandoc_filter_path with
    | None -> Deferred.return (Ok None)
    | Some _ ->
      Deferred.map (first_line_version ~prog:"pandoc") ~f:(fun v -> Ok (Some v))
  in
  let adapter_fields =
    List.filter_opt
      [ Some ("name", `String adapter_name)
      ; Some ("protocol_version", `Int 1)
      ; Some ("extraction_profile", `String extraction_profile)
      ; Some ("endpoint_origin", `String artifacts.endpoint_origin)
      ; Some ("mq_version", `String mq_version)
      ; Option.map pandoc_version ~f:(fun v -> "pandoc_version", `String v)
      ; Option.map filter_sha256 ~f:(fun h -> "filter_sha256", `String h)
      ]
  in
  let manifest_json =
    `Assoc
      [ "protocol", `String "sandwalk.fetch-manifest.v1"
      ; "adapter", `Assoc adapter_fields
      ; "requested_url", `String url
      ; "final_url", `String artifacts.final_url
      ; "document_media_type", `String "text/markdown"
      ; ( "http"
        , `Assoc
            [ "status", `Int artifacts.http_status
            ; "content_type", `String artifacts.http_content_type
            ] )
      ; ( "hashes"
        , `Assoc
            [ "input_sha256", `String input_sha256
            ; "normalized_document_sha256", `String document_sha256
            ; "sanitized_configuration_sha256", `String config_sha256
            ] )
      ; ( "artifacts"
        , `Assoc
            [ "document", `String "document.md"
            ; "original", `String artifacts.original_filename
            ] )
      ; ( "queryability_check"
        , `Assoc
            [ "tool", `String "mq"
            ; "query", `String ".tree"
            ; "ok", `Bool true
            ] )
      ]
  in
  let%bind () =
    match Sandwalk_protocol.Fetch_adapter.validate_manifest manifest_json with
    | Ok () -> Deferred.return (Ok ())
    | Error _ ->
      Deferred.return (Error (68, "generated manifest failed validation"))
  in
  let%bind () =
    write_file
      ~path:manifest_path
      ~suffix:"manifest"
      (Yojson.Safe.pretty_to_string manifest_json ^ "\n")
  in
  let result_json =
    `Assoc
      [ "protocol", `String "sandwalk.fetch-result.v1"
      ; "manifest", `String manifest_path
      ]
  in
  Core.printf "%s\n%!" (Yojson.Safe.to_string result_json);
  Deferred.return (Ok ())
;;

let run () =
  let%bind stdin_text = Reader.contents (Lazy.force Reader.stdin) in
  match parse_request stdin_text with
  | Error msg ->
    print_redacted_error ~secret:None msg;
    Deferred.return 64
  | Ok (url, output_directory) ->
    (match Sandwalk_domain_api.Route.match_url url with
     | None ->
       Core.eprintf "URL does not match any supported domain API route\n%!";
       Deferred.return 67
     | Some route ->
       (match load_github_token () with
        | Error msg ->
          print_redacted_error ~secret:None msg;
          Deferred.return 64
        | Ok github_token ->
          (match load_endpoints () with
           | Error msg ->
             print_redacted_error ~secret:github_token msg;
             Deferred.return 64
           | Ok endpoints ->
             (match%map
                run_inner
                  ~url
                  ~output_directory
                  ~route
                  ~endpoints
                  ~github_token
              with
              | Ok () -> 0
              | Error (code, msg) ->
                print_redacted_error ~secret:github_token msg;
                code))))
;;

let () =
  don't_wait_for
    (let%bind exit_code =
       match%map Monitor.try_with run with
       | Ok code -> code
       | Error exn ->
         let secret =
           Sys.getenv "GITHUB_TOKEN"
           |> Option.map ~f:String.strip
           |> Option.filter ~f:(Fn.non String.is_empty)
         in
         print_redacted_error ~secret (Exn.to_string exn);
         68
     in
     Shutdown.exit exit_code);
  never_returns (Scheduler.go ())
;;
