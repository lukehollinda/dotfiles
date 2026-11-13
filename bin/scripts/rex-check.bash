#!/usr/bin/env bash
# Fails when the Rex config in this checkout does not load cleanly on
# rex-test.bash's private server, or binds a key to an action that does not
# exist. Warnings fail too: an unknown action is one.
set -euo pipefail

rex=$(dirname "$0")/rex-test.bash

#   stdin = JSON with a .diagnostics list
complaints() {
    jq -r '.diagnostics[] | "\(.severity) \(.source // "?"): \(.message)" + (if .key then " (key \(.key))" else "" end)'
}

# reload exits 1 on an error, after printing the JSON that names it
loaded=$("$rex" config reload --json) || true
if [[ $(jq '.diagnostics | length' <<<"$loaded") != 0 ]]; then
    complaints <<<"$loaded"
    echo "FAIL: rex/init.lua did not load cleanly"
    exit 1
fi

# The server checks bindings only against a client's declared actions, and no
# app is connected to the private server to declare them.
# shortcut: every dotted name the server does not offer is declared as a client
# action, so a misspelled client action (pane.focsu) passes. Upgrade when the
# action list of a real client can be read without the live server.
request=$("$rex" keymap --json | jq '{
  server_actions: "none",
  actions: ([.bindings[].action] - [.actions[].name] | unique
    | map(select(contains(".")) | {name: ., kind: "client"}))
}')
checked=$("$rex" keymap --request - --json <<<"$request") || true
if [[ $(jq '.diagnostics | length' <<<"$checked") != 0 ]]; then
    complaints <<<"$checked"
    echo "FAIL: the keymap has complaints"
    exit 1
fi

echo "ok: config loaded, $(jq '.bindings | length' <<<"$checked") bindings, no complaints"
echo "not checked, client actions: $(jq -r '[.actions[].name] | join(" ")' <<<"$request")"
