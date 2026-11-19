#!/usr/bin/env bash
# Pick a merge request awaiting my review with fzf and open it in the browser.
# The gitlab_review_requests action supplies the list; ctrl-r fetches it again.
#   --list [ARGS] = print the list as url<TAB>reference<TAB>title, passing ARGS
#                   to the action

if [[ "${1:-}" == --list ]]; then
    shift
    rex do gitlab_review_requests "$@" --json | jq -r '.[] | [.url, .reference, .title] | @tsv'
    exit
fi

self=$(printf %q "$0")
url=$("$0" --list | fzf --delimiter='\t' --with-nth=2.. --header='ctrl-r: refresh' \
    --bind="ctrl-r:reload($self --list refresh=true)" | cut -f1)
[[ -z "$url" ]] && exit 0

open "$url"
