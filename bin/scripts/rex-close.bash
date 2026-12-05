#!/usr/bin/env bash
# Close what a pane belongs to: in an agent's tab (a worktree under
# .claude/worktrees/), remove the worktree and close the tab; anywhere else,
# close the session.
#
# Killing nvim leaves its LSP servers running as orphans, so each nvim is asked
# to quit first. Nothing closes while an nvim holds unsaved buffers, the worktree
# has changes or commits that are neither pushed nor on the default branch, or,
# for a session, any pane runs Claude. A branch whose changes are all on the
# default branch is deleted with its worktree, even after a squash or rebase.
# Once the default branch has changed the same files, git can no longer see a
# squash or rebase merge, so the caller may vouch for a merged commit: a
# worktree whose HEAD is exactly that commit closes, and its branch is deleted.
#
# Run without a terminal on stdin, as an agent does, it closes agent tabs only,
# including the tab of a launch that failed, and reports a refusal on stderr
# with exit status 1.
#   $1 = session, $2 = the pane to close from,
#   $3 = optional, a commit known to be merged, such as an MR's head SHA

session="$1"
block="$2"
vouched="$3"

refuse() {
    echo "$1" >&2
    # The float closes on exit, so it waits for the message to be read.
    [[ -t 0 ]] && read -r -s -n 1 -p "Press any key to close."
    exit 1
}

# $1 = block, $2 = field of its foreground process, such as name or cwd
foreground() {
    rex block call -s "$session" -b "$1" process | jq -r --arg field "$2" '.foreground[$field] // empty'
}

blocks_json=$(rex block ls -s "$session" --json)
cwd=$(foreground "$block" cwd)
# A pane whose program has exited has no cwd, and git -C "" reads the caller's.
worktree=$([[ -n "$cwd" ]] && git -C "$cwd" rev-parse --show-toplevel 2>/dev/null)
[[ "$worktree" == */.claude/worktrees/* ]] || worktree=""

window=$(jq -r --arg b "$block" '.blocks[] | select(.block_id == $b) | .window_id' <<<"$blocks_json")
blocks=$(jq -r --arg w "$window" '.blocks[] | select(.window_id == $w) | .block_id' <<<"$blocks_json")

# A launch that failed before Claude made a worktree leaves its tab open on the
# error, with no process to read a cwd from. Rex does not report a pane's
# command, so the test is that no program is left running in the tab.
dead_launch() {
    [[ -n "$blocks" ]] || return 1
    for b in $blocks; do
        rex block call -s "$session" -b "$b" process | jq -e '.last_exit != null' >/dev/null || return 1
    done
}

if [[ -n "$worktree" ]]; then
    [[ -n "$(git -C "$worktree" status --porcelain)" ]] && refuse "Uncommitted changes in $worktree."
    repo=$(dirname "$(git -C "$worktree" rev-parse --path-format=absolute --git-common-dir)")
    default=$(git -C "$worktree" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)
    # Offline, the last fetched default branch stands in.
    [[ -n "$default" ]] && git -C "$worktree" fetch --quiet origin "${default#origin/}"
    base=$(git -C "$worktree" rev-parse --abbrev-ref '@{u}' 2>/dev/null) || base=$default
    # The local default branch, which may hold merges that are not pushed.
    main=${default#origin/}
    # A repo without origin/HEAD has no named default; the main checkout's branch stands in.
    [[ -n "$main" ]] || main=$(git -C "$repo" branch --show-current)
    if git -C "$worktree" rev-parse --verify --quiet "refs/heads/$main" >/dev/null; then
        targets="$default $main"
    else
        main=$base targets=$default
    fi
    [[ -n "$main" ]] || refuse "No default branch to compare the commits in $worktree against."
    unpushed=$(git -C "$worktree" rev-list --count HEAD --not ${base:+"$base"} ${default:+"$default"} "$main") \
        || refuse "Could not count the unmerged commits in $worktree."
    # A squash or rebase merge leaves the branch's changes on the default branch
    # but not its commits, so merging the branch in again changes nothing.
    merged=""
    for ref in $targets; do
        tree=$(git -C "$worktree" rev-parse --verify --quiet "$ref^{tree}") || continue
        [[ "$(git -C "$worktree" merge-tree --write-tree "$ref" HEAD 2>/dev/null)" == "$tree" ]] && merged=$ref && break
    done
    if [[ -z "$merged" && -n "$vouched" ]] \
        && [[ "$(git -C "$worktree" rev-parse --verify --quiet "$vouched^{commit}")" == "$(git -C "$worktree" rev-parse HEAD)" ]]; then
        merged="$main, as the caller vouches"
    fi
    (( unpushed > 0 )) && [[ -z "$merged" ]] && refuse "$unpushed commits in $worktree are not on ${base:+$base or }$main."
elif [[ ! -t 0 ]]; then
    dead_launch || refuse "${cwd:-$block} is not in an agent worktree."
else
    window=""
    blocks=$(jq -r '.blocks[].block_id' <<<"$blocks_json")
    for b in $blocks; do
        [[ "$(foreground "$b" name)" == "claude" ]] && refuse "Claude is running in this session; quit it first."
    done
fi

nvims=()
for b in $blocks; do
    [[ "$(foreground "$b" name)" == "nvim" ]] && nvims+=("$b")
done

tmpfile=$(mktemp)
trap 'rm -f "$tmpfile"' EXIT

# Have each nvim write out its count of modified buffers, and abort if any has one.
for b in "${nvims[@]}"; do
    # Clear the previous pane's count so it cannot be read as this pane's
    : > "$tmpfile"
    # Escape first so the command line is reached from normal mode.
    rex send-key -s "$session" -b "$b" esc
    rex send -s "$session" -b "$b" ":call writefile([len(filter(getbufinfo(), 'v:val.changed'))], '$tmpfile')"
    rex send-key -s "$session" -b "$b" enter
    for _ in {1..20}; do
        [[ -s "$tmpfile" ]] && break
        sleep 0.1
    done
    # An empty file is an nvim that has not answered, not one with nothing unsaved.
    [[ -s "$tmpfile" ]] || refuse "nvim did not report its unsaved buffers."
    (( $(<"$tmpfile") > 0 )) && refuse "nvim has unsaved changes."
done

for b in "${nvims[@]}"; do
    rex send -s "$session" -b "$b" ":qa"
    rex send-key -s "$session" -b "$b" enter
done

# This script runs in a floating pane inside what it closes, so closing is last.
if [[ -n "$worktree" ]]; then
    # Claude Code locks the worktree while it runs; the checks above stand in for the lock.
    branch=$(git -C "$worktree" branch --show-current)
    git -C "$worktree" worktree unlock "$worktree"
    git -C "$worktree" worktree remove "$worktree" || refuse "Could not remove $worktree."
    if [[ -n "$branch" ]] && git -C "$repo" merge-base --is-ancestor "$branch" "$main"; then
        git -C "$repo" branch -d "$branch"
    elif [[ -n "$branch" && -n "$merged" ]]; then
        echo "Deleting $branch, which git does not count as merged: its changes are on $merged."
        git -C "$repo" branch -D "$branch"
    fi
fi
if [[ -n "$window" ]]; then
    rex window close -s "$session" "$window"
else
    rex kill "$session"
fi
