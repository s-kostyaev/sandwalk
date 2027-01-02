open! Core
open! Async

module Workspace = struct
  type t =
    { root : string
    ; database_path : string
    ; events_path : string
    ; resume_path : string
    ; research_plan_path : string
    ; research_plan_lock_path : string
    ; writer_pack_path : string
    ; report_path : string
    ; sources_path : string
    ; report_pdf_path : string
    ; gc_raw_plan_path : string
    ; work_packet_path : string
    ; work_input_path : string
    }

  let root t = t.root
  let database_path t = t.database_path
  let events_path t = t.events_path
  let resume_path t = t.resume_path
  let research_plan_path t = t.research_plan_path
  let research_plan_lock_path t = t.research_plan_lock_path
  let writer_pack_path t = t.writer_pack_path
  let report_path t = t.report_path
  let sources_path t = t.sources_path
  let report_pdf_path t = t.report_pdf_path
  let gc_raw_plan_path t = t.gc_raw_plan_path
  let work_packet_path t = t.work_packet_path
  let work_input_path t = t.work_input_path
  let temporary_fetch_path t ~invocation_id =
    Filename.concat t.root ("artifacts/temporary/fetch-" ^ invocation_id)
  ;;

  let temporary_export_path t ~invocation_id =
    Filename.concat t.root ("artifacts/temporary/export-" ^ invocation_id)
  ;;

  let snapshot_path t snapshot_id =
    Filename.concat
      t.root
      ("artifacts/snapshots/" ^ Sandwalk_core.Snapshot_id.to_string snapshot_id)
  ;;

  let excerpt_path t excerpt_id =
    Filename.concat
      t.root
      ("artifacts/excerpts/" ^ Sandwalk_core.Excerpt_id.to_string excerpt_id ^ ".md")
  ;;

  let temporary_visual_path t ~invocation_id =
    Filename.concat t.root ("artifacts/temporary/visual-" ^ invocation_id)
  ;;

  let visual_path t visual_id =
    Filename.concat
      t.root
      ("artifacts/visuals/" ^ Sandwalk_core.Visual_id.to_string visual_id)
  ;;

  let resolve ~directory_prefix ~slug =
    let root =
      Filename.concat directory_prefix (Sandwalk_core.Slug.to_string slug)
    in
    { root
    ; database_path = Filename.concat root "database/sandwalk.sqlite3"
    ; events_path = Filename.concat root "logs/events.jsonl"
    ; resume_path = Filename.concat root "artifacts/resume/workspace.md"
    ; research_plan_path = Filename.concat root "exports/research-plan.md"
    ; research_plan_lock_path =
        Filename.concat root "artifacts/temporary/research-plan.lock"
    ; writer_pack_path = Filename.concat root "exports/writer-pack.md"
    ; report_path = Filename.concat root "exports/report.md"
    ; sources_path = Filename.concat root "exports/sources.md"
    ; report_pdf_path = Filename.concat root "exports/report.pdf"
    ; gc_raw_plan_path = Filename.concat root "artifacts/gc-raw-plan.json"
    ; work_packet_path = Filename.concat root "artifacts/work/current.json"
    ; work_input_path = Filename.concat root "artifacts/work/current-input"
    }
  ;;

  let create_layout ~directory_prefix ~slug =
    let t = resolve ~directory_prefix ~slug in
    let directories =
      [ "database"
      ; "artifacts/snapshots"
      ; "artifacts/excerpts"
      ; "artifacts/visuals"
      ; "artifacts/resume"
      ; "artifacts/work"
      ; "artifacts/temporary"
      ; "exports"
      ; "logs"
      ]
    in
    Deferred.Or_error.try_with (fun () ->
      let%bind () = Unix.mkdir ~p:() t.root in
      let%map () =
        Deferred.List.iter directories ~how:`Sequential ~f:(fun directory ->
          Unix.mkdir ~p:() (Filename.concat t.root directory))
      in
      t)
  ;;
end

module Audit = struct
  type summary =
    { command : string
    ; timestamp : string
    ; outcome : string
    ; error_code : string option
    }

  type history =
    { recent_commands : summary list
    ; unmatched_commands : string list
    }

  let recent_commands t = t.recent_commands
  let unmatched_commands t = t.unmatched_commands
  let summary_command t = t.command
  let summary_timestamp t = t.timestamp
  let summary_outcome t = t.outcome
  let summary_error_code t = t.error_code

  let write_all file_descriptor value =
    let rec loop position =
      if position = String.length value
      then ()
      else
        let written =
          Core_unix.write_substring
            file_descriptor
            ~pos:position
            ~len:(String.length value - position)
            ~buf:value
        in
        loop (position + written)
    in
    loop 0
  ;;

  let append ~path event =
    Deferred.Or_error.try_with (fun () ->
      In_thread.run (fun () ->
        let file_descriptor =
          Core_unix.openfile
            path
            ~mode:[ O_WRONLY; O_CREAT; O_APPEND; O_CLOEXEC ]
            ~perm:0o600
        in
        Exn.protect
          ~f:(fun () ->
            Core_unix.flock_blocking
              file_descriptor
              Core_unix.Flock_command.lock_exclusive;
            write_all file_descriptor (Yojson.Safe.to_string event ^ "\n"))
          ~finally:(fun () -> Core_unix.close file_descriptor)))
  ;;

  let read_history ~path ~exclude_invocation_id =
    Deferred.Or_error.try_with (fun () ->
      In_thread.run (fun () ->
        let active = String.Table.create () in
        let recent = ref [] in
        let sequence = ref 0 in
        let retain_ten values = List.take values 10 in
        let file_descriptor =
          Core_unix.openfile path ~mode:[ O_RDONLY; O_CLOEXEC ] ~perm:0
        in
        Core_unix.flock_blocking
          file_descriptor
          Core_unix.Flock_command.lock_shared;
        let channel = Core_unix.in_channel_of_descr file_descriptor in
        Exn.protect
          ~f:(fun () ->
            In_channel.iter_lines channel ~f:(fun line ->
              Int.incr sequence;
              let metadata =
                try
                  line
                  |> Yojson.Safe.from_string
                  |> Sandwalk_protocol.Audit_event.metadata_of_yojson
                with
                | _ -> None
              in
              Option.iter metadata ~f:(fun metadata ->
                let invocation_id =
                  Sandwalk_protocol.Audit_event.metadata_invocation_id metadata
                in
                if not (String.equal invocation_id exclude_invocation_id)
                then (
                  let command =
                    Sandwalk_protocol.Audit_event.metadata_command metadata
                  in
                  match Sandwalk_protocol.Audit_event.metadata_kind metadata with
                  | `Started ->
                    Hashtbl.set
                      active
                      ~key:invocation_id
                      ~data:(!sequence, command)
                  | `Finished | `Failed ->
                    Hashtbl.remove active invocation_id;
                    recent :=
                      { command
                      ; timestamp =
                          Sandwalk_protocol.Audit_event.metadata_timestamp
                            metadata
                      ; outcome =
                          (Sandwalk_protocol.Audit_event.metadata_outcome metadata
                           |> Option.value ~default:"unknown")
                      ; error_code =
                          Sandwalk_protocol.Audit_event.metadata_error_code metadata
                      }
                      :: !recent;
                    recent := retain_ten !recent))))
          ~finally:(fun () -> In_channel.close channel);
        let unmatched_commands =
          Hashtbl.data active
          |> List.sort ~compare:(fun (left, _) (right, _) -> Int.compare left right)
          |> List.rev
          |> Fn.flip List.take 10
          |> List.rev
          |> List.map ~f:snd
        in
        { recent_commands = List.rev !recent; unmatched_commands }))
  ;;
