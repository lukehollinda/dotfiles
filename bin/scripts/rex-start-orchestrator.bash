#!/usr/bin/env bash
# Start the orchestrator Claude in the main pane of the "home" session, with
# workdash split to its right, and show the session in the app. A pane already
# running its program is left alone, so this is safe to run again.
#   $@ = extra claude arguments, such as --continue

dir=$HOME/home

session=$(rex ls --json | jq -r 'first(.sessions[] | select(.label == "home") | .session_id) // empty')
if [[ -z "$session" ]]; then
    created=$(rex new home -c "$dir" --window main --json) || exit 1
    session=$(jq -r '.session_id' <<<"$created")
fi

blocks=$(rex block ls -s "$session" --json) || exit 1
# The first pane of the "main" tab's layout, its top-left one.
main=$(rex window ls -s "$session" --json | jq -r '
    (first(.windows[] | select(.label == "main")) // .windows[0])
    | first(.layers[].layout | .. | .block_id? // empty)')

# $1 = block, $2 = the program it should be running, $3 = the command line
# that starts it, typed into the pane's shell so quitting leaves the shell.
start() {
    local name
    name=$(rex block call -s "$session" -b "$1" process | jq -r '.foreground.name // empty')
    [[ "$name" == "$2" ]] && return
    if [[ "$name" != "$(basename "$SHELL")" ]]; then
        echo "rex-start-orchestrator: pane $1 is running ${name:-nothing}, not a shell; left alone" >&2
        return 1
    fi
    rex send -s "$session" -b "$1" "$3"
    rex send-key -s "$session" -b "$1" enter
}

args=$( (($#)) && printf ' %q' "$@")
start "$main" claude "cd $(printf %q "$dir") && claude -n orchestrator$args"

# A restored workdash pane comes back as a shell, so it is reused.
workdash=$(jq -r 'first(.blocks[] | select(.label == "workdash") | .block_id) // empty' <<<"$blocks")
if [[ -n "$workdash" ]]; then
    start "$workdash" workdash "$HOME/go/bin/workdash"
else
    rex split -s "$session" -b "$main" --split=right --ratio 30 --focus=false --keep-open \
        -c "$dir" --label workdash -- "$HOME/go/bin/workdash" >/dev/null
fi

# shortcut: switches the first connected app, which may be the wrong one when
# several are connected; upgrade if a second app is ever in use.
client=$(rex client ls --json | jq -r 'first(.clients[] | select(.info.kind == "app") | .client_id) // empty')
[[ -n "$client" ]] && rex -C "$client" do session.select session_id="$session"
