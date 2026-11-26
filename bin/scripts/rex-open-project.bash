#!/usr/bin/env bash
# Pick a git repo with fzf and switch to its Rex session, which
# rex-project-session.bash creates if needed.
#   $1 = the client to switch, as passed by the open_project action
#   $2 = the session history file, most recent session first

PROJECT_DIRECTORIES=(
    "$HOME"
    "$HOME/work"
    "$HOME/person"
    "$HOME/person/dev"
    "$HOME/upstream"
)

client_args=()
[[ -n "${1:-}" ]] && client_args=(-C "$1")

# Each session label's place in the history; open sessions missing from it rank
# after those in it, and repos without a session after both. The home repo ranks
# ahead of all of them.
ranks=$(rex ls --json | jq -c --rawfile history <(cat "${2:-}" 2>/dev/null) '
    ($history | split("\n")) as $ids
    | [.sessions[] | .session_id as $id | {key: .label, value: ($ids | index($id) // 1e6)}]
    | from_entries')

# --tiebreak=index keeps that order among equally good matches.
selected=$(find "${PROJECT_DIRECTORIES[@]}" -mindepth 2 -maxdepth 2 -type d -name ".git" 2>/dev/null \
    | sed -e 's|/\.git$||' -e "s|^$HOME/||" \
    | jq -R -n -r --argjson ranks "$ranks" '[inputs] | sort_by(split("/") | last | if . == "home" then -1 else $ranks[.] // 2e6 end) | .[]' \
    | fzf --tiebreak=index)
[[ -z "$selected" ]] && exit 0

session=$("$(dirname "$0")/rex-project-session.bash" "$HOME/$selected") || exit 1

rex "${client_args[@]}" do session.select session_id="$session"