end

module Atomic_file = struct
  let write_all file_descriptor value =
    let rec loop position =
      if position < String.length value
      then (
        let written =
          Core_unix.write_substring
            file_descriptor
            ~pos:position
            ~len:(String.length value - position)
            ~buf:value
        in
        loop (position + written))
    in
    loop 0
  ;;

  let write_blocking ~path ~temporary_suffix content =
    let temporary_path = path ^ ".tmp." ^ temporary_suffix in
    let renamed = ref false in
    Exn.protect
      ~f:(fun () ->
        let file_descriptor =
          Core_unix.openfile
            temporary_path
            ~mode:[ O_WRONLY; O_CREAT; O_EXCL; O_CLOEXEC ]
            ~perm:0o600
        in
        Exn.protect
          ~f:(fun () ->
            write_all file_descriptor content;
            Core_unix.fsync file_descriptor)
          ~finally:(fun () -> Core_unix.close file_descriptor);
        Core_unix.rename ~src:temporary_path ~dst:path;
        renamed := true)
      ~finally:(fun () ->
        if not !renamed
        then (
          try Core_unix.unlink temporary_path with
          | _ -> ()))
  ;;

  let write ~path ~temporary_suffix content =
    Deferred.Or_error.try_with (fun () ->
      In_thread.run (fun () -> write_blocking ~path ~temporary_suffix content))
  ;;

  let write_exclusive ~path content =
    Deferred.Or_error.try_with (fun () ->
      In_thread.run (fun () ->
        let file_descriptor =
          Core_unix.openfile
            path
            ~mode:[ O_WRONLY; O_CREAT; O_EXCL; O_CLOEXEC ]
            ~perm:0o600
        in
        Exn.protect
          ~f:(fun () ->
            write_all file_descriptor content;
            Core_unix.fsync file_descriptor)
          ~finally:(fun () -> Core_unix.close file_descriptor)))
  ;;

  let persisted_version path =
    try
      In_channel.with_file path ~f:(fun channel ->
        let open Option.Let_syntax in
        let%bind line = In_channel.input_line channel in
        let%bind value =
          String.chop_prefix line ~prefix:"<!-- sandwalk-projection-version: "
        in
        let%bind value = String.chop_suffix value ~suffix:" -->" in
        Int.of_string_opt value)
      |> Option.value ~default:(-1)
    with
    | _ -> -1
  ;;

  let write_versioned
        ~path
        ~lock_path
        ~temporary_suffix
        ~version
        content
    =
    Deferred.Or_error.try_with (fun () ->
      In_thread.run (fun () ->
        let lock =
          Core_unix.openfile
            lock_path
            ~mode:[ O_RDWR; O_CREAT; O_CLOEXEC ]
            ~perm:0o600
        in
        Exn.protect
          ~f:(fun () ->
            Core_unix.flock_blocking
              lock
              Core_unix.Flock_command.lock_exclusive;
            if version >= persisted_version path
            then write_blocking ~path ~temporary_suffix content)
          ~finally:(fun () -> Core_unix.close lock)))
  ;;
