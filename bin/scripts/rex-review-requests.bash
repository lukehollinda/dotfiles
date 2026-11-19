#!/usr/bin/env bash
# Pick a merge request awaiting my review with fzf and open it in the browser.
# The gitlab_review_requests action supplies the list; ctrl-r fetches it again.
#   --list [ARGS]  = print the list as url<TAB>reference<TAB>title, passing ARGS
#                    to the action, and keep the action's JSON for --preview
#   --preview URL  = print the details of one merge request from that JSON

case "${1:-}" in
--list)
    shift
    rex do gitlab_review_requests "$@" --json | tee "$REVIEW_REQUESTS" |
        jq -r '.[] | [.url, .reference, .title] | @tsv'
    exit
    ;;
--preview)
    mr=$(jq --arg url "$2" '.[] | select(.url == $url)' "$REVIEW_REQUESTS")
    jq -r '"\(.reference) · @\(.author) · updated \(.updated_at[:10])",
        .title,
        "+\(.additions) −\(.deletions) · \(.files) files · pipeline: \(.pipeline // "none" | ascii_downcase)",
        if .labels != "" then "labels: \(.labels)" else empty end' <<<"$mr"
    printf '%*s\n' "${FZF_PREVIEW_COLUMNS:-40}" '' | tr ' ' '─'
    jq -r '.description // ""' <<<"$mr" |
        bat -l md --color=always --style=plain --wrap=auto --terminal-width="${FZF_PREVIEW_COLUMNS:-80}"
    exit
    ;;
esac

REVIEW_REQUESTS=$(mktemp) || exit 1
export REVIEW_REQUESTS
trap 'rm -f "$REVIEW_REQUESTS"' EXIT

self=$(printf %q "$0")
url=$("$0" --list | fzf --delimiter='\t' --with-nth=2.. --header='ctrl-r: refresh' \
    --preview="$self --preview {1}" --preview-window=right,50%,wrap \
    --bind="ctrl-r:reload($self --list refresh=true)" | cut -f1)
[[ -z "$url" ]] && exit 0

open "$url"
