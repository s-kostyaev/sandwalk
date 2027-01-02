open! Core

module Helpers = struct
  let is_ascii_digit = function
    | '0' .. '9' -> true
    | _ -> false
  ;;

  let is_ascii_lower = function
    | 'a' .. 'z' -> true
    | _ -> false
  ;;

  let is_control_char c =
    let code = Char.to_int c in
    code < 32 || code = 127
  ;;

  let hex_digit_value = function
    | '0' .. '9' as c -> Some (Char.to_int c - Char.to_int '0')
    | 'a' .. 'f' as c -> Some (10 + Char.to_int c - Char.to_int 'a')
    | 'A' .. 'F' as c -> Some (10 + Char.to_int c - Char.to_int 'A')
    | _ -> None
  ;;

  let parse_positive_int value =
    if String.is_empty value || not (String.for_all value ~f:is_ascii_digit)
    then None
    else (
      match Int.of_string_opt value with
      | Some n when n > 0 -> Some n
      | Some _ | None -> None)
  ;;

  let percent_decode raw =
    let len = String.length raw in
    let buf = Buffer.create len in
    let rec loop i =
      if i >= len
      then Some (Buffer.contents buf)
      else (
        match raw.[i] with
        | '%' ->
          if i + 2 >= len
          then None
          else (
            match hex_digit_value raw.[i + 1], hex_digit_value raw.[i + 2] with
            | Some hi, Some lo ->
              let byte = (hi * 16) + lo in
              if byte = 0
              then None
              else (
                Buffer.add_char buf (Char.of_int_exn byte);
                loop (i + 3))
            | _ -> None)
        | c ->
          Buffer.add_char buf c;
          loop (i + 1))
    in
    loop 0
  ;;

  let is_unreserved_path_char = function
    | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '.' | '_' | '~' -> true
    | _ -> false
  ;;

  let percent_encode ~allow_colon raw =
    let len = String.length raw in
    let buf = Buffer.create len in
    for i = 0 to len - 1 do
      let c = raw.[i] in
      if is_unreserved_path_char c || (allow_colon && Char.equal c ':')
      then Buffer.add_char buf c
      else Buffer.add_string buf (sprintf "%%%02X" (Char.to_int c))
    done;
    Buffer.contents buf
  ;;

  let normalize_newlines text =
    let len = String.length text in
    let buf = Buffer.create len in
    let rec loop i =
      if i >= len
      then Buffer.contents buf
      else (
        match text.[i] with
        | '\r' ->
          Buffer.add_char buf '\n';
          if i + 1 < len && Char.equal text.[i + 1] '\n'
          then loop (i + 2)
          else loop (i + 1)
        | c ->
          Buffer.add_char buf c;
          loop (i + 1))
    in
    loop 0
  ;;

  let sanitize_single_line text =
    text
    |> String.map ~f:(function
      | '\r' | '\n' | '\t' -> ' '
      | c -> c)
    |> String.split ~on:' '
    |> List.filter ~f:(Fn.non String.is_empty)
    |> String.concat ~sep:" "
  ;;

  let starts_with_atx_heading text =
    let first_non_empty =
      text
      |> String.split_lines
      |> List.find ~f:(fun line -> not (String.is_empty (String.strip line)))
    in
    match first_non_empty with
    | None -> false
    | Some line ->
      let trimmed = String.lstrip line in
      let len = String.length trimmed in
      let rec count_hashes i =
        if i < len && Char.equal trimmed.[i] '#' then count_hashes (i + 1) else i
      in
      let hashes = count_hashes 0 in
      if hashes < 1 || hashes > 6 || hashes >= len
      then false
      else (
        match trimmed.[hashes] with
        | ' ' | '\t' ->
          not (String.is_empty (String.strip (String.drop_prefix trimmed hashes)))
        | _ -> false)
  ;;

  let starts_with_h1_heading text =
    let first_non_empty =
      text
      |> String.split_lines
      |> List.find ~f:(fun line -> not (String.is_empty (String.strip line)))
    in
    match first_non_empty with
    | None -> false
    | Some line ->
      let trimmed = String.lstrip line in
      String.length trimmed >= 2
      && Char.equal trimmed.[0] '#'
      &&
      (match trimmed.[1] with
       | ' ' | '\t' ->
         not (String.is_empty (String.strip (String.drop_prefix trimmed 1)))
       | _ -> false)
  ;;

  let max_backtick_run text =
    let len = String.length text in
    let rec loop i cur best =
      if i >= len
      then Int.max cur best
      else if Char.equal text.[i] '`'
      then loop (i + 1) (cur + 1) best
      else loop (i + 1) 0 (Int.max cur best)
    in
    loop 0 0 0
  ;;

  let decode_base64 input =
    let table c =
      match c with
      | 'A' .. 'Z' -> Some (Char.to_int c - Char.to_int 'A')
      | 'a' .. 'z' -> Some (26 + Char.to_int c - Char.to_int 'a')
      | '0' .. '9' -> Some (52 + Char.to_int c - Char.to_int '0')
      | '+' -> Some 62
      | '/' -> Some 63
      | _ -> None
    in
    let cleaned =
      String.filter input ~f:(function
        | ' ' | '\t' | '\r' | '\n' -> false
        | _ -> true)
    in
    let len = String.length cleaned in
    if len = 0 || len mod 4 <> 0
    then None
    else (
      let buf = Buffer.create (len / 4 * 3) in
      let rec loop i =
        if i >= len
        then Some (Buffer.contents buf)
        else (
          let c0 = cleaned.[i]
          and c1 = cleaned.[i + 1]
          and c2 = cleaned.[i + 2]
          and c3 = cleaned.[i + 3] in
          match table c0, table c1 with
          | Some v0, Some v1 ->
            (match c2, c3 with
             | '=', '=' ->
               if i + 4 <> len
               then None
               else (
                 let n = (v0 lsl 18) lor (v1 lsl 12) in
                 Buffer.add_char buf (Char.of_int_exn ((n lsr 16) land 0xFF));
                 Some (Buffer.contents buf))
             | _, '=' ->
               if i + 4 <> len
               then None
               else (
                 match table c2 with
                 | None -> None
                 | Some v2 ->
                   let n = (v0 lsl 18) lor (v1 lsl 12) lor (v2 lsl 6) in
                   Buffer.add_char buf (Char.of_int_exn ((n lsr 16) land 0xFF));
                   Buffer.add_char buf (Char.of_int_exn ((n lsr 8) land 0xFF));
                   Some (Buffer.contents buf))
             | _, _ ->
               (match table c2, table c3 with
                | Some v2, Some v3 ->
                  let n =
                    (v0 lsl 18) lor (v1 lsl 12) lor (v2 lsl 6) lor v3
                  in
                  Buffer.add_char buf (Char.of_int_exn ((n lsr 16) land 0xFF));
                  Buffer.add_char buf (Char.of_int_exn ((n lsr 8) land 0xFF));
                  Buffer.add_char buf (Char.of_int_exn (n land 0xFF));
                  loop (i + 4)
                | _ -> None))
          | _ -> None)
      in
      loop 0)
  ;;
end