end

module File_input = struct
  type t =
    { path : string
    ; content : string
    ; size : int
    ; md5 : string
    }

  let path t = t.path
  let content t = t.content
  let size t = t.size
  let md5 t = t.md5

  let read ~path ~maximum_bytes =
    Deferred.Or_error.try_with (fun () ->
      In_thread.run (fun () ->
        let content = In_channel.read_all path in
        let size = String.length content in
        if size > maximum_bytes
        then
          failwithf
            "File %s exceeds the %d-byte limit"
            path
            maximum_bytes
            ();
        { path; content; size; md5 = Md5.digest_string content |> Md5.to_hex }))
  ;;
end

module File_digest = struct
  let parse_sha256_output stdout =
    match
      stdout |> String.split ~on:' ' |> List.find ~f:(Fn.non String.is_empty)
    with
    | Some digest
      when String.length digest = 64
           && String.for_all digest ~f:(function
             | '0' .. '9' | 'a' .. 'f' -> true
             | _ -> false) -> Ok digest
    | _ -> Or_error.error_string "Invalid SHA-256 output"
  ;;

  let run_shasum ?stdin ~args () =
    let search_path =
      Sys.getenv "PATH" |> Option.value ~default:"" |> String.split ~on:':'
    in
    let open Deferred.Or_error.Let_syntax in
    let%bind process =
      Process.create ?stdin ~prog_search_path:search_path ~prog:"shasum" ~args ()
    in
    let output = Process.collect_output_and_wait process in
    match%bind.Deferred Clock.with_timeout (Time_float.Span.of_sec 60.) output with
    | `Timeout ->
      Process.send_signal process Signal.kill;
      let%map.Deferred _ = output in
      Or_error.error_string "SHA-256 process timed out"
    | `Result output ->
      let open Or_error.Let_syntax in
      Deferred.return
        (let%bind () = Core_unix.Exit_or_signal.or_error output.exit_status in
         parse_sha256_output output.stdout)
  ;;

  let sha256 ~path = run_shasum ~args:[ "-a"; "256"; "--"; path ] ()
  let sha256_string value = run_shasum ~stdin:value ~args:[ "-a"; "256" ] ()
end

