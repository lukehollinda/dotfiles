#!/usr/bin/env bash
# Print the id of the Rex session labelled with a directory's name, creating
# the session if needed. A new session opens a "main" tab with nvim beside a
# shell, except "scratch", which gets a bare shell. No client is switched.
#   $1 = the directory

dir=$(cd "$1" && pwd) || exit 1
name=$(basename "$dir")

session=$(rex ls --json | jq -r --arg name "$name" \
    'first(.sessions[] | select(.label == $name) | .session_id) // empty')

if [[ -z "$session" ]]; then
    created=$(rex new "$name" -c "$dir" --window main --json) || exit 1
    session=$(jq -r '.session_id' <<<"$created")

    if [[ "$name" != "scratch" ]]; then
        editor=$(jq -r '.initial_windows[0].block_ids[0]' <<<"$created")
        rex split -s "$session" -b "$editor" --split=right --ratio 35 --focus=false -c "$dir" >/dev/null
        # Typed into a shell, so quitting nvim leaves the shell behind.
        rex send -s "$session" -b "$editor" 'nvim .'
        rex send-key -s "$session" -b "$editor" enter
    fi
fi

echo "$session"
