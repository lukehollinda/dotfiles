#!/usr/bin/env bash
# Start Claude in a new worktree of the repo a directory belongs to. Claude Code
# creates the worktree under <repo>/.claude/worktrees/ from the base the repo's
# worktree.baseRef setting selects (origin's default branch unless the repo sets
# head), and refuses to unless the repo is trusted. The agent names its Rex tab
# for the session's topic, and renames the worktree's placeholder branch when it
# has a change to commit.
#
# The agent starts in Unsupervised mode, so it can commit on its own branch in
# its own worktree. /unsupervised is its first message, which loads the rules
# and sets the status line as it does when typed.
#   $1 = a directory in the project
#   $2 = the agent's first user message (optional)
#   $3 = the worktree's name (optional; Claude Code generates one without it)

common=$(git -C "$1" rev-parse --path-format=absolute --git-common-dir) || exit 1
repo=$(dirname "$common")
# Claude Code opens an existing worktree of the same name, which would put this
# agent in another agent's checkout.
if [ -n "$3" ] && [ -e "$repo/.claude/worktrees/$3" ]; then
  echo "rex-new-agent: worktree $3 already exists in $repo" >&2
  exit 1
fi
# A worktree based on the local HEAD gains nothing from a fetch.
[ "$(jq -r '.worktree.baseRef // empty' "$repo/.claude/settings.json" 2>/dev/null)" = head ] ||
  git -C "$repo" fetch --quiet origin

# Claude Code refuses a rex command whose arguments are computed at runtime, so
# the agent is handed the rename command with this pane's ids written out.
window=$(rex block inspect "$REX_BLOCK" -s "$REX_SESSION" --json | jq -r '.block.window_id // empty')
if [ -z "$window" ]; then
  tab=
elif [ -n "$3" ]; then
  tab="
Tab: the tab is named \"$3\". Keep that name unless the focus of the session
shifts; then rename the tab with a short lowercase hyphenated label for the new
focus. The tab keeps this topic name and does not follow the branch name.
rex window rename -s $REX_SESSION $window <label>
"
else
  tab="
Tab: the tab is labelled \"agent\". After the first instruction you receive,
name the tab with a short lowercase hyphenated label for what the session is
about, whether or not there is a concrete task. Update the label if the focus
of the session shifts. The tab keeps this topic name and does not follow the
branch name. A bare /unsupervised is not an instruction: until one arrives the
tab stays \"agent\".
rex window rename -s $REX_SESSION $window <label>
"
fi

read -r -d '' prompt <<EOF
This session runs in a git worktree that Claude Code created for it, on a
placeholder branch named worktree-<name>, in its own Rex tab. The tab and the
branch are named separately.
$tab
Branch: renaming the placeholder branch is approved. Rename it to
lh-<description> with \`git branch -m\` only when there is a concrete change to
commit.

The launcher that started this session runs /unsupervised as its first message,
on the user's standing instruction. Any text after the command in that message
is the user's task: after the confirmation line, carry it out.
EOF

# The model is pinned by full name: the account default costs too much for
# launched agents, and an alias would move when a new model ships.
# exec keeps claude the pane's foreground process, which rex-close.bash reads.
cd "$repo" && exec claude --model claude-opus-5-5 --worktree ${3:+"$3"} --append-system-prompt "$prompt" -- "/unsupervised${2:+ $2}"
