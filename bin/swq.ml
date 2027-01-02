open! Core
open! Async

let print_success result =
  Sandwalk_protocol.Envelope.success ~result ()
  |> Sandwalk_protocol.Envelope.render
  |> print_endline;
  Shutdown.exit 0
;;

let print_failure_and_exit ?next ~code ~message () =
  Sandwalk_protocol.Envelope.failure ?next ~code ~message ()
  |> Sandwalk_protocol.Envelope.render
  |> print_endline;
  Shutdown.exit 1
;;

let resolve_absolute_path path =
  if Filename.is_absolute path
  then path
  else Filename.concat (Sys_unix.getcwd ()) path
;;

let swq_cache_root () =
  resolve_absolute_path (Sandwalk_runtime.default_swq_cache_directory ())
;;

let rec remove_tree path =
  match
    try Some (Core_unix.lstat path) with
    | Core_unix.Unix_error (Core_unix.ENOENT, _, _) -> None
  with
  | None -> ()
  | Some stat ->
    (match stat.st_kind with
     | Core_unix.S_DIR ->
       Sys_unix.ls_dir path
       |> List.iter ~f:(fun entry -> remove_tree (Filename.concat path entry));
       Core_unix.rmdir path
     | _ -> Core_unix.unlink path)
;;

let safe_remove_tree path =
  try remove_tree path with
  | _ -> ()
;;

let has_supported_fetch_scheme url =
  List.exists
    [ "http://"; "https://"; "file://"; "info://texiq/"; "qmd://" ]
    ~f:(fun prefix -> String.is_prefix url ~prefix)
;;

let prepare_output_directory ~out_dir =
  match out_dir with
  | Some raw_path ->
    let trimmed = String.strip raw_path in
    if String.is_empty trimmed
    then
      Deferred.return
        (Error ("INVALID_OUTPUT_DIRECTORY", "Output directory must not be empty."))
    else (
      let path = resolve_absolute_path trimmed in
      In_thread.run (fun () ->
        match
          try Some (Core_unix.lstat path) with
          | Core_unix.Unix_error (Core_unix.ENOENT, _, _) -> None
        with
        | None ->
          (try
             Core_unix.mkdir_p path;
             Ok (path, false)
           with
           | exn ->
             Error
               ( "INVALID_OUTPUT_DIRECTORY"
               , sprintf
                   "Could not create output directory [environment]: %s"
                   (Exn.to_string exn) ))
        | Some stat ->
          (match stat.st_kind with
           | Core_unix.S_DIR ->
             (try
                match Sys_unix.ls_dir path with
                | [] -> Ok (path, false)
                | _ ->
                  Error
                    ( "INVALID_OUTPUT_DIRECTORY"
                    , "Output directory must be empty or not yet exist." )
              with
              | exn ->
                Error
                  ( "INVALID_OUTPUT_DIRECTORY"
                  , sprintf
                      "Could not inspect output directory [environment]: %s"
                      (Exn.to_string exn) ))
           | _ ->
             Error
               ( "INVALID_OUTPUT_DIRECTORY"
               , "Output path already exists and is not a directory." ))))
  | None ->
    let now = Time_float_unix.now () in
    In_thread.run (fun () ->
      let cache_root = swq_cache_root () in
      let invocation_id = Sandwalk_runtime.invocation_id ~now in
      let path = Filename.concat cache_root ("fetch-" ^ invocation_id) in
      try
        Core_unix.mkdir_p path;
        Ok (path, true)
      with
      | exn ->
        Error
          ( "INVALID_OUTPUT_DIRECTORY"
          , sprintf
              "Could not create cache output directory [environment]: %s"
              (Exn.to_string exn) ))
;;

