local util = require("util")

-- The mise shim runs glab only in a project that pins it.
local glab = "/opt/homebrew/bin/glab"
local cache = util.state_dir .. "/review-requests.json"
local stamp = util.state_dir .. "/review-requests.stamp"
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
        updatedAt
        reference(full: true)
        author { username }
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

local function age_text(age)
  if age < 60 then return age .. "s ago" end
  if age < 3600 then return math.floor(age / 60) .. "m ago" end
  return math.floor(age / 3600) .. "h ago"
end

local refresh_id = "\0refresh"

rex.action{
  name = "gitlab_review_requests",
  title = "GitLab: Merge Requests Awaiting My Review…",
  description = "Pick an open merge request that requests your review and open it in the browser.",
  keywords = "mr merge request review reviewer gitlab",
  args = { include_drafts = "boolean?" },
  run = function(ctx, args)
    local user, age = load()
    if user == nil then
      refresh()
      user, age = load()
    elseif age > stale_after then
      -- This run shows the cached list; the next one gets the fresh one.
      rex.exec.start(refresh_argv, { detach = true, stdout = false, stderr = false })
    end

    while true do
      local mrs = awaiting(user, args.include_drafts)
      -- With nobody at a picker, as from `rex do`, the list is the result.
      if ctx.origin ~= "key" and ctx.origin ~= "palette" then
        local list = {}
        for _, mr in ipairs(mrs) do
          table.insert(list, { reference = mr.reference, title = mr.title, url = mr.webUrl })
        end
        return list
      end

      local items = { { id = refresh_id, title = "Refresh", subtitle = "Fetched " .. age_text(age), icon = "clock" } }
      for _, mr in ipairs(mrs) do
        table.insert(items, {
          id = mr.webUrl,
          title = mr.title,
          subtitle = mr.reference .. " · @" .. mr.author.username,
          detail = mr.updatedAt:sub(1, 10),
          icon = "branch",
        })
      end
      local choice = rex.ui.pick{
        title = ("Awaiting my review (%d)"):format(#mrs),
        placeholder = "Filter merge requests",
        items = items,
      }
      if choice == nil then return end
      if choice ~= refresh_id then
        rex.exec{ "/usr/bin/open", choice }
        return
      end
      -- A picker cannot change while it is open, so the next loop shows a new one.
      refresh()
      user, age = load()
    end
  end,
}
