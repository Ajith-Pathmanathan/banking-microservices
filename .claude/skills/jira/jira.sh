#!/usr/bin/env bash
# Thin wrapper around the Jira Cloud REST API for the /jira, /day-task and /review-code skills.
#
# Connection details live OUTSIDE the repo, in ~/.config/banking-jira/env (chmod 600):
#   JIRA_BASE_URL=https://<your-site>.atlassian.net
#   JIRA_EMAIL=<atlassian login email>
#   JIRA_API_TOKEN=<token from id.atlassian.com → Security → API tokens>
#   JIRA_PROJECT_KEY=KAN
#   JIRA_BOARD_ID=1
# Never copy these values into a tracked file: the site name and email are personal data.
set -euo pipefail

CONFIG="${JIRA_ENV_FILE:-$HOME/.config/banking-jira/env}"

die() { echo "jira.sh: $*" >&2; exit 1; }

usage() {
  cat >&2 <<'EOF'
Usage: jira.sh <command> [args]

  whoami                              check the login works
  meta                                project style, issue types, board type, sprint support
  search '<JQL>'                      matching issues as a JSON array
  create --type T --summary S [--desc-file F] [--parent KEY] [--labels a,b]
         [--fix-version NAME] [--priority NAME]          prints the new key
  update KEY [--summary S] [--desc-file F] [--labels a,b] [--fix-version NAME]
         [--parent KEY] [--priority NAME]
  comment KEY FILE                    add a comment (wiki text) from a file
  transition KEY '<status name>'      move an issue, e.g. 'In Progress', 'Done'
  link KEY OTHER_KEY [link type]      default link type: Relates
  delete KEY                          delete one issue (only for tickets created by mistake)
  sprints [state]                     state = active,future,closed (default: all)
  sprint-create NAME START END [GOAL] dates as YYYY-MM-DD; prints the sprint id
  sprint-add SPRINT_ID KEY [KEY...]   move issues into a sprint (max 50 per call)
  sprint-start SPRINT_ID
  sprint-close SPRINT_ID
  versions                            releases of the project
  version-create NAME [RELEASE_DATE] [DESCRIPTION]
  version-release NAME                mark a release as released today
  export [DIR]                        backup to DIR (default: learning/jira-backup)
  raw METHOD PATH [JSON_BODY]         escape hatch, e.g. raw GET /rest/api/3/priority
EOF
  exit 2
}