let search_command =
  Async.Command.async
    ~summary:"Run one stateless search using Sandwalk search adapters."
    (let%map_open.Command query = anon ("QUERY" %: string)
     and limit =
       flag
         "--limit"
         (optional_with_default 10 int)
         ~doc:"INT Maximum number of search results (1-25, default 10)"
     and source_root =
       flag
         "--source-root"
         (optional string)
         ~doc:"PATH Local source root for ugrep+ or texiq search"
     and source_index =
       flag
         "--source-index"
         (optional string)
         ~doc:"PATH Local QMD semantic index directory"
     and adapter =
       flag
         "--adapter"
         (optional string)
         ~doc:
           "PATH Search adapter executable (defaults to SANDWALK_SEARCH_ADAPTER \
            or sandwalk-search-searxng)"
     in
     fun () ->
       let query = String.strip query in
       if String.is_empty query || String.length query > 2048
       then
         print_failure_and_exit
           ~code:"INVALID_QUERY"
           ~message:"Search query must contain between 1 and 2048 bytes."
           ()
       else if limit < 1 || limit > 25
       then
         print_failure_and_exit
           ~code:"INVALID_LIMIT"
           ~message:"Search limit must be between 1 and 25."
           ()
       else if Option.is_some source_root && Option.is_some source_index
       then
         print_failure_and_exit
           ~code:"CONFLICTING_SOURCE_OPTIONS"
           ~message:"Specify at most one of --source-root and --source-index."
           ()
       else (
         let semantic_index = Option.is_some source_index in
         let source_root =
           Option.first_some source_index source_root
           |> Option.map ~f:resolve_absolute_path
         in
         let adapter =
           Option.value
             adapter
             ~default:
               (Sandwalk_runtime.Dispatch.default_search_adapter
                  ?source_root
                  ~semantic_index
                  ())
         in
         let request =
           Sandwalk_protocol.Search_adapter.request
             ?source_root
             ~query
             ~limit
             ()
         in
         let timeout = Sandwalk_runtime.Dispatch.search_timeout ~adapter in
         let%bind output =
           Sandwalk_runtime.Dispatch.run_search ~adapter ~request ~timeout
         in
         match output with
         | Error (`Service detail) ->
           let message =
             if String.is_empty detail
             then "SearXNG service preparation failed [environment]."
             else
               sprintf
                 "SearXNG service preparation failed [environment]: %s"
                 detail
           in
           print_failure_and_exit
             ~next:"sandwalk search-service status"
             ~code:"SEARCH_SERVICE_FAILED"
             ~message
             ()
         | Error (`Adapter failure) ->
           print_failure_and_exit
             ~code:"SEARCH_ADAPTER_FAILED"
             ~message:
               (Sandwalk_runtime.Adapter.Failure.format_message
                  ~base:"Search adapter failed"
                  failure)
             ()
         | Ok adapter_output ->
           (match
              ( Sandwalk_protocol.Search_adapter.results adapter_output
              , Sandwalk_protocol.Search_adapter.adapter_metadata adapter_output )
            with
            | Error _, _ | _, Error _ ->
              print_failure_and_exit
                ~code:"SEARCH_PROTOCOL_ERROR"
                ~message:"Search adapter returned an invalid response."
                ()
            | Ok results, Ok adapter_metadata ->
              let rendered_results =
                List.mapi results ~f:(fun index result ->
                  `Assoc
                    [ "rank", `Int (index + 1)
                    ; "url", `String (Sandwalk_protocol.Search_adapter.url result)
                    ; ( "title"
                      , `String (Sandwalk_protocol.Search_adapter.title result) )
                    ; ( "snippet"
                      , `String (Sandwalk_protocol.Search_adapter.snippet result) )
                    ])
              in
              let result =
                `Assoc
                  [ "query", `String query
                  ; "adapter", adapter_metadata
                  ; "count", `Int (List.length rendered_results)
                  ; "results", `List rendered_results
                  ]
              in
              print_success result)))
;;

let default_cache_ttl_seconds = 1800
let url_cache_protocol = "swq.url-cache.v1"

let resolve_cache_ttl ~flag_ttl =
  match flag_ttl with
  | Some value ->
    if value < 0
    then Error "Cache TTL must be a non-negative integer (seconds)."
    else Ok value
  | None ->
    (match Sys.getenv "SWQ_CACHE_TTL" with
     | None -> Ok default_cache_ttl_seconds
     | Some raw ->
       let trimmed = String.strip raw in
       if String.is_empty trimmed
       then Ok default_cache_ttl_seconds
       else (
         match Int.of_string_opt trimmed with
         | Some value when value >= 0 -> Ok value
         | _ -> Error "SWQ_CACHE_TTL must be a non-negative integer (seconds)."))
;;

let cache_key_payload ~url ~adapter ~browser_session ~browser_headed ~source_root =
  Yojson.Safe.to_string
    (`Assoc
       [ "url", `String url
       ; "adapter", `String adapter
       ; ( "browser_session"
         , Option.value_map browser_session ~default:`Null ~f:(fun s -> `String s) )
       ; "browser_headed", `Bool browser_headed
       ; ( "source_root"
         , Option.value_map source_root ~default:`Null ~f:(fun s -> `String s) )
       ])
;;

let verify_fetch_artifacts ~output_directory =
  let manifest_path = Filename.concat output_directory "manifest.json" in
  let%bind manifest_input =
    Sandwalk_runtime.File_input.read ~path:manifest_path ~maximum_bytes:262_144
  in
  match manifest_input with
  | Error _ ->
    Deferred.return
      (Error ("FETCH_ARTIFACT_ERROR", "Fetch adapter omitted its manifest."))
  | Ok manifest_input ->
    let decoded =
      try
        Sandwalk_runtime.File_input.content manifest_input
        |> Yojson.Safe.from_string
        |> Sandwalk_protocol.Fetch_adapter.manifest
      with
      | _ -> Error Sandwalk_protocol.Fetch_adapter.Invalid_manifest
    in
    (match decoded with
     | Error _ ->
       Deferred.return
         (Error ("FETCH_PROTOCOL_ERROR", "Fetch manifest is invalid."))
     | Ok manifest ->
       let document_artifact =
         Sandwalk_protocol.Fetch_adapter.document_artifact manifest
       in
       let document_path = Filename.concat output_directory document_artifact in
       let%bind document_input =
         Sandwalk_runtime.File_input.read
           ~path:document_path
           ~maximum_bytes:52_428_800
       in
       (match document_input with
        | Error _ ->
          Deferred.return
            (Error
               ( "FETCH_ARTIFACT_ERROR"
               , "Fetch adapter omitted its primary document artifact." ))
        | Ok document_input ->
          let document_bytes =
            Sandwalk_runtime.File_input.size document_input
          in
          if document_bytes <= 0
          then
            Deferred.return
              (Error
                 ( "FETCH_ARTIFACT_ERROR"
                 , "Fetch adapter returned an empty primary document." ))
          else (
            let%bind document_digest =
              Sandwalk_runtime.File_digest.sha256 ~path:document_path
            in
            let declared_sha256 =
              Sandwalk_protocol.Fetch_adapter.document_sha256 manifest
            in
            let sha_matches =
              match document_digest with
              | Ok digest -> String.equal digest declared_sha256
              | Error _ -> false
            in
            if not sha_matches
            then
              Deferred.return
                (Error
                   ( "FETCH_ARTIFACT_ERROR"
                   , "Fetched primary document SHA-256 does not match its \
                      manifest." ))
            else
              Deferred.return
                (Ok
                   ( manifest
                   , manifest_path
                   , document_path
                   , document_bytes
                   , declared_sha256 )))))
;;

let build_fetch_result
      ~url
      ~adapter
      ~output_directory
      ~manifest
      ~manifest_path
      ~document_path
      ~document_bytes
      ~document_sha256
      ~cached
  =
  let structure_path =
    Sandwalk_protocol.Fetch_adapter.structure_artifact manifest
    |> Option.map ~f:(fun artifact -> Filename.concat output_directory artifact)
  in
  `Assoc
    [ "url", `String url
    ; "final_url", `String (Sandwalk_protocol.Fetch_adapter.final_url manifest)
    ; "adapter", `String adapter
    ; "output_directory", `String output_directory
    ; "manifest_path", `String manifest_path
    ; "document_path", `String document_path
    ; ( "document_media_type"
      , `String (Sandwalk_protocol.Fetch_adapter.document_media_type manifest) )
    ; "document_bytes", `Int document_bytes
    ; "document_sha256", `String document_sha256
    ; ( "structure_path"
      , Option.value_map structure_path ~default:`Null ~f:(fun path -> `String path) )
    ; "cached", `Bool cached
    ]
;;

let assoc_string fields key =
  match List.Assoc.find fields key ~equal:String.equal with
  | Some (`String value) -> Some value
  | _ -> None
;;

let assoc_opt_string fields key =
  match List.Assoc.find fields key ~equal:String.equal with
  | Some (`String value) -> Some (Some value)
  | Some `Null | None -> Some None
  | _ -> None
;;

let assoc_bool fields key =
  match List.Assoc.find fields key ~equal:String.equal with
  | Some (`Bool value) -> Some value
  | _ -> None
;;

let assoc_float fields key =
  match List.Assoc.find fields key ~equal:String.equal with
  | Some (`Float value) -> Some value
  | Some (`Int value) -> Some (Float.of_int value)
  | _ -> None
;;

let try_read_url_cache
      ~cache_entry_path
      ~now_epoch
      ~cache_ttl
      ~url
      ~adapter
      ~browser_session
      ~browser_headed
      ~source_root
  =
  let%bind raw =
    Sandwalk_runtime.File_input.read ~path:cache_entry_path ~maximum_bytes:65_536
  in
  match raw with
  | Error _ -> Deferred.return None
  | Ok file ->
    let parsed_dir =
      try
        match
          Sandwalk_runtime.File_input.content file |> Yojson.Safe.from_string
        with
        | `Assoc fields ->
          let open Option.Let_syntax in
          let%bind protocol = assoc_string fields "protocol" in
          let%bind cached_at = assoc_float fields "cached_at_epoch" in
          let%bind cached_url = assoc_string fields "url" in
          let%bind cached_adapter = assoc_string fields "adapter" in
          let%bind cached_session = assoc_opt_string fields "browser_session" in
          let%bind cached_headed = assoc_bool fields "browser_headed" in
          let%bind cached_source_root = assoc_opt_string fields "source_root" in
          let%bind output_directory = assoc_string fields "output_directory" in
          let age = now_epoch -. cached_at in
          if
            String.equal protocol url_cache_protocol
            && String.equal cached_url url
            && String.equal cached_adapter adapter
            && Option.equal String.equal cached_session browser_session
            && Bool.equal cached_headed browser_headed
            && Option.equal String.equal cached_source_root source_root
            && Float.( >= ) age (-5.0)
            && Float.( <= ) age (Float.of_int cache_ttl)
            && Filename.is_absolute output_directory
          then Some output_directory
          else None
        | _ -> None
      with
      | _ -> None
    in
    (match parsed_dir with
     | None -> Deferred.return None
     | Some output_directory ->
       let%bind is_dir =
         In_thread.run (fun () ->
           try
             match (Core_unix.lstat output_directory).st_kind with
             | Core_unix.S_DIR -> true
             | _ -> false
           with
           | _ -> false)
       in
       if not is_dir
       then Deferred.return None
       else (
         match%map verify_fetch_artifacts ~output_directory with
         | Error _ -> None
         | Ok
             ( manifest
             , manifest_path
             , document_path
             , document_bytes
             , document_sha256 ) ->
           Some
             (build_fetch_result
                ~url
                ~adapter
                ~output_directory
                ~manifest
                ~manifest_path
                ~document_path
                ~document_bytes
                ~document_sha256
                ~cached:true)))
;;

let write_url_cache_entry
      ~cache_entry_path
      ~now
      ~url
      ~adapter
      ~browser_session
      ~browser_headed
      ~source_root
      ~output_directory
  =
  let now_epoch = Time_float.to_span_since_epoch now |> Time_float.Span.to_sec in
  let payload =
    `Assoc
      [ "protocol", `String url_cache_protocol
      ; "cached_at_epoch", `Float now_epoch
      ; "url", `String url
      ; "adapter", `String adapter
      ; ( "browser_session"
        , Option.value_map browser_session ~default:`Null ~f:(fun s -> `String s) )
      ; "browser_headed", `Bool browser_headed
      ; ( "source_root"
        , Option.value_map source_root ~default:`Null ~f:(fun s -> `String s) )
      ; "output_directory", `String output_directory
      ]
    |> Yojson.Safe.to_string
  in
  let parent = Filename.dirname cache_entry_path in
  let%bind dir_ok =
    In_thread.run (fun () ->
      try
        Core_unix.mkdir_p ~perm:0o700 parent;
        true
      with
      | _ -> false)
  in
  if not dir_ok
  then Deferred.return ()
  else (
    let suffix = Sandwalk_runtime.invocation_id ~now in
    Sandwalk_runtime.Atomic_file.write
      ~path:cache_entry_path
      ~temporary_suffix:suffix
      (payload ^ "\n")
    >>| Fn.const ())
;;

let fetch_command =
  Async.Command.async
    ~summary:"Fetch one URL or locator using Sandwalk fetch adapters."
    (let%map_open.Command url = anon ("URL" %: string)
     and out_dir =
       flag
         "--out-dir"
         (optional string)
         ~doc:"PATH Empty or non-existent directory for fetched artifacts"
     and source_root =
       flag
         "--source-root"
         (optional string)
         ~doc:"PATH Authorized local source root for file, texiq, or qmd fetch"
     and adapter =
       flag
         "--adapter"
         (optional string)
         ~doc:"PATH Fetch adapter executable (defaults by URL scheme)"
     and browser_session =
       flag
         "--browser-session"
         (optional string)
         ~doc:
           "SLUG Optional persistent ixprobe browser session (e.g. after \
            `ixprobe handoff` login)"
     and browser_headed =
       flag
         "--headed"
         no_arg
         ~doc:
           "Render via ixprobe in a visible headed browser window (useful for \
            bot-sensitive sites)"
     and no_cache =
       flag
         "--no-cache"
         no_arg
         ~doc:
           "Bypass the stateless swq URL cache (always fetch fresh when \
            --out-dir is omitted)"
     and cache_ttl =
       flag
         "--cache-ttl"
         (optional int)
         ~doc:
           "SECONDS TTL for stateless swq URL cache when --out-dir is omitted \
            (default 1800 or SWQ_CACHE_TTL; 0 disables cache reads)"
     in
     fun () ->
       let url = String.strip url in
       let validated_session =
         match browser_session with
         | None -> Ok None
         | Some raw ->
           (match Sandwalk_core.Slug.of_string raw with
            | Ok s -> Ok (Some (Sandwalk_core.Slug.to_string s))
            | Error err -> Error (Sandwalk_core.Slug.Error.message err))
       in
       match validated_session with
       | Error message ->
         print_failure_and_exit ~code:"INVALID_BROWSER_SESSION" ~message ()
       | Ok browser_session ->
       match resolve_cache_ttl ~flag_ttl:cache_ttl with
       | Error message ->
         print_failure_and_exit ~code:"INVALID_CACHE_TTL" ~message ()
       | Ok cache_ttl ->
       if String.is_empty url || String.length url > 2048
       then
         print_failure_and_exit
           ~code:"INVALID_URL"
           ~message:"Fetch URL must contain between 1 and 2048 bytes."
           ()
       else if Option.is_none adapter && not (has_supported_fetch_scheme url)
       then
         print_failure_and_exit
           ~code:"INVALID_URL"
           ~message:
             "Unsupported URL scheme; expected http://, https://, file://, \
              info://texiq/, or qmd:// (or pass --adapter explicitly)."
           ()
       else (
         let adapter =
           Option.value
             adapter
             ~default:(Sandwalk_runtime.Dispatch.default_fetch_adapter url)
         in
         let source_root = Option.map source_root ~f:resolve_absolute_path in
         let use_url_cache = Option.is_none out_dir in
         let%bind cache_entry_path =
           if not use_url_cache
           then Deferred.return None
           else (
             let key_input =
               cache_key_payload
                 ~url
                 ~adapter
                 ~browser_session
                 ~browser_headed
                 ~source_root
             in
             match%map Sandwalk_runtime.File_digest.sha256_string key_input with
             | Error _ -> None
             | Ok key_sha256 ->
               let cache_root = swq_cache_root () in
               Some
                 (Filename.concat
                    (Filename.concat cache_root "url-cache")
                    (key_sha256 ^ ".json")))
         in
         let%bind cached_result =
           match cache_entry_path with
           | Some cache_entry_path when (not no_cache) && cache_ttl > 0 ->
             let now_epoch =
               Time_float_unix.now ()
               |> Time_float.to_span_since_epoch
               |> Time_float.Span.to_sec
             in
             try_read_url_cache
               ~cache_entry_path
               ~now_epoch
               ~cache_ttl
               ~url
               ~adapter
               ~browser_session
               ~browser_headed
               ~source_root
           | _ -> Deferred.return None
         in
         match cached_result with
         | Some result -> print_success result
         | None ->
           let%bind prepared_dir = prepare_output_directory ~out_dir in
           (match prepared_dir with
            | Error (code, message) -> print_failure_and_exit ~code ~message ()
            | Ok (output_directory, owns_output_directory) ->
              let fail ?next ~code ~message () =
                let%bind () =
                  if owns_output_directory
                  then In_thread.run (fun () -> safe_remove_tree output_directory)
                  else return ()
                in
                print_failure_and_exit ?next ~code ~message ()
              in
              let request =
                Sandwalk_protocol.Fetch_adapter.request
                  ?source_root
                  ?browser_session
                  ~browser_headed
                  ~url
                  ~output_directory
                  ()
              in
              let timeout =
                Sandwalk_runtime.Dispatch.fetch_timeout ~url ~adapter
              in
              let%bind adapter_output =
                Sandwalk_runtime.Adapter.run_json
                  ~executable:adapter
                  ~request
                  ~timeout
                  ~maximum_output_bytes:65_536
                  ()
              in
              (match adapter_output with
               | Error failure ->
                 fail
                   ~code:"FETCH_ADAPTER_FAILED"
                   ~message:
                     (Sandwalk_runtime.Adapter.Failure.format_message
                        ~base:"Fetch adapter failed"
                        failure)
                   ()
               | Ok _ ->
                 (match%bind verify_fetch_artifacts ~output_directory with
                  | Error (code, message) -> fail ~code ~message ()
                  | Ok
                      ( manifest
                      , manifest_path
                      , document_path
                      , document_bytes
                      , document_sha256 ) ->
                    let%bind () =
                      match cache_entry_path with
                      | Some cache_entry_path when not no_cache ->
                        write_url_cache_entry
                          ~cache_entry_path
                          ~now:(Time_float_unix.now ())
                          ~url
                          ~adapter
                          ~browser_session
                          ~browser_headed
                          ~source_root
                          ~output_directory
                      | _ -> Deferred.return ()
                    in
                    let result =
                      build_fetch_result
                        ~url
                        ~adapter
                        ~output_directory
                        ~manifest
                        ~manifest_path
                        ~document_path
                        ~document_bytes
                        ~document_sha256
                        ~cached:false
                    in
                    print_success result)))))
;;

let command =
  Command.group
    ~summary:"Stateless search and fetch CLI over Sandwalk adapters."
    [ "search", search_command; "fetch", fetch_command ]
;;

let () = Command_unix.run ~version:"0.11.0" command
