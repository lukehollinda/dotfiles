#!/usr/bin/env bash
# Pick a merge request with fzf and open it in the browser. A Rex action
# defined by mr_picker in rex/gitlab.lua supplies the list; ctrl-r fetches it
# again.
#   $1             = the action
#   --list [ARGS]  = print the list as url<TAB>reference<TAB>title, passing ARGS
#                    to the action, and keep the action's JSON for --preview
#   --preview URL  = print the details of one merge request from that JSON

case "${1:-}" in
--list)
    shift
    rex do "$MRS_ACTION" "$@" --json | tee "$MRS_JSON" |
        jq -r '.[] | [.url, .reference, .title] | @tsv'
    exit
    ;;
--preview)
    mr=$(jq --arg url "$2" '.[] | select(.url == $url)' "$MRS_JSON")
    # fzf draws its scrollbar inside FZF_PREVIEW_COLUMNS.
    cols=$((${FZF_PREVIEW_COLUMNS:-80} - 2))
    IFS=$'\t' read -r title author updated additions deletions files pipeline labels < <(jq -r \
        '[.title, .author, .updated_at[:10], .additions, .deletions, .files, (.pipeline // "none" | ascii_downcase), .labels] | @tsv' <<<"$mr")
    case "$pipeline" in
    success) colour=32 ;;
    failed) colour=31 ;;
    none) colour=0 ;;
    *) colour=33 ;;
    esac
    # Folded before colouring, so fzf never splits a word and fold never counts escapes.
    fold -s -w "$cols" <<<"$title" | sed $'s/.*/\e[1;36m&\e[0m/'
    printf '@%s · updated %s\n' "$author" "$updated"
    printf '\e[32m+%s\e[0m \e[31m−%s\e[0m · %s files · pipeline: \e[%sm%s\e[0m\n' \
        "$additions" "$deletions" "$files" "$colour" "$pipeline"
    [[ -n "$labels" ]] && fold -s -w "$cols" <<<"labels: $labels" | sed $'s/.*/\e[2m&\e[0m/'
    printf '%*s\n' "$cols" '' | tr ' ' '─'
    jq -r '.description // ""' <<<"$mr" | glow --style=dark --width="$cols" -
    exit
    ;;
esac

MRS_ACTION=$1
MRS_JSON=$(mktemp) || exit 1
export MRS_ACTION MRS_JSON
trap 'rm -f "$MRS_JSON"' EXIT

self=$(printf %q "$0")
url=$("$0" --list | fzf --delimiter='\t' --with-nth=2.. --header='ctrl-r: refresh' \
    --preview="$self --preview {1}" --preview-window=right,50%,wrap,noinfo \
    --bind="ctrl-r:reload($self --list refresh=true)" | cut -f1)
[[ -z "$url" ]] && exit 0

open "$url"
