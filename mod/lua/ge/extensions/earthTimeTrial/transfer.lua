-- transfer: routes as JSON to share, out of Edit Route's Export and into
-- Create Route's Import. Pure Lua: the app turns the JSON into a table (and
-- back), so this works on tables.
--
-- An exported route is its route file's content (routeStore, section 5.3 of
-- the design), less what belongs to this game only (its id, lastDriven), and
-- with its route map (trace), and the barriers planned along it, only if
-- asked for.
--
-- An imported route must have that shape exactly: anything unknown or out of
-- range is an error, naming what and where ("Checkpoint 2: lat must be a
-- number from -90 to 90"). It's checked as it would be saved, then gets a new
-- id; its estimatedDistance is worked out again (the map's length, or the
-- straight lines between its checkpoints), not taken on trust.

local barriersMod = require('earthTimeTrial/barriers')
local recorderMod = require('earthTimeTrial/recorder')
local routeStore = require('earthTimeTrial/routeStore')

local M = {}

M.FORMAT = 1
M.NAME_MAX = 80        -- characters
M.ALT_MAX = 9000       -- m either way
M.TRACE_POINTS_MAX = 20000
M.HEIGHTS_MAX = 1000
M.SETS_MAX = 2000
M.SET_COUNT_MAX = 20   -- barriers in one set
M.SET_CURVE_MAX = 90   -- degrees each barrier of a bent set may turn from the one before, at most

-- The keys each part may have (true: required).
local ROUTE_KEYS = { format = true, name = true, type = true, checkpoints = true, cpType = false,
                     createdAt = false, createdWith = false, estimatedDistance = false, trace = false,
                     barriers = false,
                     id = false, lastDriven = false }   -- (a route file pasted as it is: these are dropped)
local CHECKPOINT_KEYS = { lat = true, lon = true, alt = false, heading = false, width = false, needsAlt = false }
local TRACE_KEYS = { length = true, points = true, heights = true, checkpoints = true, climb = true, minAlt = true,
                     maxAlt = true, descent = false, recordedAt = false }
local BARRIERS_KEYS = { planner = true, build = false, madeAt = false, sets = true }
local SET_KEYS = { cp = true, type = true, lat = true, lon = true, alt = true, heading = true, count = true,
                   curve = false }
local CREATED_WITH_KEYS = { mod = false, game = false, earth = false }

local function isNumber(v) return type(v) == 'number' and v == v and v ~= math.huge and v ~= -math.huge end

-- A list: a table of n entries at 1..n and nothing else (an empty table is
-- an empty list: JSON's [] and {} both arrive as one).
local function isList(t)
  if type(t) ~= 'table' then return false end
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n == #t
end

-- The first key of t not in allowed (sorted, so the message doesn't vary), or
-- the first required key missing.
local function checkKeys(t, allowed, where)
  local unknown = {}
  for k in pairs(t) do if allowed[k] == nil then unknown[#unknown + 1] = tostring(k) end end
  table.sort(unknown)
  if unknown[1] then return where .. 'unknown field "' .. unknown[1] .. '"' end
  local missing = {}
  for k, req in pairs(allowed) do if req and t[k] == nil then missing[#missing + 1] = k end end
  table.sort(missing)
  if missing[1] then return where .. 'missing "' .. missing[1] .. '"' end
end

local function copy(v)
  if type(v) ~= 'table' then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = copy(x) end
  return out
end

-- The route as JSON to export (a table for the app to encode). withMap: its
-- route map too, if it has one.
function M.toExport(route, withMap)
  local cps = {}
  for i, c in ipairs(route.checkpoints) do
    cps[i] = { lat = c.lat, lon = c.lon, alt = c.alt, heading = c.heading, width = c.width,
               needsAlt = c.needsAlt or nil }
  end
  return {
    format = M.FORMAT,
    name = route.name,
    type = route.type,
    cpType = route.cpType or routeStore.DEFAULT_CP_TYPE,
    createdAt = route.createdAt,
    createdWith = copy(route.createdWith),
    estimatedDistance = route.estimatedDistance,
    checkpoints = cps,
    trace = (withMap and type(route.trace) == 'table') and copy(route.trace) or nil,
    barriers = (withMap and type(route.trace) == 'table' and type(route.barriers) == 'table')
      and copy(route.barriers) or nil,
  }
end

local function checkCheckpoint(c, i)
  local where = (i == 1 and 'The start' or ('Checkpoint ' .. (i - 1))) .. ': '
  if type(c) ~= 'table' or isList(c) and next(c) ~= nil then return nil, where .. 'must be an object' end
  local err = checkKeys(c, CHECKPOINT_KEYS, where)
  if err then return nil, err end
  if not isNumber(c.lat) or c.lat < -90 or c.lat > 90 then return nil, where .. 'lat must be a number from -90 to 90' end
  if not isNumber(c.lon) or c.lon < -180 or c.lon > 180 then return nil, where .. 'lon must be a number from -180 to 180' end
  if c.needsAlt ~= nil and c.needsAlt ~= true then return nil, where .. 'needsAlt can only be true' end
  if c.alt ~= nil then
    if c.needsAlt then return nil, where .. 'has an alt and needsAlt' end
    if not isNumber(c.alt) or math.abs(c.alt) > M.ALT_MAX then
      return nil, where .. 'alt must be a number from ' .. -M.ALT_MAX .. ' to ' .. M.ALT_MAX
    end
  elseif not c.needsAlt then
    return nil, where .. 'needs an alt, or needsAlt'
  end
  if c.heading ~= nil and not isNumber(c.heading) then return nil, where .. 'heading must be a number' end
  if c.width ~= nil and (not isNumber(c.width) or c.width < recorderMod.MIN_WIDTH or c.width > recorderMod.MAX_WIDTH) then
    return nil, string.format('%swidth must be a number from %d to %d', where, recorderMod.MIN_WIDTH, recorderMod.MAX_WIDTH)
  end
  return {
    lat = c.lat, lon = c.lon, alt = c.alt, needsAlt = c.needsAlt or nil,
    heading = (c.heading or 0) % 360,
    width = c.width or recorderMod.DEFAULT_WIDTH,
  }
end

-- A route map: its shape and figures. between: how many checkpoints lie
-- between its start and end.
local function checkTrace(t, between)
  local where = 'Route map: '
  if type(t) ~= 'table' or isList(t) and next(t) ~= nil then return nil, where .. 'must be an object' end
  local err = checkKeys(t, TRACE_KEYS, where)
  if err then return nil, err end
  if not isNumber(t.length) or t.length <= 0 then return nil, where .. 'length must be a number above 0' end
  for _, k in ipairs({ 'climb', 'descent' }) do
    if t[k] ~= nil and (not isNumber(t[k]) or t[k] < 0) then return nil, where .. k .. ' must be a number, 0 or more' end
  end
  if not isNumber(t.minAlt) or not isNumber(t.maxAlt) or t.minAlt > t.maxAlt then
    return nil, where .. 'minAlt and maxAlt must be numbers, the lowest first'
  end
  if t.recordedAt ~= nil and type(t.recordedAt) ~= 'string' then return nil, where .. 'recordedAt must be text' end
  if not isList(t.points) or #t.points < 2 or #t.points > M.TRACE_POINTS_MAX then
    return nil, where .. 'points must be a list of 2 to ' .. M.TRACE_POINTS_MAX .. ' [lat, lon]'
  end
  for i, p in ipairs(t.points) do
    if not isList(p) or #p ~= 2 or not isNumber(p[1]) or not isNumber(p[2])
        or p[1] < -90 or p[1] > 90 or p[2] < -180 or p[2] > 180 then
      return nil, where .. 'point ' .. i .. ' must be [lat, lon]'
    end
  end
  if not isList(t.heights) or #t.heights < 2 or #t.heights > M.HEIGHTS_MAX then
    return nil, where .. 'heights must be a list of 2 to ' .. M.HEIGHTS_MAX .. ' numbers'
  end
  for i, h in ipairs(t.heights) do
    if not isNumber(h) then return nil, where .. 'height ' .. i .. ' must be a number' end
  end
  if not isList(t.checkpoints) or #t.checkpoints > between then
    return nil, where .. 'checkpoints must be a list of at most ' .. between .. ' fractions'
  end
  for i, f in ipairs(t.checkpoints) do
    if not isNumber(f) or f < 0 or f > 1 then return nil, where .. 'checkpoint ' .. i .. ' must be a fraction from 0 to 1' end
  end
  return copy(t)
end

-- The barriers planned along a route map: their sets. cps: how many
-- checkpoints the route has (a set's cp is one of them).
local function checkBarriers(b, cps)
  local where = 'Barriers: '
  if type(b) ~= 'table' or isList(b) and next(b) ~= nil then return nil, where .. 'must be an object' end
  local err = checkKeys(b, BARRIERS_KEYS, where)
  if err then return nil, err end
  if not isNumber(b.planner) or b.planner < 1 or b.planner % 1 ~= 0 then
    return nil, where .. 'planner must be a whole number from 1'
  end
  if b.madeAt ~= nil and type(b.madeAt) ~= 'string' then return nil, where .. 'madeAt must be text' end
  if b.build ~= nil and type(b.build) ~= 'string' then return nil, where .. 'build must be text' end
  if not isList(b.sets) or #b.sets > M.SETS_MAX then
    return nil, where .. 'sets must be a list of at most ' .. M.SETS_MAX
  end
  for i, st in ipairs(b.sets) do
    local at = where .. 'set ' .. i .. ': '
    if type(st) ~= 'table' or isList(st) and next(st) ~= nil then return nil, at .. 'must be an object' end
    err = checkKeys(st, SET_KEYS, at)
    if err then return nil, err end
    if not isNumber(st.cp) or st.cp % 1 ~= 0 or st.cp < 1 or st.cp > cps then
      return nil, at .. 'cp must be a checkpoint, 1 to ' .. cps
    end
    if not barriersMod.ROW_TYPES[st.type] then return nil, at .. 'unknown type ' .. tostring(st.type) end
    if not isNumber(st.lat) or st.lat < -90 or st.lat > 90 then return nil, at .. 'lat must be a number from -90 to 90' end
    if not isNumber(st.lon) or st.lon < -180 or st.lon > 180 then return nil, at .. 'lon must be a number from -180 to 180' end
    if not isNumber(st.alt) or math.abs(st.alt) > M.ALT_MAX then
      return nil, at .. 'alt must be a number from ' .. -M.ALT_MAX .. ' to ' .. M.ALT_MAX
    end
    if not isNumber(st.heading) then return nil, at .. 'heading must be a number' end
    if not isNumber(st.count) or st.count % 1 ~= 0 or st.count < 1 or st.count > M.SET_COUNT_MAX then
      return nil, at .. 'count must be a whole number from 1 to ' .. M.SET_COUNT_MAX
    end
    if st.curve ~= nil and (not isNumber(st.curve) or math.abs(st.curve) > M.SET_CURVE_MAX) then
      return nil, at .. 'curve must be a number from ' .. -M.SET_CURVE_MAX .. ' to ' .. M.SET_CURVE_MAX
    end
  end
  local out = copy(b)
  for _, st in ipairs(out.sets) do st.heading = st.heading % 360 end
  return out
end

-- Check an imported route (the table the app made of its JSON). Returns the
-- route to save (no id yet), or nil and the first thing wrong with it.
function M.validate(data)
  if type(data) ~= 'table' or isList(data) and next(data) ~= nil then return nil, 'Not a route: expected a JSON object' end
  local err = checkKeys(data, ROUTE_KEYS, '')
  if err then return nil, err:sub(1, 1):upper() .. err:sub(2) end
  if data.format ~= M.FORMAT then return nil, 'Unknown format ' .. tostring(data.format) .. ' (expected ' .. M.FORMAT .. ')' end
  if type(data.name) ~= 'string' then return nil, 'name must be text' end
  local name = data.name:gsub('^%s+', ''):gsub('%s+$', '')
  if name == '' or #name > M.NAME_MAX then return nil, 'name must be 1 to ' .. M.NAME_MAX .. ' characters' end
  if data.type ~= 'sprint' and data.type ~= 'circuit' then return nil, 'type must be "sprint" or "circuit"' end
  local circuit = data.type == 'circuit'
  -- the kind of checkpoint: 1 if missing (exports from before it)
  local cpType = data.cpType == nil and routeStore.DEFAULT_CP_TYPE or data.cpType
  if not routeStore.CP_TYPES[cpType] then
    local known = {}
    for k in pairs(routeStore.CP_TYPES) do known[#known + 1] = tostring(k) end
    table.sort(known)
    return nil, 'cpType must be ' .. table.concat(known, ' or ')
  end
  if not isList(data.checkpoints) or #data.checkpoints < 2 then return nil, 'checkpoints must be a list of 2 or more' end
  if circuit and #data.checkpoints < recorderMod.CIRCUIT_MIN then
    return nil, 'A circuit needs at least ' .. recorderMod.CIRCUIT_MIN .. ' checkpoints'
  end
  if data.createdAt ~= nil and type(data.createdAt) ~= 'string' then return nil, 'createdAt must be text' end
  if data.createdWith ~= nil then
    if type(data.createdWith) ~= 'table' or isList(data.createdWith) and next(data.createdWith) ~= nil then
      return nil, 'createdWith must be an object'
    end
    err = checkKeys(data.createdWith, CREATED_WITH_KEYS, 'createdWith: ')
    if err then return nil, err end
    for k, v in pairs(data.createdWith) do
      if type(v) ~= 'string' then return nil, 'createdWith: ' .. k .. ' must be text' end
    end
  end
  if data.estimatedDistance ~= nil and (not isNumber(data.estimatedDistance) or data.estimatedDistance < 0) then
    return nil, 'estimatedDistance must be a number, 0 or more'
  end
  if data.id ~= nil and type(data.id) ~= 'string' then return nil, 'id must be text' end
  if data.lastDriven ~= nil and type(data.lastDriven) ~= 'string' then return nil, 'lastDriven must be text' end

  local cps = {}
  for i, c in ipairs(data.checkpoints) do
    local g, cerr = checkCheckpoint(c, i)
    if not g then return nil, cerr end
    cps[i] = g
  end
  local trace
  if data.trace ~= nil then
    trace, err = checkTrace(data.trace, circuit and #cps - 1 or #cps - 2)
    if not trace then return nil, err end
  end
  local planned
  if data.barriers ~= nil then
    if not trace then return nil, 'Barriers: only with a route map' end
    planned, err = checkBarriers(data.barriers, #cps)
    if not planned then return nil, err end
  end

  -- how long it is: the map's length, or the straight lines between its checkpoints
  local estimate
  if trace then
    estimate = trace.length
  else
    local r = recorderMod.new()
    r.checkpoints = cps
    estimate = r:estimatedDistance(circuit)
  end
  return {
    format = M.FORMAT,
    name = name,
    type = data.type,
    cpType = cpType,
    createdAt = data.createdAt,
    createdWith = copy(data.createdWith),
    estimatedDistance = math.floor(estimate + 0.5),
    checkpoints = cps,
    trace = trace,
    barriers = planned,
  }
end

return M