module Endpoint = struct
  let default_github_api = "https://api.github.com"
  let default_github_raw = "https://raw.githubusercontent.com"
  let default_hn_api = "https://hn.algolia.com"
  let default_stackexchange_api = "https://api.stackexchange.com"

  let is_valid_port port_str =
    if String.is_empty port_str
       || not (String.for_all port_str ~f:Helpers.is_ascii_digit)
    then false
    else (
      match Int.of_string_opt port_str with
      | Some port -> port >= 1 && port <= 65535
      | None -> false)
  ;;

  let is_valid_host host =
    (not (String.is_empty host))
    && String.length host <= 253
    && not (Char.equal host.[0] '.' || Char.equal host.[0] '-')
    && String.for_all host ~f:(function
      | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '.' | '-' -> true
      | _ -> false)
  ;;

  let is_valid_authority authority =
    if String.is_empty authority
    then false
    else if String.exists authority ~f:(fun c ->
              Helpers.is_control_char c
              || Char.is_whitespace c
              || List.mem [ '/'; '@'; '?'; '#'; '\\' ] c ~equal:Char.equal)
    then false
    else if Char.equal authority.[0] '['
    then (
      match String.index authority ']' with
      | None -> false
      | Some close_idx ->
        let ipv6 = String.sub authority ~pos:1 ~len:(close_idx - 1) in
        let valid_ipv6 =
          (not (String.is_empty ipv6))
          && String.for_all ipv6 ~f:(function
            | '0' .. '9' | 'a' .. 'f' | 'A' .. 'F' | ':' | '.' -> true
            | _ -> false)
        in
        let rest = String.drop_prefix authority (close_idx + 1) in
        valid_ipv6
        &&
        (String.is_empty rest
         || (String.is_prefix rest ~prefix:":"
             && is_valid_port (String.drop_prefix rest 1))))
    else (
      match String.split authority ~on:':' with
      | [ host ] -> is_valid_host host
      | [ host; port ] -> is_valid_host host && is_valid_port port
      | _ -> false)
  ;;

  let validate_optional_origin ~name value =
    match value with
    | None -> Ok None
    | Some raw ->
      if String.is_empty (String.strip raw)
      then Ok None
      else (
        let rest =
          if String.is_prefix raw ~prefix:"https://"
          then Some (String.drop_prefix raw 8)
          else if String.is_prefix raw ~prefix:"http://"
          then Some (String.drop_prefix raw 7)
          else None
        in
        match rest with
        | Some authority when is_valid_authority authority -> Ok (Some raw)
        | Some _ | None ->
          Error
            (sprintf
               "invalid %s: expected http(s) origin without path, query, \
                fragment, credentials, or backslash"
               name))
  ;;

  let validate_origin ~name ~default value =
    match validate_optional_origin ~name value with
    | Ok None -> Ok default
    | Ok (Some origin) -> Ok origin
    | Error _ as err -> err
  ;;
end