module Adapter = struct
  module Failure = struct
    type domain =
      | Contract
      | Environment
      | Stale_index
      | Target
      | Timeout
      | Protocol

    type t =
      { domain : domain
      ; exit_code : int option
      ; detail : string
      }

    let domain t = t.domain
    let exit_code t = t.exit_code
    let detail t = t.detail

    let domain_to_string = function
      | Contract -> "contract"
      | Environment -> "environment"
      | Stale_index -> "stale-index"
      | Target -> "target"
      | Timeout -> "timeout"
      | Protocol -> "protocol"
    ;;

    let compact_detail text =
      let collapsed =
        text
        |> String.split_lines
        |> List.concat_map ~f:(String.split ~on:' ')
        |> List.filter ~f:(Fn.non String.is_empty)
        |> String.concat ~sep:" "
      in
      Sandwalk_core.Utf8.truncate_bytes collapsed ~max_bytes:600
    ;;

    let classify_exit code detail =
      let lower = String.lowercase detail in
      if code = 65
      then Target
      else if
        String.is_substring lower ~substring:"is not set"
        || String.is_substring lower ~substring:"operation not permitted"
        || String.is_substring lower ~substring:"could not acquire lock"
        || String.is_substring lower ~substring:"chromium is unavailable"
        || String.is_substring lower ~substring:"scrim is unavailable"
        || String.is_substring lower ~substring:"ixprobe is unavailable"
      then Environment
      else if code = 64
      then Contract
      else if code = 75 && String.is_substring lower ~substring:"stale"
      then Stale_index
      else if List.mem [ 66; 69; 70; 77; 78; 126; 127 ] code ~equal:Int.equal
      then Environment
      else Target
    ;;

    let format_message ~base t =
      let tag =
        match t.exit_code with
        | Some code -> sprintf "%s, exit %d" (domain_to_string t.domain) code
        | None -> domain_to_string t.domain
      in
      if String.is_empty t.detail
      then sprintf "%s [%s]." base tag
      else sprintf "%s [%s]: %s" base tag t.detail
    ;;
  end

  let run_json ~executable ?(env = []) ~request ~timeout ~maximum_output_bytes () =
    let search_path =
      Sys.getenv "PATH"
      |> Option.value ~default:""
      |> String.split ~on:':'
    in
    let%bind created =
      Deferred.Or_error.try_with (fun () ->
        Process.create_exn
          ~env:(`Extend env)
          ~prog_search_path:search_path
          ~stdin:(Yojson.Safe.to_string request)
          ~prog:executable
          ~args:[]
          ())
    in
    match created with
    | Error error ->
      Deferred.return
        (Error
           { Failure.domain = Environment
           ; exit_code = None
           ; detail = Failure.compact_detail (Error.to_string_hum error)
           })
    | Ok process ->
      let output = Process.collect_output_and_wait process in
      let%bind timed = Clock.with_timeout timeout output in
      (match timed with
       | `Timeout ->
         Process.send_signal process Signal.kill;
         let%map _ = output in
         Error
           { Failure.domain = Timeout
           ; exit_code = None
           ; detail = "adapter process timed out"
           }
       | `Result output ->
         (match output.exit_status with
          | Error (`Exit_non_zero code) ->
            let detail = Failure.compact_detail output.stderr in
            Deferred.return
              (Error
                 { Failure.domain = Failure.classify_exit code detail
                 ; exit_code = Some code
                 ; detail
                 })
          | Error (`Signal signal) ->
            let stderr_detail = Failure.compact_detail output.stderr in
            let detail =
              if String.is_empty stderr_detail
              then sprintf "terminated by signal %s" (Signal.to_string signal)
              else
                sprintf
                  "terminated by signal %s: %s"
                  (Signal.to_string signal)
                  stderr_detail
            in
            Deferred.return
              (Error
                 { Failure.domain = Environment
                 ; exit_code = None
                 ; detail
                 })
          | Ok () ->
            if String.length output.stdout > maximum_output_bytes
            then
              Deferred.return
                (Error
                   { Failure.domain = Protocol
                   ; exit_code = None
                   ; detail = "adapter output exceeded its byte limit"
                   })
            else (
              match Or_error.try_with (fun () -> Yojson.Safe.from_string output.stdout) with
              | Ok json -> Deferred.return (Ok json)
              | Error error ->
                let detail =
                  let stderr_detail = Failure.compact_detail output.stderr in
                  if String.is_empty stderr_detail
                  then
                    sprintf
                      "invalid adapter JSON: %s"
                      (Failure.compact_detail (Error.to_string_hum error))
                  else stderr_detail
                in
                Deferred.return
                  (Error
                     { Failure.domain = Protocol
                     ; exit_code = None
                     ; detail
                     }))))
  ;;
end

module Searxng = struct
  type search_guard =
    { lifecycle : Core_unix.File_descr.t
    ; activity : Core_unix.File_descr.t
    ; mutable lifecycle_released : bool
    ; mutable released : bool
    }

  type connection =
    { endpoint : string
    ; mode : string
    ; image_digest : string
    ; profile : string
    ; config_sha256 : string
    ; language : string
    ; safe_search : int
    }

  let state_directory () =
    match Sys.getenv "SANDWALK_SEARXNG_STATE_DIRECTORY" with
    | Some directory -> directory
    | None ->
      let home = Sys.getenv "HOME" |> Option.value ~default:"." in
      (match Sys.getenv "XDG_STATE_HOME" with
       | Some directory -> Filename.concat directory "sandwalk/searxng"
       | None ->
         if String.equal (Core_unix.uname () |> Core_unix.Utsname.sysname) "Darwin"
         then Filename.concat home "Library/Application Support/sandwalk/state/searxng"
         else Filename.concat home ".local/state/sandwalk/searxng")
  ;;

  let open_lock path =
    Core_unix.openfile
      path
      ~mode:[ O_RDWR; O_CREAT; O_CLOEXEC ]
      ~perm:0o600
  ;;

  let acquire_search_guard () =
    Deferred.Or_error.try_with (fun () ->
      In_thread.run (fun () ->
        let directory = state_directory () in
        Core_unix.mkdir_p ~perm:0o700 directory;
        let lifecycle = open_lock (Filename.concat directory "lifecycle.lock") in
        let activity = open_lock (Filename.concat directory "activity.lock") in
        try
          Core_unix.flock_blocking
            lifecycle
            Core_unix.Flock_command.lock_exclusive;
          Core_unix.flock_blocking
            activity
            Core_unix.Flock_command.lock_shared;
          { lifecycle; activity; lifecycle_released = false; released = false }
        with
        | exn ->
          Core_unix.close lifecycle;
          Core_unix.close activity;
          raise exn))
  ;;

  let release_lifecycle guard =
    Deferred.Or_error.try_with (fun () ->
      In_thread.run (fun () ->
        if not guard.lifecycle_released
        then (
          Core_unix.flock
            guard.lifecycle
            Core_unix.Flock_command.unlock
          |> ignore;
          Core_unix.close guard.lifecycle;
          guard.lifecycle_released <- true)))
  ;;

  let release_search_guard guard =
    Deferred.Or_error.try_with (fun () ->
      In_thread.run (fun () ->
        if not guard.released
        then (
          if not guard.lifecycle_released
          then (
            Core_unix.flock
              guard.lifecycle
              Core_unix.Flock_command.unlock
            |> ignore;
            Core_unix.close guard.lifecycle;
            guard.lifecycle_released <- true);
          Core_unix.flock guard.activity Core_unix.Flock_command.unlock |> ignore;
          Core_unix.close guard.activity;
          guard.released <- true)))
  ;;

  let service
        ?(environment = [])
        ~action
        ~arguments
        ~locks_held
        ()
    =
    let search_path =
      Sys.getenv "PATH"
      |> Option.value ~default:""
      |> String.split ~on:':'
    in
    let environment =
      if locks_held
      then ("SANDWALK_SEARXNG_LOCKS_HELD", "1") :: environment
      else ("SANDWALK_SEARXNG_LOCKS_HELD", "0") :: environment
    in
    let%bind started =
      Deferred.Or_error.try_with (fun () ->
        let%bind process =
          Process.create_exn
            ~env:(`Extend environment)
            ~prog_search_path:search_path
            ~prog:"sandwalk-searxng-service"
            ~args:
              (action
               :: "--state-directory"
               :: state_directory ()
               :: arguments)
            ()
        in
        Process.collect_output_and_wait process)
    in
    match started with
    | Error _ as error -> Deferred.return error
    | Ok output ->
      (match Core_unix.Exit_or_signal.or_error output.exit_status with
       | Error _ ->
         let detail =
           output.stderr
           |> String.split ~on:'\n'
           |> List.concat_map ~f:(String.split ~on:' ')
           |> List.filter ~f:(Fn.non String.is_empty)
           |> String.concat ~sep:" "
         in
         let detail =
           if String.is_empty detail then "SearXNG service helper failed" else detail
         in
         let detail =
           Sandwalk_core.Utf8.truncate_bytes detail ~max_bytes:1_000
         in
         Deferred.return (Or_error.error_string detail)
       | Ok () ->
         Deferred.return
           (Or_error.try_with (fun () ->
              if String.length output.stdout > 262_144
              then failwith "SearXNG service response exceeded its byte limit";
              let response = Yojson.Safe.from_string output.stdout in
              match response with
              | `Assoc fields ->
                (match
                   List.Assoc.find fields "protocol" ~equal:String.equal,
                   List.Assoc.find fields "result" ~equal:String.equal
                 with
                 | ( Some (`String "sandwalk.searxng-service-result.v1")
                   , Some result ) -> result
                 | _ -> failwith "SearXNG service returned an invalid response")
              | _ -> failwith "SearXNG service returned an invalid response")))
  ;;

  let required_string fields name maximum =
    match List.Assoc.find fields name ~equal:String.equal with
    | Some (`String value)
      when (not (String.is_empty value)) && String.length value <= maximum ->
      value
    | _ -> failwith ("SearXNG service omitted " ^ name)
  ;;

  let optional_string fields name maximum =
    match List.Assoc.find fields name ~equal:String.equal with
    | Some (`String value) when String.length value <= maximum -> value
    | Some `Null | None -> ""
    | _ -> failwith ("SearXNG service returned an invalid " ^ name)
  ;;

  let required_int fields name ~minimum ~maximum =
    match List.Assoc.find fields name ~equal:String.equal with
    | Some (`Int value) when value >= minimum && value <= maximum -> value
    | _ -> failwith ("SearXNG service omitted " ^ name)
  ;;

  let prepare ~search_guard:_ =
    service ~action:"prepare" ~arguments:[] ~locks_held:true ()
    >>| Or_error.map ~f:(function
      | `Assoc fields ->
        { endpoint = required_string fields "endpoint" 2_048
        ; mode = required_string fields "mode" 64
        ; image_digest = optional_string fields "image_digest" 128
        ; profile = required_string fields "profile" 128
        ; config_sha256 = required_string fields "config_sha256" 64
        ; language = required_string fields "language" 32
        ; safe_search = required_int fields "safe_search" ~minimum:0 ~maximum:2
        }
      | _ -> failwith "SearXNG service returned an invalid active configuration")
  ;;

  let touch ~search_guard:_ =
    service ~action:"touch" ~arguments:[] ~locks_held:true ()
    >>| Or_error.map ~f:(Fn.const ())
  ;;

  let endpoint t = t.endpoint
  let mode t = t.mode
  let image_digest t = t.image_digest
  let profile t = t.profile
  let config_sha256 t = t.config_sha256
  let language t = t.language
  let safe_search t = t.safe_search
end

module Dispatch = struct
  let compact_error_detail error =
    Error.to_string_hum error
    |> String.split_lines
    |> List.concat_map ~f:(String.split ~on:' ')
    |> List.filter ~f:(fun part -> not (String.is_empty part))
    |> String.concat ~sep:" "
    |> Sandwalk_core.Utf8.truncate_bytes ~max_bytes:600
  ;;

  let is_youtube_url url =
    List.exists
      [ "https://www.youtube.com/"
      ; "http://www.youtube.com/"
      ; "https://youtube.com/"
      ; "http://youtube.com/"
      ; "https://m.youtube.com/"
      ; "http://m.youtube.com/"
      ; "https://youtu.be/"
      ; "http://youtu.be/"
      ]
      ~f:(fun prefix -> String.is_prefix url ~prefix)
  ;;

  let is_managed_searxng_adapter adapter =
    List.mem
      [ "sandwalk-search-searxng"; "searxng-search" ]
      (Filename.basename adapter)
      ~equal:String.equal
  ;;

  let default_search_adapter ?source_root ?(semantic_index = false) () =
    if semantic_index
    then "sandwalk-search-qmd"
    else if Option.is_some source_root
    then "sandwalk-search-ugrep"
    else (
      match Sys.getenv "SANDWALK_SEARCH_ADAPTER" with
      | Some value when not (String.is_empty (String.strip value)) ->
        String.strip value
      | _ -> "sandwalk-search-searxng")
  ;;

  let default_fetch_adapter url =
    if String.is_prefix url ~prefix:"info://texiq/"
    then "sandwalk-fetch-texiq"
    else if String.is_prefix url ~prefix:"qmd://"
    then "sandwalk-fetch-qmd"
    else if String.is_prefix url ~prefix:"file://"
    then "sandwalk-fetch-file"
    else if is_youtube_url url
    then "sandwalk-fetch-youtube"
    else "sandwalk-fetch-web"
  ;;

  let search_timeout ~adapter =
    Time_float.Span.of_sec
      (if List.mem
            [ "sandwalk-search-texiq"
            ; "texiq-search"
            ; "sandwalk-search-qmd"
            ; "qmd-search"
            ]
            (Filename.basename adapter)
            ~equal:String.equal
       then 900.
       else 30.)
  ;;

  let fetch_timeout ~url ~adapter =
    let base = Filename.basename adapter in
    Time_float.Span.of_sec
      (if List.mem
            [ "sandwalk-fetch-exa"
            ; "exa-fetch"
            ; "sandwalk-fetch-firecrawl"
            ; "firecrawl-fetch"
            ; "sandwalk-fetch-jina"
            ; "jina-fetch"
            ; "sandwalk-fetch-tavily"
            ; "tavily-fetch"
            ; "sandwalk-fetch-domain-api"
            ]
            base
            ~equal:String.equal
       then 120.
       else if String.is_prefix url ~prefix:"file://"
          || is_youtube_url url
          || List.mem
               [ "sandwalk-fetch-web"
               ; "web-fetch"
               ; "sandwalk-fetch-scrim"
               ; "scrim-fetch"
               ; "sandwalk-fetch-ixprobe"
               ; "ixprobe-fetch"
               ; "sandwalk-fetch-curl-pandoc"
               ; "curl-pandoc-fetch"
               ]
               base
               ~equal:String.equal
       then 900.
       else 120.)
  ;;

  let run_search ~adapter ~request ~timeout =
    if not (is_managed_searxng_adapter adapter)
    then
      Adapter.run_json
        ~executable:adapter
        ~request
        ~timeout
        ~maximum_output_bytes:262_144
        ()
      >>| Result.map_error ~f:(fun failure -> `Adapter failure)
    else (
      let%bind acquired = Searxng.acquire_search_guard () in
      match acquired with
      | Error error ->
        Deferred.return (Error (`Service (compact_error_detail error)))
      | Ok guard ->
        let release () =
          Searxng.release_search_guard guard >>| Fn.const ()
        in
        let%bind prepared = Searxng.prepare ~search_guard:guard in
        (match prepared with
         | Error error ->
           let%map () = release () in
           Error (`Service (compact_error_detail error))
         | Ok connection ->
           let%bind lifecycle_released = Searxng.release_lifecycle guard in
           (match lifecycle_released with
            | Error error ->
              let%map () = release () in
              Error (`Service (compact_error_detail error))
            | Ok () ->
              let env =
                [ "SANDWALK_SEARXNG_ENDPOINT", Searxng.endpoint connection
                ; "SANDWALK_SEARXNG_MODE", Searxng.mode connection
                ; ( "SANDWALK_SEARXNG_IMAGE_DIGEST"
                  , Searxng.image_digest connection )
                ; "SANDWALK_SEARXNG_PROFILE", Searxng.profile connection
                ; ( "SANDWALK_SEARXNG_CONFIG_SHA256"
                  , Searxng.config_sha256 connection )
                ; "SANDWALK_SEARXNG_LANGUAGE", Searxng.language connection
                ; ( "SANDWALK_SEARXNG_SAFE_SEARCH"
                  , Int.to_string (Searxng.safe_search connection) )
                ; "SANDWALK_SEARXNG_STATE_DIRECTORY", Searxng.state_directory ()
                ]
              in
              let%bind output =
                Adapter.run_json
                  ~executable:adapter
                  ~env
                  ~request
                  ~timeout
                  ~maximum_output_bytes:262_144
                  ()
              in
              (match output with
               | Error failure ->
                 let%map () = release () in
                 Error (`Adapter failure)
               | Ok output ->
                 let%bind touched = Searxng.touch ~search_guard:guard in
                 let%bind () = release () in
                 (match touched with
                  | Error error ->
                    Deferred.return
                      (Error (`Service (compact_error_detail error)))
                  | Ok () -> Deferred.return (Ok output))))))
  ;;
end

let default_directory_prefix () =
  match Sys.getenv "XDG_DATA_HOME" with
  | Some directory -> Filename.concat directory "sandwalk"
  | None ->
    let home = Sys.getenv "HOME" |> Option.value ~default:"." in
    if String.equal (Core_unix.uname () |> Core_unix.Utsname.sysname) "Darwin"
    then Filename.concat home "Library/Application Support/sandwalk"
    else Filename.concat home ".local/share/sandwalk"
;;

let default_swq_cache_directory () =
  match Sys.getenv "SWQ_CACHE_DIR" with
  | Some value when not (String.is_empty (String.strip value)) ->
    String.strip value
  | _ ->
    (match Sys.getenv "XDG_CACHE_HOME" with
     | Some directory when not (String.is_empty (String.strip directory)) ->
       Filename.concat (String.strip directory) "swq"
     | _ ->
       let home = Sys.getenv "HOME" |> Option.value ~default:"." in
       if String.equal (Core_unix.uname () |> Core_unix.Utsname.sysname) "Darwin"
       then Filename.concat home "Library/Caches/swq"
       else Filename.concat home ".cache/swq")
;;

let resolve_directory_prefix ~command_line =
  match command_line with
  | Some path -> path
  | None ->
    Sys.getenv "SANDWALK_DIRECTORY_PREFIX"
    |> Option.value ~default:(default_directory_prefix ())
;;

let timestamp_utc time =
  Time_float_unix.to_string_abs time ~zone:Time_float.Zone.utc
;;

let random_bits () =
    let file_descriptor =
      Core_unix.openfile "/dev/urandom" ~mode:[ O_RDONLY; O_CLOEXEC ] ~perm:0
    in
    Exn.protect
      ~f:(fun () ->
        let bytes = Bytes.create 16 in
        let rec read_all position =
          if position < Bytes.length bytes
          then (
            let count =
              Core_unix.read
                file_descriptor
                ~buf:bytes
                ~pos:position
                ~len:(Bytes.length bytes - position)
            in
            if count = 0 then failwith "Unexpected end of random source";
            read_all (position + count))
        in
        read_all 0;
        Bytes.to_string bytes)
      ~finally:(fun () -> Core_unix.close file_descriptor)
;;

let invocation_id ~now =
  let random_bits = random_bits () in
  Md5.digest_string
    (Float.to_string
       (Time_float.to_span_since_epoch now |> Time_float.Span.to_sec)
     ^ random_bits)
  |> Md5.to_hex
;;

let claim_id () =
  let suffix =
    random_bits ()
    |> String.concat_map ~f:(fun character ->
      sprintf "%02x" (Char.to_int character))
  in
  Sandwalk_core.Claim_id.of_string ("claim_" ^ suffix) |> Option.value_exn
;;

let hit_id () =
  let suffix =
    random_bits ()
    |> String.concat_map ~f:(fun character ->
      sprintf "%02x" (Char.to_int character))
  in
  Sandwalk_core.Hit_id.of_string ("hit_" ^ suffix) |> Option.value_exn
;;

let snapshot_id () =
  let suffix =
    random_bits ()
    |> String.concat_map ~f:(fun character ->
      sprintf "%02x" (Char.to_int character))
  in
  Sandwalk_core.Snapshot_id.of_string ("snap_" ^ suffix) |> Option.value_exn
;;

let excerpt_id () =
  let suffix =
    random_bits ()
    |> String.concat_map ~f:(fun character ->
      sprintf "%02x" (Char.to_int character))
  in
  Sandwalk_core.Excerpt_id.of_string ("excerpt_" ^ suffix) |> Option.value_exn
;;

let visual_id () =
  let suffix =
    random_bits ()
    |> String.concat_map ~f:(fun character ->
      sprintf "%02x" (Char.to_int character))
  in
  Sandwalk_core.Visual_id.of_string ("visual_" ^ suffix) |> Option.value_exn
;;
