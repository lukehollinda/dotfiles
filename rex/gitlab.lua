local util = require("util")

-- The mise shim runs glab only in a project that pins it.
local glab = "/opt/homebrew/bin/glab"
local cache = util.state_dir .. "/gitlab-review-requests.json"
local stamp = util.state_dir .. "/gitlab-review-requests.stamp"
local stale_after = 60
rex.exec{ "/bin/mkdir", "-p", util.state_dir }

-- GraphQL, because the REST merge request list has no reviewer's review state.
local query = [[
query {
  currentUser {
    username
    reviewRequestedMergeRequests(state: opened, first: 100, sort: UPDATED_DESC) {
      nodes {
        title
        draft
        webUrl
        reference(full: true)
        description
        updatedAt
        author { username }
        diffStatsSummary { additions deletions fileCount }
        headPipeline { status }
        labels { nodes { title } }
        reviewers { nodes { username mergeRequestInteraction { reviewState } } }
      }
    }
  }
}
]]

-- Any other state (APPROVED, REQUESTED_CHANGES, REVIEWED) means I have reviewed it.
local awaiting_states = { UNREVIEWED = true, REVIEW_STARTED = true }

-- A failed fetch, or an error response, leaves the last good list in place.
local refresh_sh = [[
tmp="$2.$$"
{ "$1" api graphql -f query="$4" >"$tmp" && grep -q '"nodes"' "$tmp" && mv "$tmp" "$2" && date +%s >"$3"; } ||
  { rm -f "$tmp"; exit 1; }
]]
local refresh_argv = { "/bin/sh", "-c", refresh_sh, "sh", glab, cache, stamp, query }

local function refresh()
  local result, err = rex.exec(refresh_argv, { timeout = 30 })
  if result == nil then error(err, 0) end
  if not result.ok then error("could not fetch review requests: " .. result.stderr, 0) end
end

local function read(path)
  local file = io.open(path)
  if not file then return nil end
  local text = file:read("*a")
  file:close()
  return text
end

-- The cached currentUser, or nil, and the cache's age in seconds.
local function load()
  local text = read(cache)
  return text and rex.json.decode(text).data.currentUser, os.time() - (tonumber(read(stamp)) or 0)
end

local function awaiting(user, include_drafts)
  local mrs = {}
  for _, mr in ipairs(user.reviewRequestedMergeRequests.nodes) do
    local state
    for _, reviewer in ipairs(mr.reviewers.nodes) do
      if reviewer.username == user.username then
        state = (reviewer.mergeRequestInteraction or {}).reviewState
      end
    end
    if (include_drafts or not mr.draft) and (state == nil or awaiting_states[state]) then
      table.insert(mrs, mr)
    end
  end
  return mrs
end

rex.action{
  name = "gitlab_review_requests",
  title = "GitLab: Merge Requests Awaiting My Review…",
  description = "Pick an open merge request that requests your review and open it in the browser. From `rex do`, return the list.",
  keywords = "mr merge request review reviewer gitlab",
  args = { include_drafts = "boolean?", refresh = "boolean?" },
  run = function(ctx, args)
    -- rex-review-requests.bash calls back through `rex do` for the list.
    if ctx.origin == "key" or ctx.origin == "palette" then
      util.float{ util.scripts .. "rex-review-requests.bash" }
      return
    end

    local user, age = load()
    if user == nil or args.refresh then
      refresh()
      user = load()
    elseif age > stale_after then
      -- This run returns the cached list; the next one gets the fresh one.
      rex.exec.start(refresh_argv, { detach = true, stdout = false, stderr = false })
    end

    local list = {}
    for _, mr in ipairs(awaiting(user, args.include_drafts)) do
      local labels = {}
      for _, label in ipairs(mr.labels.nodes) do table.insert(labels, label.title) end
      table.insert(list, {
        reference = mr.reference,
        title = mr.title,
        url = mr.webUrl,
        author = mr.author.username,
        updated_at = mr.updatedAt,
        additions = mr.diffStatsSummary.additions,
        deletions = mr.diffStatsSummary.deletions,
        files = mr.diffStatsSummary.fileCount,
        pipeline = (mr.headPipeline or {}).status,
        labels = table.concat(labels, ", "),
        description = mr.description,
      })
    end
    return list
  end,
}
