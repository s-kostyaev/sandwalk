open! Core

module Endpoint : sig
  val default_github_api : string
  val default_github_raw : string
  val default_hn_api : string
  val default_stackexchange_api : string

  val validate_optional_origin
    :  name:string
    -> string option
    -> (string option, string) Result.t

  val validate_origin
    :  name:string
    -> default:string
    -> string option
    -> (string, string) Result.t
end

module Route : sig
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

  val match_url : string -> t option
  val adapter_name : t -> string
  val extraction_profile : t -> string
  val canonical_url : t -> string
  val percent_encode_path_segment : string -> string

  val github_raw_blob_url
    :  origin:string
    -> owner:string
    -> repo:string
    -> ref_:string
    -> path:string
    -> string

  val github_readme_url
    :  origin:string
    -> owner:string
    -> repo:string
    -> string

  val github_issue_url
    :  origin:string
    -> owner:string
    -> repo:string
    -> number:int
    -> string

  val github_issue_comments_url
    :  origin:string
    -> owner:string
    -> repo:string
    -> number:int
    -> string

  val wikipedia_rest_html_url
    :  origin_override:string option
    -> lang:string
    -> encoded_title:string
    -> string * string

  val hn_item_url : origin:string -> id:int -> string

  val stackexchange_question_url
    :  origin:string
    -> site:string
    -> question_id:int
    -> string

  val stackexchange_answers_url
    :  origin:string
    -> site:string
    -> question_id:int
    -> string
end

module Redact : sig
  val string : secret:string option -> string -> string
  val json : secret:string option -> Yojson.Safe.t -> Yojson.Safe.t
end

module Render : sig
  type text_error =
    | Binary_content
    | Empty_content
  [@@deriving equal, sexp_of]

  val max_github_comments : int
  val max_hn_depth : int
  val max_hn_comments : int
  val max_stackexchange_answers : int

  val infer_language : string -> string
  val decode_html_entities : string -> string
  val hn_html_to_markdown : string -> string
  val ensure_top_heading : title:string -> string -> string
  val ensure_h1_heading : title:string -> string -> string

  val github_blob
    :  owner:string
    -> repo:string
    -> ref_:string
    -> path:string
    -> body:string
    -> (string, text_error) Result.t

  val github_readme
    :  owner:string
    -> repo:string
    -> body:string
    -> (string, text_error) Result.t

  val github_issue
    :  owner:string
    -> repo:string
    -> kind:Route.github_issue_kind
    -> number:int
    -> issue_json:Yojson.Safe.t
    -> comments_json:Yojson.Safe.t
    -> (string, string) Result.t

  val hacker_news : Yojson.Safe.t -> (string, string) Result.t

  val stack_exchange_html
    :  site:string
    -> question_id:int
    -> question_json:Yojson.Safe.t
    -> answers_json:Yojson.Safe.t
    -> (string * string, string) Result.t
end
