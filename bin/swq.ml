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
      let cache_root = Sandwalk_runtime.default_swq_cache_directory () in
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
         let%bind prepared_dir = prepare_output_directory ~out_dir in
         match prepared_dir with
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
              let manifest_path =
                Filename.concat output_directory "manifest.json"
              in
              let%bind manifest_input =
                Sandwalk_runtime.File_input.read
                  ~path:manifest_path
                  ~maximum_bytes:262_144
              in
              (match manifest_input with
               | Error _ ->
                 fail
                   ~code:"FETCH_ARTIFACT_ERROR"
                   ~message:"Fetch adapter omitted its manifest."
                   ()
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
                    fail
                      ~code:"FETCH_PROTOCOL_ERROR"
                      ~message:"Fetch manifest is invalid."
                      ()
                  | Ok manifest ->
                    let document_artifact =
                      Sandwalk_protocol.Fetch_adapter.document_artifact manifest
                    in
                    let document_path =
                      Filename.concat output_directory document_artifact
                    in
                    let%bind document_input =
                      Sandwalk_runtime.File_input.read
                        ~path:document_path
                        ~maximum_bytes:52_428_800
                    in
                    (match document_input with
                     | Error _ ->
                       fail
                         ~code:"FETCH_ARTIFACT_ERROR"
                         ~message:
                           "Fetch adapter omitted its primary document artifact."
                         ()
                     | Ok document_input ->
                       let document_bytes =
                         Sandwalk_runtime.File_input.size document_input
                       in
                       if document_bytes <= 0
                       then
                         fail
                           ~code:"FETCH_ARTIFACT_ERROR"
                           ~message:
                             "Fetch adapter returned an empty primary document."
                           ()
                       else (
                         let%bind document_digest =
                           Sandwalk_runtime.File_digest.sha256
                             ~path:document_path
                         in
                         let declared_sha256 =
                           Sandwalk_protocol.Fetch_adapter.document_sha256
                             manifest
                         in
                         let sha_matches =
                           match document_digest with
                           | Ok digest -> String.equal digest declared_sha256
                           | Error _ -> false
                         in
                         if not sha_matches
                         then
                           fail
                             ~code:"FETCH_ARTIFACT_ERROR"
                             ~message:
                               "Fetched primary document SHA-256 does not match \
                                its manifest."
                             ()
                         else (
                           let structure_path =
                             Sandwalk_protocol.Fetch_adapter.structure_artifact
                               manifest
                             |> Option.map ~f:(fun artifact ->
                               Filename.concat output_directory artifact)
                           in
                           let result =
                             `Assoc
                               [ "url", `String url
                               ; ( "final_url"
                                 , `String
                                     (Sandwalk_protocol.Fetch_adapter.final_url
                                        manifest) )
                               ; "adapter", `String adapter
                               ; "output_directory", `String output_directory
                               ; "manifest_path", `String manifest_path
                               ; "document_path", `String document_path
                               ; ( "document_media_type"
                                 , `String
                                     (Sandwalk_protocol.Fetch_adapter
                                      .document_media_type
                                        manifest) )
                               ; "document_bytes", `Int document_bytes
                               ; "document_sha256", `String declared_sha256
                               ; ( "structure_path"
                                 , Option.value_map
                                     structure_path
                                     ~default:`Null
                                     ~f:(fun path -> `String path) )
                               ]
                           in
                           print_success result))))))))
;;

let command =
  Command.group
    ~summary:"Stateless search and fetch CLI over Sandwalk adapters."
    [ "search", search_command; "fetch", fetch_command ]
;;

let () = Command_unix.run ~version:"0.10.0" command