[[ $# -ge 1 ]] || usage
command -v curl >/dev/null || die "curl is not installed"
command -v jq >/dev/null || die "jq is not installed"

[[ -r "$CONFIG" ]] || die "config file not found: $CONFIG
Create it (outside the repo) with JIRA_BASE_URL, JIRA_EMAIL, JIRA_API_TOKEN,
JIRA_PROJECT_KEY and JIRA_BOARD_ID, then run: chmod 600 $CONFIG"

set -a
# shellcheck disable=SC1090
source "$CONFIG"
set +a
for var in JIRA_BASE_URL JIRA_EMAIL JIRA_API_TOKEN JIRA_PROJECT_KEY JIRA_BOARD_ID; do
  [[ -n "${!var:-}" ]] || die "$var is missing in $CONFIG"
done
JIRA_BASE_URL="${JIRA_BASE_URL%/}"

# Credentials go to curl through a config stream, so they never show up in `ps` output.
auth_config() {
  local user="$JIRA_EMAIL:$JIRA_API_TOKEN"
  user="${user//\\/\\\\}"
  user="${user//\"/\\\"}"
  printf 'user = "%s"\n' "$user"
}

# api METHOD PATH [JSON_BODY] → response body on stdout; non-2xx prints the error and returns 1.
api() {
  local method="$1" path="$2" body="${3-}" out code
  out="$(mktemp)"
  if [[ -n "$body" ]]; then
    code="$(curl -sS -K <(auth_config) -o "$out" -w '%{http_code}' -X "$method" \
      -H 'Accept: application/json' -H 'Content-Type: application/json' \
      --data-binary @- "$JIRA_BASE_URL$path" <<<"$body")" || { rm -f "$out"; return 1; }
  else
    code="$(curl -sS -K <(auth_config) -o "$out" -w '%{http_code}' -X "$method" \
      -H 'Accept: application/json' "$JIRA_BASE_URL$path")" || { rm -f "$out"; return 1; }
  fi
  if [[ "$code" -ge 400 ]]; then
    echo "jira.sh: $method $path failed with HTTP $code" >&2
    cat "$out" >&2; echo >&2
    rm -f "$out"
    return 1
  fi
  cat "$out"
  rm -f "$out"
}

# Id of the "Sprint" custom field, or empty when the project has no sprints.
sprint_field() {
  api GET /rest/api/3/field | jq -r '[.[] | select(.name == "Sprint") | .id][0] // ""'
}

# search_all JQL FIELDS_JSON → every matching raw issue as one JSON array (handles paging).
search_all() {
  # Pages are collected in a temp file: passing them as jq arguments hits the kernel's
  # argument size limit once the board holds more than a few dozen tickets.
  local jql="$1" fields="$2" token="" page prefix=/rest/api/2 pages
  pages="$(mktemp)"
  while :; do
    local body
    body="$(jq -n --arg jql "$jql" --argjson fields "$fields" --arg token "$token" \
      '{jql: $jql, fields: $fields, maxResults: 100} + (if $token != "" then {nextPageToken: $token} else {} end)')"
    if ! page="$(api POST "$prefix/search/jql" "$body" 2>/dev/null)"; then
      # v2 returns plain-text descriptions; fall back to v3 if the site does not offer it.
      [[ "$prefix" == /rest/api/2 ]] || { rm -f "$pages"; api POST "$prefix/search/jql" "$body" >/dev/null; return 1; }
      prefix=/rest/api/3
      continue
    fi
    jq -c '.issues // []' <<<"$page" >>"$pages"
    token="$(jq -r '.nextPageToken // ""' <<<"$page")"
    [[ -n "$token" ]] || break
  done
  jq -s 'add // []' "$pages"
  rm -f "$pages"
}

NORMALISE='
  def norm($sf): {
    key,
    type: .fields.issuetype.name,
    summary: .fields.summary,
    status: .fields.status.name,
    statusCategory: .fields.status.statusCategory.key,
    priority: (.fields.priority.name // null),
    labels: (.fields.labels // []),
    parent: (.fields.parent.key // null),
    fixVersions: [.fields.fixVersions[]?.name],
    sprints: (if $sf != "" then [.fields[$sf][]?.name] else [] end),
    resolved: (.fields.resolutiondate // null)
  };
  def keynum: (.key | split("-") | last | tonumber);
'

# issue_fields <flags...> → JSON object for the "fields" of a create/update call.
issue_fields() {
  local type="" summary="" desc_file="" parent="" labels="" fix_version="" priority="" with_project="$1"
  shift
  while [[ $# -gt 0 ]]; do
    [[ $# -ge 2 ]] || die "option $1 needs a value"
    case "$1" in
      --type) type="$2" ;;
      --summary) summary="$2" ;;
      --desc-file) desc_file="$2" ;;
      --parent) parent="$2" ;;
      --labels) labels="$2" ;;
      --fix-version) fix_version="$2" ;;
      --priority) priority="$2" ;;
      *) die "unknown option: $1" ;;
    esac
    shift 2
  done
  local desc="" has_desc=false
  if [[ -n "$desc_file" ]]; then
    [[ -r "$desc_file" ]] || die "cannot read description file: $desc_file"
    desc="$(cat "$desc_file")"
    has_desc=true
  fi
  jq -n --arg project "$JIRA_PROJECT_KEY" --arg with_project "$with_project" --arg type "$type" \
    --arg summary "$summary" --arg desc "$desc" --argjson has_desc "$has_desc" --arg parent "$parent" \
    --arg labels "$labels" --arg fix "$fix_version" --arg priority "$priority" '
    (if $with_project == "yes" then {project: {key: $project}} else {} end)
    + (if $type != "" then {issuetype: {name: $type}} else {} end)
    + (if $summary != "" then {summary: $summary} else {} end)
    + (if $has_desc then {description: $desc} else {} end)
    + (if $parent != "" then {parent: {key: $parent}} else {} end)
    + (if $labels != "" then {labels: ($labels | split(",") | map(select(length > 0)))} else {} end)
    + (if $fix != "" then {fixVersions: [{name: $fix}]} else {} end)
    + (if $priority != "" then {priority: {name: $priority}} else {} end)'
}

iso_date() { # YYYY-MM-DD + HH:MM:SS → 2026-11-16T00:00:00.000+05:30
  date -d "$1 $2" '+%Y-%m-%dT%H:%M:%S.000%:z' || die "bad date: $1 (use YYYY-MM-DD)"
}

cmd="$1"
shift

case "$cmd" in
  whoami)
    api GET /rest/api/3/myself | jq -r '"Logged in as: \(.displayName) (active: \(.active))"'
    ;;

  meta)
    project="$(api GET "/rest/api/3/project/$JIRA_PROJECT_KEY")"
    board="$(api GET "/rest/agile/1.0/board/$JIRA_BOARD_ID" 2>/dev/null || echo '{}')"
    if api GET "/rest/agile/1.0/board/$JIRA_BOARD_ID/sprint?maxResults=1" >/dev/null 2>&1; then
      sprints_enabled=true
    else
      sprints_enabled=false
    fi
    priorities="$(api GET /rest/api/3/priority 2>/dev/null || echo '[]')"
    jq -n --argjson p "$project" --argjson b "$board" --argjson s "$sprints_enabled" --argjson pr "$priorities" '{
      projectKey: $p.key, projectName: $p.name, projectId: $p.id,
      style: ($p.style // "unknown"),
      issueTypes: [$p.issueTypes[]? | {name, subtask}],
      boardName: ($b.name // null), boardType: ($b.type // null),
      sprintsEnabled: $s,
      priorities: [$pr[]?.name]
    }'
    ;;

  search)
    [[ $# -ge 1 ]] || die "search needs a JQL string"
    sf="$(sprint_field)"
    fields="$(jq -n --arg sf "$sf" '["summary","status","issuetype","labels","parent","fixVersions","priority","resolutiondate"] + (if $sf != "" then [$sf] else [] end)')"
    search_all "$1" "$fields" | jq --arg sf "$sf" "$NORMALISE"'map(norm($sf)) | sort_by(keynum)'
    ;;

  create)
    fields="$(issue_fields yes "$@")"
    jq -e 'has("issuetype") and has("summary")' <<<"$fields" >/dev/null || die "create needs --type and --summary"
    api POST /rest/api/2/issue "$(jq -n --argjson f "$fields" '{fields: $f}')" | jq -r '.key'
    ;;

  update)
    [[ $# -ge 2 ]] || die "update needs KEY and at least one option"
    key="$1"; shift
    fields="$(issue_fields no "$@")"
    api PUT "/rest/api/2/issue/$key" "$(jq -n --argjson f "$fields" '{fields: $f}')" >/dev/null
    echo "updated $key"
    ;;

  comment)
    [[ $# -eq 2 ]] || die "comment needs KEY and FILE"
    [[ -r "$2" ]] || die "cannot read comment file: $2"
    api POST "/rest/api/2/issue/$1/comment" "$(jq -n --arg b "$(cat "$2")" '{body: $b}')" >/dev/null
    echo "commented on $1"
    ;;

  transition)
    [[ $# -eq 2 ]] || die "transition needs KEY and a status name"
    id="$(api GET "/rest/api/3/issue/$1/transitions" | jq -r --arg n "$2" '
      [.transitions[] | select((.name | ascii_downcase) == ($n | ascii_downcase)
                            or (.to.name | ascii_downcase) == ($n | ascii_downcase)) | .id][0] // ""')"
    if [[ -z "$id" ]]; then
      echo "jira.sh: no transition to '$2' from the current status of $1. Available:" >&2
      api GET "/rest/api/3/issue/$1/transitions" | jq -r '.transitions[] | "  \(.name) → \(.to.name)"' >&2
      exit 1
    fi
    api POST "/rest/api/3/issue/$1/transitions" "$(jq -n --arg id "$id" '{transition: {id: $id}}')" >/dev/null
    echo "$1 → $2"
    ;;

  link)
    [[ $# -ge 2 ]] || die "link needs two issue keys"
    api POST /rest/api/2/issueLink "$(jq -n --arg a "$1" --arg b "$2" --arg t "${3:-Relates}" \
      '{type: {name: $t}, inwardIssue: {key: $a}, outwardIssue: {key: $b}}')" >/dev/null
    echo "linked $1 ↔ $2"
    ;;

  delete)
    [[ $# -eq 1 ]] || die "delete needs exactly one KEY"
    api DELETE "/rest/api/3/issue/$1" >/dev/null
    echo "deleted $1"
    ;;

  sprints)
    state="${1:-active,future,closed}"
    start=0
    all='[]'
    while :; do
      page="$(api GET "/rest/agile/1.0/board/$JIRA_BOARD_ID/sprint?state=$state&startAt=$start&maxResults=50")"
      all="$(jq -n --argjson a "$all" --argjson p "$page" '$a + $p.values')"
      [[ "$(jq -r '.isLast // true' <<<"$page")" == "false" ]] || break
      start=$((start + 50))
    done
    jq 'map({id, name, state, startDate: (.startDate // null), endDate: (.endDate // null), goal: (.goal // "")})' <<<"$all"
    ;;

  sprint-create)
    [[ $# -ge 3 ]] || die "sprint-create needs NAME START END [GOAL]"
    api POST /rest/agile/1.0/sprint "$(jq -n --arg n "$1" --arg s "$(iso_date "$2" 00:00:00)" \
      --arg e "$(iso_date "$3" 23:59:00)" --arg g "${4:-}" --argjson b "$JIRA_BOARD_ID" \
      '{name: $n, startDate: $s, endDate: $e, originBoardId: $b} + (if $g != "" then {goal: $g} else {} end)')" \
      | jq -r '.id'
    ;;

  sprint-add)
    [[ $# -ge 2 ]] || die "sprint-add needs SPRINT_ID and at least one KEY"
    sid="$1"; shift
    [[ $# -le 50 ]] || die "sprint-add takes at most 50 issues per call"
    api POST "/rest/agile/1.0/sprint/$sid/issue" "$(jq -n '{issues: $ARGS.positional}' --args "$@")" >/dev/null
    echo "added $# issue(s) to sprint $sid"
    ;;

  sprint-start)
    [[ $# -eq 1 ]] || die "sprint-start needs SPRINT_ID"
    api POST "/rest/agile/1.0/sprint/$1" '{"state":"active"}' >/dev/null
    echo "sprint $1 started"
    ;;

  sprint-close)
    [[ $# -eq 1 ]] || die "sprint-close needs SPRINT_ID"
    api POST "/rest/agile/1.0/sprint/$1" '{"state":"closed"}' >/dev/null
    echo "sprint $1 closed"
    ;;

  versions)
    api GET "/rest/api/3/project/$JIRA_PROJECT_KEY/versions" \
      | jq 'map({id, name, released, releaseDate: (.releaseDate // null), description: (.description // "")})'
    ;;

  version-create)
    [[ $# -ge 1 ]] || die "version-create needs NAME [RELEASE_DATE] [DESCRIPTION]"
    pid="$(api GET "/rest/api/3/project/$JIRA_PROJECT_KEY" | jq -r '.id')"
    api POST /rest/api/3/version "$(jq -n --arg n "$1" --arg d "${2:-}" --arg desc "${3:-}" --argjson pid "$pid" \
      '{name: $n, projectId: $pid}
       + (if $d != "" then {releaseDate: $d} else {} end)
       + (if $desc != "" then {description: $desc} else {} end)')" | jq -r '"created release \(.name) (id \(.id))"'
    ;;

  version-release)
    [[ $# -eq 1 ]] || die "version-release needs NAME"
    vid="$(api GET "/rest/api/3/project/$JIRA_PROJECT_KEY/versions" | jq -r --arg n "$1" '[.[] | select(.name == $n) | .id][0] // ""')"
    [[ -n "$vid" ]] || die "no release named '$1'"
    api PUT "/rest/api/3/version/$vid" "$(jq -n --arg d "$(date +%F)" '{released: true, releaseDate: $d}')" >/dev/null
    echo "released $1"
    ;;

  export)
    root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
    dir="${1:-$root/learning/jira-backup}"
    mkdir -p "$dir"
    sf="$(sprint_field)"
    fields="$(jq -n --arg sf "$sf" '["summary","status","issuetype","labels","parent","fixVersions","priority","resolutiondate","description","comment"] + (if $sf != "" then [$sf] else [] end)')"
    # Only the fields below are kept: no account ids, emails or site links reach the repo.
    search_all "project = \"$JIRA_PROJECT_KEY\" ORDER BY key ASC" "$fields" \
      | jq --arg sf "$sf" "$NORMALISE"'
          map(norm($sf) + {
            description: (.fields.description // null),
            comments: [.fields.comment.comments[]? | {created, body}]
          }) | sort_by(keynum)' >"$dir/issues.json"
    jq -r --arg today "$(date +%F)" '
      def cat($c): map(select(.statusCategory == $c)) | length;
      def daynum: ([.labels[] | select(test("^day-[0-9]+$")) | ltrimstr("day-") | tonumber][0] // null);
      . as $all
      | ($all | map(select(daynum != null)) | sort_by(daynum)) as $days
      | "# Jira board snapshot",
        "",
        "Generated by `.claude/skills/jira/jira.sh export` on \($today). Do not edit by hand.",
        "Jira is the source of truth; this copy exists so the plan and history survive if the Jira site is lost.",
        "",
        "| | Tickets |",
        "|---|---|",
        "| Done | \($all | cat("done")) |",
        "| In progress | \($all | cat("indeterminate")) |",
        "| To do | \($all | cat("new")) |",
        "| **Total** | \($all | length) |",
        "",
        "**Roadmap days done**: \($days | cat("done")) / \($days | length)",
        "",
        "## Roadmap days",
        "",
        "| Ticket | Summary | Status | Sprint | Release |",
        "|---|---|---|---|---|",
        ($days[] | "| \(.key) | \(.summary | gsub("\\|"; "/")) | \(.status) | \(.sprints | last // "") | \(.fixVersions | join(", ")) |")
    ' "$dir/issues.json" >"$dir/BOARD.md"
    echo "exported $(jq length "$dir/issues.json") issues to $dir"
    ;;

  raw)
    [[ $# -ge 2 ]] || die "raw needs METHOD and PATH"
    api "$1" "$2" "${3-}"
    ;;

  *)
    usage
    ;;
esac