module Route = struct
  type github_issue_kind =
    [ `Issue
    | `Pull
    ]
  [@@deriving equal, sexp_of]

  type t =
    | Github_blob of
        { owner : string
        ; repo : string
        ; ref_ : string
        ; path : string
        }
    | Github_readme of
        { owner : string
        ; repo : string
        }
    | Github_issue of
        { owner : string
        ; repo : string
        ; kind : github_issue_kind
        ; number : int
        }
    | Wikipedia of
        { lang : string
        ; title : string
        ; encoded_title : string
        }
    | Hacker_news of { id : int }
    | Stack_exchange of
        { site : string
        ; question_id : int
        }
  [@@deriving equal, sexp_of]

  type parsed_url =
    { host : string
    ; raw_path : string
    ; raw_query : string option
    }

  let parse_http_url url =
    let trimmed = String.strip url in
    if String.is_empty trimmed || String.length trimmed > 2048
    then None
    else if String.exists trimmed ~f:(fun c ->
              Helpers.is_control_char c || Char.is_whitespace c || Char.equal c '\\')
    then None
    else (
      let lower_prefix =
        String.prefix trimmed (Int.min 8 (String.length trimmed))
        |> String.lowercase
      in
      let scheme_len =
        if String.is_prefix lower_prefix ~prefix:"https://"
        then Some 8
        else if String.is_prefix lower_prefix ~prefix:"http://"
        then Some 7
        else None
      in
      match scheme_len with
      | None -> None
      | Some n ->
        let rest = String.drop_prefix trimmed n in
        let without_fragment =
          match String.index rest '#' with
          | Some idx -> String.prefix rest idx
          | None -> rest
        in
        let authority_end =
          String.lfindi without_fragment ~f:(fun _ c ->
            Char.equal c '/' || Char.equal c '?')
          |> Option.value ~default:(String.length without_fragment)
        in
        let authority = String.prefix without_fragment authority_end in
        if String.is_empty authority || String.mem authority '@'
        then None
        else (
          let host_opt =
            match String.split authority ~on:':' with
            | [ host ] -> Some host
            | [ host; ("80" | "443") ] -> Some host
            | _ -> None
          in
          match host_opt with
          | None -> None
          | Some host ->
            let host = String.lowercase host in
            if String.is_empty host
            then None
            else (
              let path_and_query = String.drop_prefix without_fragment authority_end in
              let raw_path, raw_query =
                match String.index path_and_query '?' with
                | None -> path_and_query, None
                | Some q ->
                  ( String.prefix path_and_query q
                  , Some (String.drop_prefix path_and_query (q + 1)) )
              in
              Some { host; raw_path; raw_query })))
  ;;

  let reserved_github_owners =
    String.Set.of_list
      [ "settings"
      ; "marketplace"
      ; "explore"
      ; "topics"
      ; "search"
      ; "login"
      ; "signup"
      ; "orgs"
      ; "users"
      ; "sponsors"
      ; "features"
      ; "pricing"
      ; "about"
      ; "notifications"
      ; "pulls"
      ; "issues"
      ; "new"
      ; "organizations"
      ; "enterprise"
      ; "security"
      ; "collections"
      ; "events"
      ; "trending"
      ; "site"
      ; "customer-stories"
      ; "readme"
      ; "apps"
      ; "codespaces"
      ; "copilot"
      ; "discussions"
      ; "gist"
      ; "gists"
      ; "join"
      ; "logout"
      ; "sessions"
      ; "stars"
      ; "watching"
      ; "account"
      ; "billing"
      ; "contact"
      ; "edu"
      ; "git-guides"
      ; "mobile"
      ; "open-source"
      ; "partners"
      ; "premium-support"
      ; "resources"
      ; "solutions"
      ; "team"
      ; "why-github"
      ]
  ;;

  let binary_extensions =
    String.Set.of_list
      [ "pdf"
      ; "png"
      ; "jpg"
      ; "jpeg"
      ; "gif"
      ; "webp"
      ; "ico"
      ; "bmp"
      ; "tiff"
      ; "tif"
      ; "zip"
      ; "tar"
      ; "gz"
      ; "tgz"
      ; "bz2"
      ; "xz"
      ; "7z"
      ; "rar"
      ; "wasm"
      ; "exe"
      ; "dmg"
      ; "pkg"
      ; "deb"
      ; "rpm"
      ; "so"
      ; "dylib"
      ; "dll"
      ; "o"
      ; "a"
      ; "bin"
      ; "mp4"
      ; "mp3"
      ; "wav"
      ; "ogg"
      ; "flac"
      ; "avi"
      ; "mov"
      ; "mkv"
      ; "webm"
      ; "ttf"
      ; "otf"
      ; "woff"
      ; "woff2"
      ; "docx"
      ; "xlsx"
      ; "pptx"
      ; "epub"
      ; "sqlite"
      ; "sqlite3"
      ; "db"
      ]
  ;;

  let file_extension path =
    let base =
      match String.rindex path '/' with
      | Some idx -> String.drop_prefix path (idx + 1)
      | None -> path
    in
    match String.rindex base '.' with
    | Some idx when idx > 0 && idx < String.length base - 1 ->
      Some (String.drop_prefix base (idx + 1) |> String.lowercase)
    | _ -> None
  ;;

  let is_binary_path path =
    match file_extension path with
    | Some ext -> Set.mem binary_extensions ext
    | None -> false
  ;;

  let is_valid_github_ident value =
    (not (String.is_empty value))
    && String.length value <= 100
    && (not (String.equal value "." || String.equal value ".."))
    && String.for_all value ~f:(function
      | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '.' | '_' | '-' -> true
      | _ -> false)
  ;;

  let is_valid_github_owner value =
    is_valid_github_ident value
    && (not (Char.equal value.[0] '.' || Char.equal value.[0] '-'))
    && not (Char.equal value.[String.length value - 1] '.')
  ;;

  let decode_safe_segment raw =
    if String.is_empty raw || String.equal raw "." || String.equal raw ".."
    then None
    else (
      match Helpers.percent_decode raw with
      | None -> None
      | Some decoded ->
        if String.is_empty decoded
           || String.equal decoded "."
           || String.equal decoded ".."
           || String.exists decoded ~f:(fun c ->
                Helpers.is_control_char c
                || Char.equal c '/'
                || Char.equal c '\\')
        then None
        else Some decoded)
  ;;

  let split_path_segments ~allow_trailing_slash raw_path =
    if not (String.is_prefix raw_path ~prefix:"/")
    then None
    else (
      let stripped = String.drop_prefix raw_path 1 in
      let stripped =
        if allow_trailing_slash && String.is_suffix stripped ~suffix:"/"
        then String.drop_suffix stripped 1
        else stripped
      in
      if String.is_empty stripped
      then Some []
      else (
        let parts = String.split stripped ~on:'/' in
        if List.exists parts ~f:String.is_empty then None else Some parts))
  ;;

  let match_github { raw_path; _ } =
    (* First check exact blob path (no trailing slash allowed for a file). *)
    let blob_result =
      match split_path_segments ~allow_trailing_slash:false raw_path with
      | Some (owner :: repo :: "blob" :: ref_raw :: rest)
        when (not (List.is_empty rest))
             && is_valid_github_owner owner
             && (not (Set.mem reserved_github_owners (String.lowercase owner)))
             && is_valid_github_ident repo ->
        (match
           decode_safe_segment ref_raw, List.map rest ~f:decode_safe_segment |> Option.all
         with
         | Some ref_, Some path_segments ->
           let path = String.concat path_segments ~sep:"/" in
           if is_binary_path path
           then None
           else Some (Github_blob { owner; repo; ref_; path })
         | _ -> None)
      | _ -> None
    in
    match blob_result with
    | Some _ -> blob_result
    | None ->
      (match split_path_segments ~allow_trailing_slash:true raw_path with
       | Some [ owner; repo ]
         when is_valid_github_owner owner
              && (not (Set.mem reserved_github_owners (String.lowercase owner)))
              && is_valid_github_ident repo ->
         Some (Github_readme { owner; repo })
       | Some [ owner; repo; (("issues" | "pull") as kind_str); num_str ]
         when is_valid_github_owner owner
              && (not (Set.mem reserved_github_owners (String.lowercase owner)))
              && is_valid_github_ident repo ->
         Option.map (Helpers.parse_positive_int num_str) ~f:(fun number ->
           let kind =
             if String.equal kind_str "pull" then `Pull else `Issue
           in
           Github_issue { owner; repo; kind; number })
       | _ -> None)
  ;;

  let excluded_wiki_namespaces =
    String.Set.of_list
      [ "special"
      ; "file"
      ; "file_talk"
      ; "image"
      ; "image_talk"
      ; "category"
      ; "category_talk"
      ; "talk"
      ; "user"
      ; "user_talk"
      ; "template"
      ; "template_talk"
      ; "help"
      ; "help_talk"
      ; "portal"
      ; "portal_talk"
      ; "wikipedia"
      ; "wikipedia_talk"
      ; "module"
      ; "module_talk"
      ; "mediawiki"
      ; "mediawiki_talk"
      ; "draft"
      ; "draft_talk"
      (* German *)
      ; "kategorie"
      ; "datei"
      ; "spezial"
      ; "diskussion"
      ; "benutzer"
      ; "vorlage"
      (* Russian *)
      ; "категория"
      ; "файл"
      ; "служебная"
      ; "обсуждение"
      ; "участник"
      ; "шаблон"
      ; "википедия"
      (* French *)
      ; "catégorie"
      ; "fichier"
      ; "spécial"
      (* Spanish *)
      ; "categoría"
      ; "archivo"
      ; "especial"
      ]
  ;;

  let utf8_lowercase text =
    let len = String.length text in
    let buf = Buffer.create len in
    let rec loop i =
      if i >= len
      then Buffer.contents buf
      else (
        let dec = Stdlib.String.get_utf_8_uchar text i in
        let step = Stdlib.Uchar.utf_decode_length dec in
        if not (Stdlib.Uchar.utf_decode_is_valid dec)
        then (
          Buffer.add_char buf text.[i];
          loop (i + 1))
        else (
          let code = Stdlib.Uchar.to_int (Stdlib.Uchar.utf_decode_uchar dec) in
          let lower_code =
            if code >= 0x41 && code <= 0x5A
            then code + 32
            else if code >= 0xC0 && code <= 0xD6
            then code + 32
            else if code >= 0xD8 && code <= 0xDE
            then code + 32
            else if code >= 0x0410 && code <= 0x042F
            then code + 32
            else if code = 0x0401
            then 0x0451
            else code
          in
          (match Uchar.of_scalar lower_code with
           | Some u -> Stdlib.Buffer.add_utf_8_uchar buf u
           | None -> Buffer.add_substring buf text ~pos:i ~len:step);
          loop (i + step)))
    in
    loop 0
  ;;

  let wiki_view_query_keys =
    String.Set.of_list
      [ "oldid"
      ; "diff"
      ; "action"
      ; "curid"
      ; "direction"
      ; "printable"
      ; "veaction"
      ; "variant"
      ; "uselang"
      ; "redirect"
      ; "title"
      ; "section"
      ]
  ;;

  let has_wiki_view_query raw_query =
    match raw_query with
    | None -> false
    | Some query ->
      String.split query ~on:'&'
      |> List.exists ~f:(fun pair ->
        let key =
          match String.lsplit2 pair ~on:'=' with
          | Some (k, _) -> k
          | None -> pair
        in
        Set.mem wiki_view_query_keys (String.lowercase (String.strip key)))
  ;;

  let is_valid_wiki_lang lang =
    let len = String.length lang in
    len >= 2
    && len <= 16
    && Helpers.is_ascii_lower lang.[0]
    && (not (Char.equal lang.[len - 1] '-'))
    && (not (String.equal lang "www"))
    && String.for_all lang ~f:(function
      | 'a' .. 'z' | '0' .. '9' | '-' -> true
      | _ -> false)
  ;;

  let extract_wiki_lang host =
    match String.split host ~on:'.' with
    | [ lang; "wikipedia"; "org" ] when is_valid_wiki_lang lang -> Some lang
    | [ lang; "m"; "wikipedia"; "org" ] when is_valid_wiki_lang lang ->
      Some lang
    | _ -> None
  ;;

  let is_excluded_wiki_title decoded_title =
    match String.index decoded_title ':' with
    | None -> false
    | Some idx ->
      let prefix =
        String.prefix decoded_title idx
        |> String.strip
        |> String.map ~f:(function
          | ' ' -> '_'
          | c -> c)
        |> utf8_lowercase
      in
      Set.mem excluded_wiki_namespaces prefix
  ;;

  let match_wikipedia lang { raw_path; raw_query; _ } =
    if has_wiki_view_query raw_query
    then None
    else (
      match String.chop_prefix raw_path ~prefix:"/wiki/" with
      | None -> None
      | Some raw_title ->
        if String.is_empty raw_title
        then None
        else (
          let raw_segments = String.split raw_title ~on:'/' in
          if List.exists raw_segments ~f:(fun seg ->
               String.is_empty seg
               || String.equal seg "."
               || String.equal seg "..")
          then None
          else (
            match Helpers.percent_decode raw_title with
            | None -> None
            | Some decoded ->
              let decoded_segments = String.split decoded ~on:'/' in
              if String.is_empty (String.strip decoded)
                 || String.exists decoded ~f:(fun c ->
                      Helpers.is_control_char c || Char.equal c '\\')
                 || List.exists decoded_segments ~f:(fun seg ->
                      String.is_empty seg
                      || String.equal seg "."
                      || String.equal seg "..")
                 || is_excluded_wiki_title decoded
              then None
              else (
                let encoded_title = Helpers.percent_encode ~allow_colon:true decoded in
                Some (Wikipedia { lang; title = decoded; encoded_title })))))
  ;;

  let match_hacker_news { raw_path; raw_query; _ } =
    if not (String.equal raw_path "/item")
    then None
    else (
      match raw_query with
      | None -> None
      | Some query ->
        let id_value =
          String.split query ~on:'&'
          |> List.find_map ~f:(fun pair ->
            match String.lsplit2 pair ~on:'=' with
            | Some ("id", value) -> Some value
            | _ -> None)
        in
        Option.bind id_value ~f:Helpers.parse_positive_int
        |> Option.map ~f:(fun id -> Hacker_news { id }))
  ;;

  let is_valid_se_subdomain sub =
    let len = String.length sub in
    len >= 1
    && len <= 63
    && (not (Char.equal sub.[0] '-' || Char.equal sub.[len - 1] '-'))
    && (not (List.mem [ "www"; "api"; "chat"; "data" ] sub ~equal:String.equal))
    && String.for_all sub ~f:(function
      | 'a' .. 'z' | '0' .. '9' | '-' -> true
      | _ -> false)
  ;;

  let extract_stackexchange_site host =
    match host with
    | "stackoverflow.com" | "www.stackoverflow.com" -> Some "stackoverflow"
    | "superuser.com" | "www.superuser.com" -> Some "superuser"
    | "serverfault.com" | "www.serverfault.com" -> Some "serverfault"
    | "askubuntu.com" | "www.askubuntu.com" -> Some "askubuntu"
    | "mathoverflow.net" | "www.mathoverflow.net" -> Some "mathoverflow"
    | _ ->
      (match String.split host ~on:'.' with
       | [ sub; "stackexchange"; "com" ] when is_valid_se_subdomain sub ->
         Some sub
       | _ -> None)
  ;;

  let match_stackexchange site { raw_path; _ } =
    match split_path_segments ~allow_trailing_slash:true raw_path with
    | Some ("questions" :: id_str :: rest) when List.length rest <= 2 ->
      if List.exists rest ~f:(fun seg ->
           Option.is_none (decode_safe_segment seg))
      then None
      else
        Helpers.parse_positive_int id_str
        |> Option.map ~f:(fun question_id ->
          Stack_exchange { site; question_id })
    | _ -> None
  ;;

  let match_url url =
    match parse_http_url url with
    | None -> None
    | Some parsed ->
      if String.equal parsed.host "github.com"
         || String.equal parsed.host "www.github.com"
      then match_github parsed
      else if String.equal parsed.host "news.ycombinator.com"
      then match_hacker_news parsed
      else (
        match extract_wiki_lang parsed.host with
        | Some lang -> match_wikipedia lang parsed
        | None ->
          (match extract_stackexchange_site parsed.host with
           | Some site -> match_stackexchange site parsed
           | None -> None))
  ;;

  let adapter_name = function
    | Github_blob _ | Github_readme _ | Github_issue _ -> "github-api"
    | Wikipedia _ -> "wikipedia-api"
    | Hacker_news _ -> "hn-api"
    | Stack_exchange _ -> "stackexchange-api"
  ;;

  let extraction_profile = function
    | Github_blob _ -> "github-raw-blob-v1"
    | Github_readme _ -> "github-repo-readme-v1"
    | Github_issue _ -> "github-issue-json-v1"
    | Wikipedia _ -> "wikipedia-rest-html-to-gfm-v1"
    | Hacker_news _ -> "hn-algolia-item-v1"
    | Stack_exchange _ -> "stackexchange-api-html-to-gfm-v1"
  ;;

  let percent_encode_path_segment value =
    Helpers.percent_encode ~allow_colon:false value
  ;;

  let encode_path_segments path =
    path
    |> String.split ~on:'/'
    |> List.map ~f:percent_encode_path_segment
    |> String.concat ~sep:"/"
  ;;

  let canonical_url = function
    | Github_blob { owner; repo; ref_; path } ->
      sprintf
        "https://github.com/%s/%s/blob/%s/%s"
        (percent_encode_path_segment owner)
        (percent_encode_path_segment repo)
        (percent_encode_path_segment ref_)
        (encode_path_segments path)
    | Github_readme { owner; repo } ->
      sprintf
        "https://github.com/%s/%s"
        (percent_encode_path_segment owner)
        (percent_encode_path_segment repo)
    | Github_issue { owner; repo; kind; number } ->
      let segment =
        match kind with
        | `Issue -> "issues"
        | `Pull -> "pull"
      in
      sprintf
        "https://github.com/%s/%s/%s/%d"
        (percent_encode_path_segment owner)
        (percent_encode_path_segment repo)
        segment
        number
    | Wikipedia { lang; encoded_title; _ } ->
      sprintf "https://%s.wikipedia.org/wiki/%s" lang encoded_title
    | Hacker_news { id } ->
      sprintf "https://news.ycombinator.com/item?id=%d" id
    | Stack_exchange { site; question_id } ->
      let host =
        match site with
        | "stackoverflow" -> "stackoverflow.com"
        | "superuser" -> "superuser.com"
        | "serverfault" -> "serverfault.com"
        | "askubuntu" -> "askubuntu.com"
        | "mathoverflow" -> "mathoverflow.net"
        | sub -> sub ^ ".stackexchange.com"
      in
      sprintf "https://%s/questions/%d" host question_id
  ;;

  let github_raw_blob_url ~origin ~owner ~repo ~ref_ ~path =
    sprintf
      "%s/%s/%s/%s/%s"
      origin
      (percent_encode_path_segment owner)
      (percent_encode_path_segment repo)
      (percent_encode_path_segment ref_)
      (encode_path_segments path)
  ;;

  let github_readme_url ~origin ~owner ~repo =
    sprintf
      "%s/repos/%s/%s/readme"
      origin
      (percent_encode_path_segment owner)
      (percent_encode_path_segment repo)
  ;;

  let github_issue_url ~origin ~owner ~repo ~number =
    sprintf
      "%s/repos/%s/%s/issues/%d"
      origin
      (percent_encode_path_segment owner)
      (percent_encode_path_segment repo)
      number
  ;;

  let github_issue_comments_url ~origin ~owner ~repo ~number =
    sprintf
      "%s/repos/%s/%s/issues/%d/comments?per_page=100"
      origin
      (percent_encode_path_segment owner)
      (percent_encode_path_segment repo)
      number
  ;;

  let wikipedia_rest_html_url ~origin_override ~lang ~encoded_title =
    let origin =
      match origin_override with
      | Some origin -> origin
      | None -> sprintf "https://%s.wikipedia.org" lang
    in
    origin, sprintf "%s/w/rest.php/v1/page/%s/html" origin encoded_title
  ;;

  let hn_item_url ~origin ~id = sprintf "%s/api/v1/items/%d" origin id

  let stackexchange_question_url ~origin ~site ~question_id =
    sprintf
      "%s/2.3/questions/%d?site=%s&filter=withbody"
      origin
      question_id
      (percent_encode_path_segment site)
  ;;

  let stackexchange_answers_url ~origin ~site ~question_id =
    sprintf
      "%s/2.3/questions/%d/answers?order=desc&sort=votes&site=%s&filter=withbody&pagesize=20"
      origin
      question_id
      (percent_encode_path_segment site)
  ;;
