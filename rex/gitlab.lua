local util = require("util")

-- The mise shim runs glab only in a project that pins it.
local glab = "/opt/homebrew/bin/glab"
local stale_after = 60
rex.exec{ "/bin/mkdir", "-p", util.state_dir }

local mr_fields = [[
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
]]

-- A failed fetch, or an error response, leaves the last good list in place.
local refresh_sh = [[
tmp="$2.$$"
{ "$1" api graphql -f query="$4" >"$tmp" && grep -q '"nodes"' "$tmp" && mv "$tmp" "$2" && date +%s >"$3"; } ||
  { rm -f "$tmp"; exit 1; }
]]

local function read(path)
  local file = io.open(path)
  if not file then return nil end
  local text = file:read("*a")
  file:close()
  return text
end

-- Defines an action that lists the open merge requests in a currentUser
-- connection, from its own cache, and floats rex-gitlab-mrs.bash to pick one.
-- spec.keep(user, mr, args), when given, filters the list.
local function mr_picker(spec)
  local cache = util.state_dir .. "/gitlab-" .. spec.cache .. ".json"
  local stamp = util.state_dir .. "/gitlab-" .. spec.cache .. ".stamp"
  local query = ("query { currentUser { username %s(state: opened, first: 100, sort: UPDATED_DESC) { nodes { %s %s } } } }")
    :format(spec.connection, mr_fields, spec.extra_fields or "")
  local refresh_argv = { "/bin/sh", "-c", refresh_sh, "sh", glab, cache, stamp, query }

  local function refresh()
    local result, err = rex.exec(refresh_argv, { timeout = 30 })
    if result == nil then error(err, 0) end
    if not result.ok then error("could not fetch merge requests: " .. result.stderr, 0) end
  end

  -- The cached currentUser, or nil, and the cache's age in seconds.
  local function load()
    local text = read(cache)
    return text and rex.json.decode(text).data.currentUser, os.time() - (tonumber(read(stamp)) or 0)
  end

  local args = { refresh = "boolean?" }
  for name, type in pairs(spec.args or {}) do args[name] = type end

  rex.action{
    name = spec.name,
    title = spec.title,
    description = spec.description .. " From `rex do`, return the list.",
    keywords = spec.keywords,
    args = args,
    run = function(ctx, args)
      -- rex-gitlab-mrs.bash calls back through `rex do` for the list.
      if ctx.origin == "key" or ctx.origin == "palette" then
        util.float{ util.scripts .. "rex-gitlab-mrs.bash", spec.name }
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
      for _, mr in ipairs(user[spec.connection].nodes) do
        if not spec.keep or spec.keep(user, mr, args) then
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
      end
      return list
    end,
  }
end

-- Any other state (APPROVED, REQUESTED_CHANGES, REVIEWED) means I have reviewed it.
local awaiting_states = { UNREVIEWED = true, REVIEW_STARTED = true }

mr_picker{
  name = "gitlab_review_requests",
  title = "GitLab: Merge Requests Awaiting My Review…",
  description = "Pick an open merge request that requests your review and open it in the browser.",
  keywords = "mr merge request review reviewer gitlab",
  cache = "review-requests",
  connection = "reviewRequestedMergeRequests",
  -- GraphQL, because the REST merge request list has no reviewer's review state.
  extra_fields = "reviewers { nodes { username mergeRequestInteraction { reviewState } } }",
  args = { include_drafts = "boolean?" },
  keep = function(user, mr, args)
    local state
    for _, reviewer in ipairs(mr.reviewers.nodes) do
      if reviewer.username == user.username then
        state = (reviewer.mergeRequestInteraction or {}).reviewState
      end
    end
    return (args.include_drafts or not mr.draft) and (state == nil or awaiting_states[state])
  end,
}

mr_picker{
  name = "gitlab_my_merge_requests",
  title = "GitLab: My Open Merge Requests…",
  description = "Pick one of your open merge requests and open it in the browser.",
  keywords = "mr merge request mine authored gitlab",
  cache = "authored-merge-requests",
  connection = "authoredMergeRequests",
}