end

module Redact = struct
  let placeholder = "[REDACTED]"

  let string ~secret text =
    match secret with
    | None -> text
    | Some raw ->
      let stripped = String.strip raw in
      if String.is_empty stripped
      then text
      else (
        let redacted =
          String.substr_replace_all text ~pattern:raw ~with_:placeholder
        in
        if String.equal raw stripped
        then redacted
        else String.substr_replace_all redacted ~pattern:stripped ~with_:placeholder)
  ;;

  let rec json ~secret value =
    match secret with
    | None -> value
    | Some raw when String.is_empty (String.strip raw) -> value
    | Some _ ->
      (match value with
       | `String s -> `String (string ~secret s)
       | `List items -> `List (List.map items ~f:(json ~secret))
       | `Assoc fields ->
         `Assoc
           (List.map fields ~f:(fun (k, v) ->
              string ~secret k, json ~secret v))
       | `Null | `Bool _ | `Int _ | `Intlit _ | `Float _ -> value)
  ;;
end

module Render = struct
  type text_error =
    | Binary_content
    | Empty_content
  [@@deriving equal, sexp_of]

  let max_github_comments = 100
  let max_hn_depth = 6
  let max_hn_comments = 200
  let max_stackexchange_answers = 20

  let infer_language path =
    let base =
      match String.rindex path '/' with
      | Some idx -> String.drop_prefix path (idx + 1)
      | None -> path
    in
    let base_lower = String.lowercase base in
    match base_lower with
    | "dune" | "dune-project" | "dune-workspace" -> "dune"
    | "makefile" | "gnumakefile" -> "makefile"
    | "dockerfile" -> "dockerfile"
    | "cmakelists.txt" -> "cmake"
    | _ ->
      (match Route.file_extension path with
       | None -> ""
       | Some ext ->
         (match ext with
          | "ml" | "mli" | "mll" | "mly" -> "ocaml"
          | "py" | "pyi" -> "python"
          | "rs" -> "rust"
          | "ts" | "tsx" | "mts" | "cts" -> "typescript"
          | "js" | "jsx" | "mjs" | "cjs" -> "javascript"
          | "go" -> "go"
          | "c" | "h" -> "c"
          | "cpp" | "cc" | "cxx" | "hpp" | "hh" | "hxx" -> "cpp"
          | "sh" | "bash" | "zsh" -> "sh"
          | "json" | "jsonc" -> "json"
          | "yaml" | "yml" -> "yaml"
          | "toml" -> "toml"
          | "sql" -> "sql"
          | "html" | "htm" -> "html"
          | "css" | "scss" -> "css"
          | "el" -> "elisp"
          | "dune" -> "dune"
          | "java" -> "java"
          | "kt" | "kts" -> "kotlin"
          | "rb" -> "ruby"
          | "php" -> "php"
          | "swift" -> "swift"
          | "lua" -> "lua"
          | "nix" -> "nix"
          | "xml" | "svg" -> "xml"
          | "zig" -> "zig"
          | "hs" -> "haskell"
          | "ex" | "exs" -> "elixir"
          | "erl" -> "erlang"
          | "clj" | "cljs" -> "clojure"
          | "diff" | "patch" -> "diff"
          | "ini" | "cfg" -> "ini"
          | "tex" | "sty" -> "latex"
          | "org" -> "org"
          | _ -> ""))
  ;;

  let is_markdown_path path =
    match Route.file_extension path with
    | Some ("md" | "markdown") -> true
    | _ -> false
  ;;

  let ensure_top_heading ~title markdown =
    let normalized = Helpers.normalize_newlines markdown |> String.strip in
    if String.is_empty normalized
    then ""
    else if Helpers.starts_with_atx_heading normalized
    then normalized ^ "\n"
    else (
      let clean_title = Helpers.sanitize_single_line title in
      if String.is_empty clean_title
      then normalized ^ "\n"
      else sprintf "# %s\n\n%s\n" clean_title normalized)
  ;;

  let ensure_h1_heading ~title markdown =
    let normalized = Helpers.normalize_newlines markdown |> String.strip in
    if String.is_empty normalized
    then ""
    else if Helpers.starts_with_h1_heading normalized
    then normalized ^ "\n"
    else (
      let clean_title = Helpers.sanitize_single_line title in
      if String.is_empty clean_title
      then normalized ^ "\n"
      else sprintf "# %s\n\n%s\n" clean_title normalized)
  ;;

  let github_blob ~owner ~repo ~ref_ ~path ~body =
    if String.mem body '\000'
    then Error Binary_content
    else (
      let normalized = Helpers.normalize_newlines body in
      if String.is_empty (String.strip normalized)
      then Error Empty_content
      else if is_markdown_path path
      then (
        let title = sprintf "%s/%s: %s" owner repo path in
        Ok (ensure_top_heading ~title normalized))
      else (
        let content =
          if String.is_suffix normalized ~suffix:"\n"
          then String.drop_suffix normalized 1
          else normalized
        in
        let fence_len = Int.max 3 (Helpers.max_backtick_run content + 1) in
        let fence = String.make fence_len '`' in
        let lang = infer_language path in
        Ok
          (sprintf
             "# %s/%s: %s (%s)\n\n%s%s\n%s\n%s\n"
             owner
             repo
             path
             ref_
             fence
             lang
             content
             fence)))
  ;;

  let extract_github_readme_text body =
    let trimmed = String.lstrip body in
    if String.is_prefix trimmed ~prefix:"{"
    then (
      match Or_error.try_with (fun () -> Yojson.Safe.from_string body) with
      | Ok (`Assoc fields) ->
        (match List.Assoc.find fields "encoding" ~equal:String.equal with
         | Some (`String "base64") ->
           (match List.Assoc.find fields "content" ~equal:String.equal with
            | Some (`String encoded) ->
              (match Helpers.decode_base64 encoded with
               | Some decoded -> Ok decoded
               | None -> Error Empty_content)
            | Some _ | None -> Error Empty_content)
         | _ -> Ok body)
      | _ -> Ok body)
    else Ok body
  ;;

  let github_readme ~owner ~repo ~body =
    match extract_github_readme_text body with
    | Error _ as err -> err
    | Ok raw_text ->
      if String.mem raw_text '\000'
      then Error Binary_content
      else (
        let normalized = Helpers.normalize_newlines raw_text |> String.strip in
        if String.is_empty normalized
        then Error Empty_content
        else
          Ok (ensure_top_heading ~title:(sprintf "%s/%s" owner repo) normalized))
  ;;

  let assoc_find_string fields name =
    match List.Assoc.find fields name ~equal:String.equal with
    | Some (`String value) -> Some value
    | _ -> None
  ;;

  let assoc_find_int fields name =
    match List.Assoc.find fields name ~equal:String.equal with
    | Some (`Int value) -> Some value
    | _ -> None
  ;;

  let assoc_find_bool fields name =
    match List.Assoc.find fields name ~equal:String.equal with
    | Some (`Bool value) -> Some value
    | _ -> None
  ;;

  let assoc_find_assoc fields name =
    match List.Assoc.find fields name ~equal:String.equal with
    | Some (`Assoc value) -> Some value
    | _ -> None
  ;;

  let assoc_find_list fields name =
    match List.Assoc.find fields name ~equal:String.equal with
    | Some (`List value) -> Some value
    | _ -> None
  ;;

  let github_issue ~owner ~repo ~kind ~number ~issue_json ~comments_json =
    match issue_json with
    | `Assoc fields ->
      (match assoc_find_string fields "title" with
       | None -> Error "GitHub issue JSON missing title"
       | Some raw_title ->
         let title = Helpers.sanitize_single_line raw_title in
         if String.is_empty title
         then Error "GitHub issue title is empty"
         else (
           let kind_label =
             match kind with
             | `Issue -> "Issue"
             | `Pull -> "Pull Request"
           in
           let state =
             assoc_find_string fields "state"
             |> Option.map ~f:Helpers.sanitize_single_line
             |> Option.value ~default:"unknown"
           in
           let author =
             assoc_find_assoc fields "user"
             |> Option.bind ~f:(fun u -> assoc_find_string u "login")
             |> Option.map ~f:Helpers.sanitize_single_line
             |> Option.value ~default:"unknown"
           in
           let labels =
             assoc_find_list fields "labels"
             |> Option.value ~default:[]
             |> List.filter_map ~f:(function
               | `Assoc lbl ->
                 assoc_find_string lbl "name"
                 |> Option.map ~f:Helpers.sanitize_single_line
                 |> Option.filter ~f:(Fn.non String.is_empty)
               | `String s ->
                 let s = Helpers.sanitize_single_line s in
                 if String.is_empty s then None else Some s
               | _ -> None)
           in
           let created_at =
             assoc_find_string fields "created_at"
             |> Option.map ~f:Helpers.sanitize_single_line
             |> Option.value ~default:""
           in
           let updated_at =
             assoc_find_string fields "updated_at"
             |> Option.map ~f:Helpers.sanitize_single_line
             |> Option.value ~default:""
           in
           let body =
             assoc_find_string fields "body"
             |> Option.map ~f:(fun b -> Helpers.normalize_newlines b |> String.strip)
             |> Option.value ~default:""
           in
           let comments_result =
             match comments_json with
             | `List items -> Ok items
             | _ -> Error "GitHub comments JSON must be an array"
           in
           match comments_result with
           | Error _ as err -> err
           | Ok comment_items ->
             let reported_comments =
               assoc_find_int fields "comments" |> Option.value ~default:0
             in
             let total_comments =
               Int.max (List.length comment_items) reported_comments
             in
             let bounded_comments = List.take comment_items max_github_comments in
             let shown_comments = List.length bounded_comments in
             let buf = Buffer.create 1024 in
             Buffer.add_string buf (sprintf "# #%d: %s\n\n" number title);
             Buffer.add_string buf (sprintf "- Repository: %s/%s\n" owner repo);
             Buffer.add_string buf (sprintf "- Kind: %s\n" kind_label);
             Buffer.add_string buf (sprintf "- State: %s\n" state);
             Buffer.add_string buf (sprintf "- Author: @%s\n" author);
             if not (List.is_empty labels)
             then
               Buffer.add_string
                 buf
                 (sprintf "- Labels: %s\n" (String.concat labels ~sep:", "));
             if not (String.is_empty created_at)
             then Buffer.add_string buf (sprintf "- Created: %s\n" created_at);
             if not (String.is_empty updated_at)
             then Buffer.add_string buf (sprintf "- Updated: %s\n" updated_at);
             if not (String.is_empty body)
             then (
               Buffer.add_string buf "\n";
               Buffer.add_string buf body;
               Buffer.add_string buf "\n");
             let rendered_comments =
               List.filter_map bounded_comments ~f:(function
                 | `Assoc cfields ->
                   let c_author =
                     assoc_find_assoc cfields "user"
                     |> Option.bind ~f:(fun u -> assoc_find_string u "login")
                     |> Option.map ~f:Helpers.sanitize_single_line
                     |> Option.value ~default:"unknown"
                   in
                   let c_created =
                     assoc_find_string cfields "created_at"
                     |> Option.map ~f:Helpers.sanitize_single_line
                     |> Option.value ~default:""
                   in
                   let c_body =
                     assoc_find_string cfields "body"
                     |> Option.map ~f:(fun b ->
                       Helpers.normalize_newlines b |> String.strip)
                     |> Option.value ~default:""
                   in
                   if String.is_empty c_body
                   then None
                   else (
                     let header =
                       if String.is_empty c_created
                       then sprintf "### @%s" c_author
                       else sprintf "### @%s (%s)" c_author c_created
                     in
                     Some (sprintf "%s\n\n%s" header c_body))
                 | _ -> None)
             in
             if not (List.is_empty rendered_comments)
             then (
               Buffer.add_string buf "\n## Comments\n\n";
               Buffer.add_string
                 buf
                 (String.concat rendered_comments ~sep:"\n\n");
               Buffer.add_string buf "\n";
               if total_comments > shown_comments
               then
                 Buffer.add_string
                   buf
                   (sprintf
                      "\n_(Showing first %d of %d comments.)_\n"
                      shown_comments
                      total_comments));
             Ok (Buffer.contents buf)))
    | _ -> Error "GitHub issue JSON must be an object"
  ;;

  let add_scalar_utf8 buf code =
    if code > 0
    then
      Option.iter (Uchar.of_scalar code) ~f:(fun u ->
        Stdlib.Buffer.add_utf_8_uchar buf u)
  ;;

  let parse_decimal_entity s =
    if String.is_empty s || String.length s > 7
       || not (String.for_all s ~f:Helpers.is_ascii_digit)
    then None
    else Int.of_string_opt s
  ;;

  let parse_hex_entity s =
    if String.is_empty s || String.length s > 6
    then None
    else (
      let rec loop i acc =
        if i >= String.length s
        then Some acc
        else (
          match Helpers.hex_digit_value s.[i] with
          | None -> None
          | Some v -> loop (i + 1) ((acc * 16) + v))
      in
      loop 0 0)
  ;;

  let decode_html_entities text =
    let len = String.length text in
    let buf = Buffer.create len in
    let rec loop i =
      if i >= len
      then Buffer.contents buf
      else if Char.equal text.[i] '&'
      then (
        let max_semi = Int.min (len - 1) (i + 12) in
        let rec find_semi j =
          if j > max_semi
          then None
          else if Char.equal text.[j] ';'
          then Some j
          else if Char.equal text.[j] '&' || Char.is_whitespace text.[j]
          then None
          else find_semi (j + 1)
        in
        match find_semi (i + 1) with
        | None ->
          Buffer.add_char buf '&';
          loop (i + 1)
        | Some semi ->
          let entity = String.sub text ~pos:(i + 1) ~len:(semi - i - 1) in
          let decoded =
            match entity with
            | "amp" -> Some "&"
            | "lt" -> Some "<"
            | "gt" -> Some ">"
            | "quot" -> Some "\""
            | "apos" -> Some "'"
            | "nbsp" -> Some " "
            | _ when String.is_prefix entity ~prefix:"#x"
                     || String.is_prefix entity ~prefix:"#X" ->
              let hex = String.drop_prefix entity 2 in
              Option.map (parse_hex_entity hex) ~f:(fun code ->
                let b = Buffer.create 4 in
                add_scalar_utf8 b code;
                Buffer.contents b)
            | _ when String.is_prefix entity ~prefix:"#" ->
              let dec = String.drop_prefix entity 1 in
              Option.map (parse_decimal_entity dec) ~f:(fun code ->
                let b = Buffer.create 4 in
                add_scalar_utf8 b code;
                Buffer.contents b)
            | _ -> None
          in
          (match decoded with
           | Some s ->
             Buffer.add_string buf s;
             loop (semi + 1)
           | None ->
             Buffer.add_char buf '&';
             loop (i + 1)))
      else (
        Buffer.add_char buf text.[i];
        loop (i + 1))
    in
    loop 0
  ;;

  let html_escape text =
    let len = String.length text in
    let buf = Buffer.create len in
    for i = 0 to len - 1 do
      match text.[i] with
      | '&' -> Buffer.add_string buf "&amp;"
      | '<' -> Buffer.add_string buf "&lt;"
      | '>' -> Buffer.add_string buf "&gt;"
      | '"' -> Buffer.add_string buf "&quot;"
      | '\'' -> Buffer.add_string buf "&#39;"
      | c -> Buffer.add_char buf c
    done;
    Buffer.contents buf
  ;;

  let strip_tags_and_decode s =
    let len = String.length s in
    let buf = Buffer.create len in
    let rec loop i in_tag =
      if i >= len
      then Buffer.contents buf |> decode_html_entities
      else if in_tag
      then loop (i + 1) (not (Char.equal s.[i] '>'))
      else if Char.equal s.[i] '<'
      then loop (i + 1) true
      else (
        Buffer.add_char buf s.[i];
        loop (i + 1) false)
    in
    loop 0 false
  ;;

  let extract_href attrs =
    let lower = String.lowercase attrs in
    let len = String.length attrs in
    let rec find_attr pos =
      match String.substr_index ~pos lower ~pattern:"href=" with
      | None -> None
      | Some idx ->
        let valid_boundary =
          idx = 0 || Char.is_whitespace attrs.[idx - 1]
        in
        if valid_boundary then Some (idx + 5) else find_attr (idx + 1)
    in
    match find_attr 0 with
    | None -> None
    | Some start ->
      if start >= len
      then None
      else (
        let quote = attrs.[start] in
        if Char.equal quote '"' || Char.equal quote '\''
        then (
          match String.index_from attrs (start + 1) quote with
          | Some end_idx ->
            Some
              (String.sub attrs ~pos:(start + 1) ~len:(end_idx - start - 1)
               |> decode_html_entities
               |> String.strip)
          | None -> None)
        else (
          let end_idx =
            String.lfindi attrs ~pos:start ~f:(fun _ c ->
              Char.is_whitespace c || Char.equal c '>')
            |> Option.value ~default:len
          in
          Some
            (String.sub attrs ~pos:start ~len:(end_idx - start)
             |> decode_html_entities
             |> String.strip)))
  ;;

  let escape_markdown_link_label label =
    let buf = Buffer.create (String.length label) in
    String.iter label ~f:(function
      | ']' -> Buffer.add_string buf "\\]"
      | '[' -> Buffer.add_string buf "\\["
      | c -> Buffer.add_char buf c);
    Buffer.contents buf
  ;;

  let escape_markdown_link_url url =
    let buf = Buffer.create (String.length url) in
    String.iter url ~f:(function
      | '(' -> Buffer.add_string buf "%28"
      | ')' -> Buffer.add_string buf "%29"
      | '<' -> Buffer.add_string buf "%3C"
      | '>' -> Buffer.add_string buf "%3E"
      | ' ' -> Buffer.add_string buf "%20"
      | c -> Buffer.add_char buf c);
    Buffer.contents buf
  ;;

  let find_closing_tag_ci s ~from ~tag =
    let needle = "</" ^ String.lowercase tag in
    let lower = String.lowercase s in
    let len = String.length s in
    let rec search pos =
      match String.substr_index ~pos lower ~pattern:needle with
      | None -> None
      | Some idx ->
        let after = idx + String.length needle in
        if after < len
           && (Char.equal s.[after] '>' || Char.is_whitespace s.[after])
        then (
          match String.index_from s after '>' with
          | Some close_gt -> Some (idx, close_gt + 1)
          | None -> None)
        else search (idx + 1)
    in
    search from
  ;;

  let format_inline_code content =
    let ticks = Helpers.max_backtick_run content + 1 in
    let delim = String.make ticks '`' in
    let needs_space =
      (not (String.is_empty content))
      && (Char.equal content.[0] '`'
          || Char.equal content.[String.length content - 1] '`')
    in
    if needs_space
    then sprintf "%s %s %s" delim content delim
    else sprintf "%s%s%s" delim content delim
  ;;

  let format_code_block content =
    let normalized = Helpers.normalize_newlines content in
    let content =
      if String.is_suffix normalized ~suffix:"\n"
      then String.drop_suffix normalized 1
      else normalized
    in
    let fence = String.make (Int.max 3 (Helpers.max_backtick_run content + 1)) '`' in
    sprintf "\n\n%s\n%s\n%s\n\n" fence content fence
  ;;

  let collapse_blank_lines text =
    let lines =
      text
      |> Helpers.normalize_newlines
      |> String.split_lines
      |> List.map ~f:String.rstrip
    in
    let rec loop acc prev_blank = function
      | [] -> List.rev acc
      | line :: rest ->
        let is_blank = String.is_empty line in
        if is_blank && prev_blank
        then loop acc true rest
        else loop (line :: acc) is_blank rest
    in
    loop [] false lines |> String.concat ~sep:"\n" |> String.strip
  ;;

  let hn_html_to_markdown html =
    let s = Helpers.normalize_newlines html in
    let len = String.length s in
    let buf = Buffer.create len in
    let rec loop i =
      if i >= len
      then ()
      else if Char.equal s.[i] '<'
      then (
        match String.index_from s (i + 1) '>' with
        | None ->
          Buffer.add_string buf (decode_html_entities (String.drop_prefix s i))
        | Some gt ->
          let inner_tag = String.sub s ~pos:(i + 1) ~len:(gt - i - 1) |> String.strip in
          let is_closing = String.is_prefix inner_tag ~prefix:"/" in
          let body_tag =
            if is_closing then String.drop_prefix inner_tag 1 |> String.strip else inner_tag
          in
          let tag_name, attrs =
            match String.lfindi body_tag ~f:(fun _ c -> Char.is_whitespace c || Char.equal c '/') with
            | None -> String.lowercase body_tag, ""
            | Some sp ->
              ( String.prefix body_tag sp |> String.lowercase
              , String.drop_prefix body_tag sp )
          in
          let next_i = gt + 1 in
          (match is_closing, tag_name with
           | false, "p" ->
             if Buffer.length buf > 0 then Buffer.add_string buf "\n\n";
             loop next_i
           | true, "p" ->
             Buffer.add_string buf "\n\n";
             loop next_i
           | false, "br" ->
             Buffer.add_char buf '\n';
             loop next_i
           | false, "pre" ->
             (match find_closing_tag_ci s ~from:next_i ~tag:"pre" with
              | Some (close_start, after_close) ->
                let block_raw =
                  String.sub s ~pos:next_i ~len:(close_start - next_i)
                in
                let code_text = strip_tags_and_decode block_raw in
                Buffer.add_string buf (format_code_block code_text);
                loop after_close
              | None -> loop next_i)
           | false, "code" ->
             (match find_closing_tag_ci s ~from:next_i ~tag:"code" with
              | Some (close_start, after_close) ->
                let code_raw =
                  String.sub s ~pos:next_i ~len:(close_start - next_i)
                in
                let code_text = strip_tags_and_decode code_raw in
                Buffer.add_string buf (format_inline_code code_text);
                loop after_close
              | None -> loop next_i)
           | false, "a" ->
             (match find_closing_tag_ci s ~from:next_i ~tag:"a" with
              | Some (close_start, after_close) ->
                let link_raw =
                  String.sub s ~pos:next_i ~len:(close_start - next_i)
                in
                let label = strip_tags_and_decode link_raw |> String.strip in
                (match extract_href attrs with
                 | Some href when not (String.is_empty href) ->
                   let safe_href = escape_markdown_link_url href in
                   if String.is_empty label
                      || String.equal label href
                      || (String.is_suffix label ~suffix:"..."
                          && String.is_prefix
                               href
                               ~prefix:(String.drop_suffix label 3))
                   then Buffer.add_string buf (sprintf "<%s>" safe_href)
                   else
                     Buffer.add_string
                       buf
                       (sprintf
                          "[%s](%s)"
                          (escape_markdown_link_label label)
                          safe_href)
                 | _ -> Buffer.add_string buf label);
                loop after_close
              | None -> loop next_i)
           | false, ("i" | "em") ->
             (match find_closing_tag_ci s ~from:next_i ~tag:tag_name with
              | Some (close_start, after_close) ->
                let inner_raw =
                  String.sub s ~pos:next_i ~len:(close_start - next_i)
                in
                let inner_text = strip_tags_and_decode inner_raw |> String.strip in
                if not (String.is_empty inner_text)
                then Buffer.add_string buf (sprintf "*%s*" inner_text);
                loop after_close
              | None -> loop next_i)
           | false, ("b" | "strong") ->
             (match find_closing_tag_ci s ~from:next_i ~tag:tag_name with
              | Some (close_start, after_close) ->
                let inner_raw =
                  String.sub s ~pos:next_i ~len:(close_start - next_i)
                in
                let inner_text = strip_tags_and_decode inner_raw |> String.strip in
                if not (String.is_empty inner_text)
                then Buffer.add_string buf (sprintf "**%s**" inner_text);
                loop after_close
              | None -> loop next_i)
           | _ -> loop next_i))
      else (
        let next_lt =
          String.index_from s i '<' |> Option.value ~default:len
        in
        let chunk = String.sub s ~pos:i ~len:(next_lt - i) in
        Buffer.add_string buf (decode_html_entities chunk);
        loop next_lt)
    in
    loop 0;
    collapse_blank_lines (Buffer.contents buf)
  ;;

  let prefix_blockquote ~depth text =
    let prefix = String.make depth '>' ^ " " in
    text
    |> String.split_lines
    |> List.map ~f:(fun line ->
      if String.is_empty line then String.make depth '>' else prefix ^ line)
    |> String.concat ~sep:"\n"
  ;;

  let hacker_news json =
    match json with
    | `Assoc fields ->
      let id = assoc_find_int fields "id" in
      let title =
        assoc_find_string fields "title"
        |> Option.map ~f:(fun t -> decode_html_entities t |> Helpers.sanitize_single_line)
        |> Option.filter ~f:(Fn.non String.is_empty)
      in
      let author =
        assoc_find_string fields "author"
        |> Option.map ~f:Helpers.sanitize_single_line
        |> Option.filter ~f:(Fn.non String.is_empty)
      in
      let points = assoc_find_int fields "points" in
      let url =
        assoc_find_string fields "url"
        |> Option.map ~f:Helpers.sanitize_single_line
        |> Option.filter ~f:(Fn.non String.is_empty)
      in
      let created_at =
        assoc_find_string fields "created_at"
        |> Option.map ~f:Helpers.sanitize_single_line
        |> Option.filter ~f:(Fn.non String.is_empty)
      in
      let top_text =
        assoc_find_string fields "text"
        |> Option.map ~f:hn_html_to_markdown
        |> Option.filter ~f:(Fn.non String.is_empty)
      in
      let children = assoc_find_list fields "children" |> Option.value ~default:[] in
      (match id, title, top_text, children with
       | None, None, None, [] -> Error "Hacker News item JSON is empty"
       | _ ->
         let heading =
           match title, id with
           | Some t, _ -> t
           | None, Some n -> sprintf "Hacker News item #%d" n
           | None, None -> "Hacker News item"
         in
         let buf = Buffer.create 2048 in
         Buffer.add_string buf (sprintf "# %s\n\n" heading);
         Option.iter author ~f:(fun a ->
           Buffer.add_string buf (sprintf "- Author: @%s\n" a));
         Option.iter points ~f:(fun p ->
           Buffer.add_string buf (sprintf "- Points: %d\n" p));
         Option.iter created_at ~f:(fun c ->
           Buffer.add_string buf (sprintf "- Created: %s\n" c));
         Option.iter url ~f:(fun u ->
           Buffer.add_string buf (sprintf "- URL: <%s>\n" u));
         Option.iter id ~f:(fun n ->
           Buffer.add_string
             buf
             (sprintf "- HN Link: <https://news.ycombinator.com/item?id=%d>\n" n));
         Option.iter top_text ~f:(fun text ->
           Buffer.add_string buf "\n";
           Buffer.add_string buf text;
           Buffer.add_string buf "\n");
         let comment_count = ref 0 in
         let truncated = ref false in
         let comments_buf = Buffer.create 2048 in
         let rec walk ~depth items =
           List.iter items ~f:(fun item ->
             if !comment_count >= max_hn_comments
             then truncated := true
             else if depth > max_hn_depth
             then truncated := true
             else (
               match item with
               | `Assoc cfields ->
                 let c_author =
                   assoc_find_string cfields "author"
                   |> Option.map ~f:Helpers.sanitize_single_line
                   |> Option.filter ~f:(Fn.non String.is_empty)
                 in
                 let c_created =
                   assoc_find_string cfields "created_at"
                   |> Option.map ~f:Helpers.sanitize_single_line
                   |> Option.filter ~f:(Fn.non String.is_empty)
                 in
                 let c_text =
                   assoc_find_string cfields "text"
                   |> Option.map ~f:hn_html_to_markdown
                   |> Option.filter ~f:(Fn.non String.is_empty)
                 in
                 let c_children =
                   assoc_find_list cfields "children" |> Option.value ~default:[]
                 in
                 (match c_text, c_author with
                  | None, None when List.is_empty c_children -> ()
                  | _ ->
                    Int.incr comment_count;
                    let author_label = Option.value c_author ~default:"deleted" in
                    let body_text = Option.value c_text ~default:"_[deleted]_" in
                    if Buffer.length comments_buf > 0
                    then Buffer.add_string comments_buf "\n\n";
                    if depth = 1
                    then (
                      let header =
                        match c_created with
                        | Some ts -> sprintf "### @%s (%s)" author_label ts
                        | None -> sprintf "### @%s" author_label
                      in
                      Buffer.add_string
                        comments_buf
                        (sprintf "%s\n\n%s" header body_text))
                    else (
                      let header =
                        match c_created with
                        | Some ts -> sprintf "**@%s** (%s)" author_label ts
                        | None -> sprintf "**@%s**" author_label
                      in
                      let block = sprintf "%s\n\n%s" header body_text in
                      Buffer.add_string
                        comments_buf
                        (prefix_blockquote ~depth:(depth - 1) block));
                    if not (List.is_empty c_children)
                    then walk ~depth:(depth + 1) c_children)
               | _ -> ()))
         in
         walk ~depth:1 children;
         if Buffer.length comments_buf > 0
         then (
           Buffer.add_string buf "\n## Comments\n\n";
           Buffer.add_buffer buf comments_buf;
           Buffer.add_string buf "\n";
           if !truncated
           then
             Buffer.add_string
               buf
               (sprintf
                  "\n_(Comments bounded at max depth %d and max %d comments.)_\n"
                  max_hn_depth
                  max_hn_comments));
         Ok (Buffer.contents buf))
    | _ -> Error "Hacker News item JSON must be an object"
  ;;

  let format_unix_date_opt seconds =
    Option.bind seconds ~f:(fun s ->
      if s < 0 || s > 253_402_300_799
      then None
      else
        Option.try_with (fun () ->
          let time =
            Time_float.of_span_since_epoch (Time_float.Span.of_sec (Float.of_int s))
          in
          Time_float.to_date time ~zone:Time_float.Zone.utc |> Date.to_string))
  ;;

  let stack_exchange_html ~site ~question_id ~question_json ~answers_json =
    let question_opt =
      match question_json with
      | `Assoc fields ->
        (match assoc_find_list fields "items" with
         | Some (`Assoc q :: _) -> Some q
         | _ -> None)
      | _ -> None
    in
    match question_opt with
    | None -> Error "Stack Exchange question JSON missing items[0]"
    | Some qfields ->
      let raw_title =
        assoc_find_string qfields "title"
        |> Option.map ~f:(fun t ->
          decode_html_entities t |> Helpers.sanitize_single_line)
        |> Option.value ~default:""
      in
      let q_body = assoc_find_string qfields "body" |> Option.value ~default:"" in
      if String.is_empty raw_title
      then Error "Stack Exchange question title is empty"
      else if String.is_empty (String.strip q_body)
      then Error "Stack Exchange question body is empty"
      else (
        let score = assoc_find_int qfields "score" |> Option.value ~default:0 in
        let author =
          assoc_find_assoc qfields "owner"
          |> Option.bind ~f:(fun o -> assoc_find_string o "display_name")
          |> Option.map ~f:(fun s ->
            decode_html_entities s |> Helpers.sanitize_single_line)
          |> Option.filter ~f:(Fn.non String.is_empty)
          |> Option.value ~default:"unknown"
        in
        let tags =
          assoc_find_list qfields "tags"
          |> Option.value ~default:[]
          |> List.filter_map ~f:(function
            | `String s ->
              let s = decode_html_entities s |> Helpers.sanitize_single_line in
              if String.is_empty s then None else Some s
            | _ -> None)
        in
        let asked_date =
          assoc_find_int qfields "creation_date" |> format_unix_date_opt
        in
        let final_url =
          match assoc_find_string qfields "link" with
          | Some link
            when String.is_prefix link ~prefix:"https://"
                 || String.is_prefix link ~prefix:"http://" -> link
          | _ -> Route.canonical_url (Stack_exchange { site; question_id })
        in
        let answers_list =
          match answers_json with
          | `Assoc afields ->
            assoc_find_list afields "items"
            |> Option.value ~default:[]
            |> List.filter_map ~f:(function
              | `Assoc af ->
                let body =
                  assoc_find_string af "body" |> Option.value ~default:""
                in
                if String.is_empty (String.strip body)
                then None
                else (
                  let score = assoc_find_int af "score" |> Option.value ~default:0 in
                  let accepted =
                    assoc_find_bool af "is_accepted" |> Option.value ~default:false
                  in
                  let author =
                    assoc_find_assoc af "owner"
                    |> Option.bind ~f:(fun o -> assoc_find_string o "display_name")
                    |> Option.map ~f:(fun s ->
                      decode_html_entities s |> Helpers.sanitize_single_line)
                    |> Option.filter ~f:(Fn.non String.is_empty)
                    |> Option.value ~default:"unknown"
                  in
                  let date =
                    assoc_find_int af "creation_date" |> format_unix_date_opt
                  in
                  Some (accepted, score, author, date, body))
              | _ -> None)
          | _ -> []
        in
        let sorted_answers =
          answers_list
          |> List.sort ~compare:(fun (acc1, s1, _, _, _) (acc2, s2, _, _, _) ->
            let c_acc = Bool.compare acc2 acc1 in
            if c_acc <> 0 then c_acc else Int.compare s2 s1)
          |> fun xs -> List.take xs max_stackexchange_answers
        in
        let buf = Buffer.create 4096 in
        let escaped_title = html_escape raw_title in
        Buffer.add_string buf "<!doctype html>\n<html>\n<head><meta charset=\"utf-8\"><title>";
        Buffer.add_string buf escaped_title;
        Buffer.add_string buf "</title></head>\n<body>\n<h1>";
        Buffer.add_string buf escaped_title;
        Buffer.add_string buf "</h1>\n<p>";
        let meta_parts =
          List.filter_opt
            [ Some (sprintf "Site: %s" (html_escape site))
            ; Some (sprintf "Score: %d" score)
            ; Some (sprintf "Author: %s" (html_escape author))
            ; (if List.is_empty tags
               then None
               else
                 Some
                   (sprintf
                      "Tags: %s"
                      (tags |> List.map ~f:html_escape |> String.concat ~sep:", ")))
            ; Option.map asked_date ~f:(fun d -> sprintf "Asked: %s" (html_escape d))
            ]
        in
        Buffer.add_string buf (String.concat meta_parts ~sep:" | ");
        Buffer.add_string buf "</p>\n";
        Buffer.add_string buf q_body;
        Buffer.add_string buf "\n";
        if not (List.is_empty sorted_answers)
        then (
          Buffer.add_string buf "<h2>Answers</h2>\n";
          List.iteri sorted_answers ~f:(fun idx (accepted, a_score, a_author, a_date, a_body) ->
            let details =
              List.filter_opt
                [ (if accepted then Some "Accepted" else None)
                ; Some (sprintf "Score: %d" a_score)
                ; Some (sprintf "Author: %s" (html_escape a_author))
                ; Option.map a_date ~f:html_escape
                ]
              |> String.concat ~sep:", "
            in
            Buffer.add_string
              buf
              (sprintf "<h3>Answer %d (%s)</h3>\n" (idx + 1) details);
            Buffer.add_string buf a_body;
            Buffer.add_string buf "\n"));
        Buffer.add_string buf "</body>\n</html>\n";
        Ok (Buffer.contents buf, final_url))
  ;;
end
