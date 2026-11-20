-- session: the run state machine and timing. Pure Lua, no game APIs: the
-- coordinate conversions come in through a `geo`-shaped adapter, so tests can
-- pass a flat fake.
--
--            load route
--   IDLE ───────────────▶ APPROACH ──(Start pressed: in start cylinder, slow)──▶ STAGED
--                            ▲                                                   │ │
--                            └──(left it early)──────────────────────────────────┘ │ countdown done
--                                                                                  ▼
--   IDLE ◀──(close)──── FINISHED ◀──────(last checkpoint)────────────────────── RUNNING
--                                                                                  │
--   APPROACH ◀──(after a moment)── CANCELLED ◀──(reset, teleport, switch, abort)
--
-- Nothing starts on its own: the player presses Start (`start()`), which only
-- works while the car is stopped inside the start cylinder (`canStart`, so
-- the UI can enable the button). After a cancel, false start or restart the
-- player presses Start again.
--
-- Feed it one `update` per frame with the car's position and the simulation
-- time step. Read what happened from `popEvents()` and `snapshot()`.

local checkpointDetector = require('earthTimeTrial/checkpointDetector')

local M = {}

local S = {
  IDLE = 'idle',
  APPROACH = 'approach',
  STAGED = 'staged',
  RUNNING = 'running',
  FINISHED = 'finished',
  CANCELLED = 'cancelled',
}
M.states = S

M.defaults = {
  countdown = 3,     -- s; 0 starts the clock as soon as the car is staged
  stageSpeed = 1.0,  -- m/s, below this the car counts as stopped
  cancelHold = 2.5,  -- s (real time) to show why a run was cancelled
  jumpMin = 50,      -- m, backstop: a bigger jump in one frame cancels
}

local Session = {}
Session.__index = Session

local function copy(p) return { x = p.x, y = p.y, z = p.z } end

-- The order checkpoints are passed in after GO, as 1-based checkpoint indices.
-- Sprint: 2..N. Circuit: (2..N, 1) once per lap.
function M.sequence(route)
  local n = #route.checkpoints
  local seq = {}
  local laps = (route.type == 'circuit') and math.max(1, route.laps or 1) or 1
  for _ = 1, laps do
    for i = 2, n do seq[#seq + 1] = i end
    if route.type == 'circuit' then seq[#seq + 1] = 1 end
  end
  return seq
end

-- route: a route table (see routeStore). geo: the geo adapter, or a fake with
-- toGame, toGeo, originEpoch, ready, rebasing.
-- opts: overrides for M.defaults, plus `best` (a times entry with `splits`)
-- to compute deltas against.
function M.new(route, geo, opts)
  local self = setmetatable({}, Session)
  self.route = route
  self.geo = geo
  self.opts = {}
  for k, v in pairs(M.defaults) do self.opts[k] = v end
  for k, v in pairs(opts or {}) do self.opts[k] = v end
  self.best = self.opts.best
  self.seq = M.sequence(route)
  self.perLap = (route.type == 'circuit') and #route.checkpoints or #self.seq
  self.events = {}
  self.cache, self.cacheEpoch = {}, nil
  self:_toApproach()
  return self
end

function Session:_emit(name, data)
  data = data or {}
  data.event = name
  self.events[#self.events + 1] = data
end

function Session:popEvents()
  local e = self.events
  self.events = {}
  return e
end

function Session:_resetRun()
  self.clock = 0
  self.step = 1
  self.splits = {}
  self.lastSplit, self.lastDelta = nil, nil
  self.countdownLeft = nil
  self.result = nil
  self.cancelReason = nil
  self.canStart = false
end

function Session:_toApproach()
  self:_resetRun()
  self.state = S.APPROACH
  self.p0, self.p0Geo, self.p0Time = nil, nil, nil
end

-- Game-space frame of checkpoint i ({pos, width, heightTol, needsAlt}), cached per
-- origin epoch. nil while the world isn't there.
function Session:checkpointFrame(i)
  local epoch = self.geo.originEpoch()
  if epoch ~= self.cacheEpoch then
    self.cache, self.cacheEpoch = {}, epoch
  end
  local f = self.cache[i]
  if f then return f end
  local g = self.route.checkpoints[i]
  if not g then return nil end
  local pos = self.geo.toGame(g.lat, g.lon, g.alt or 0)
  if not pos then return nil end
  f = {
    pos = pos,
    width = g.width or checkpointDetector.DEFAULT_WIDTH,
    -- a checkpoint still waiting for its altitude matches any height
    heightTol = g.needsAlt and math.huge or nil,
    needsAlt = g.needsAlt or nil,
  }
  self.cache[i] = f
  return f
end

-- Forget cached game positions (a checkpoint's altitude was filled in, say).
function Session:invalidate() self.cache = {} end

-- Index of the next checkpoint the car must pass (APPROACH/STAGED: the start).
function Session:nextCheckpointIndex()
  if self.state == S.RUNNING then return self.seq[self.step] end
  if self.state == S.APPROACH or self.state == S.STAGED then return 1 end
end

-- The next `n` checkpoint indices ahead, for drawing.
function Session:upcoming(n)
  local out = {}
  if self.state == S.APPROACH or self.state == S.STAGED then
    out[1] = 1
    if n > 1 and self.seq[1] then out[2] = self.seq[1] end
  elseif self.state == S.RUNNING then
    for k = self.step, math.min(#self.seq, self.step + n - 1) do out[#out + 1] = self.seq[k] end
  end
  return out
end

function Session:lap()
  if self.route.type ~= 'circuit' then return 1 end
  local done = math.min(self.step - 1, #self.seq - 1)
  return math.floor(done / self.perLap) + 1
end

-- input: { pos = {x,y,z}, speed = m/s, dt = sim step s, dtReal = real step s,
--          shape = the car's footprint (checkpointDetector.crossing), or nil }
function Session:update(input)
  local st = self.state
  if st == S.IDLE or st == S.FINISHED then return end

  if st == S.CANCELLED then
    self.cancelHold = self.cancelHold - (input.dtReal or input.dt or 0)
    if self.cancelHold <= 0 then self:_toApproach() end
    return
  end

  local speed, dt = input.speed or 0, input.dt or 0

  -- The clock runs on through rebases and streaming hiccups; crossings are
  -- timed from the time of p0 (p0Time), so a skipped frame costs nothing.
  if st == S.RUNNING then self.clock = self.clock + dt end

  -- Between a rebase's two frames the car is in the new frame but the
  -- conversions are still in the old one: remember p0 in route coordinates
  -- now and bring it back in onRebased.
  if self.geo.rebasing() then
    self.canStart = false
    if self.p0 and not self.p0Geo then
      local lat, lon, alt = self.geo.toGeo(self.p0)
      if lat then self.p0Geo = { lat, lon, alt } end
    end
    return
  end
  if not self.geo.ready() then
    self.canStart = false
    -- While running, keep p0: the segment from it is tested once the world
    -- is back, so a checkpoint passed during a streaming hiccup still counts (the
    -- jump backstop catches a real teleport). Elsewhere just start afresh.
    if st ~= S.RUNNING then self.p0 = nil end
    return
  end

  local p1 = copy(input.pos)
  local p0, t0 = self.p0, self.p0Time
  self.p0, self.p0Time = p1, self.clock

  if st == S.APPROACH then
    local start = self:checkpointFrame(1)
    self.canStart = start ~= nil and speed < self.opts.stageSpeed
      and checkpointDetector.inside(start, p1)
    return
  end
  if not p0 then return end

  if st == S.STAGED or st == S.RUNNING then
    local span = (st == S.RUNNING and t0) and (self.clock - t0) or dt
    local limit = math.max(self.opts.jumpMin, speed * math.max(dt, span) * 3)
    if checkpointDetector.distance(p0, p1) > limit then
      self:cancel('jump')
      return
    end
  end

  if st == S.STAGED then
    local start = self:checkpointFrame(1)
    if not start or not checkpointDetector.inside(start, p1) then
      self.state = S.APPROACH
      self.countdownLeft = nil
      self:_emit('falseStart')
      return
    end
    self.countdownLeft = self.countdownLeft - dt
    if self.countdownLeft <= 0 then self:_go(-self.countdownLeft) end

  elseif st == S.RUNNING then
    local ci = self.seq[self.step]
    local checkpoint = self:checkpointFrame(ci)
    if checkpoint then
      -- any part of the car counts (the start, while staging, needs its centre)
      local f = checkpointDetector.crossing(checkpoint, p0, p1, input.shape)
      if f then
        t0 = t0 or (self.clock - dt)
        self:_passCheckpoint(t0 + f * (self.clock - t0))
      end
    end
  end
end

function Session:_go(leftover)
  self.state = S.RUNNING
  self.countdownLeft = nil
  self.clock = leftover or 0
  self.p0Time = self.clock
  self:_emit('go')
end

function Session:_passCheckpoint(t)
  local k = self.step
  self.splits[k] = t
  self.lastSplit = t
  local b = self.best and self.best.splits and self.best.splits[k]
  self.lastDelta = b and (t - b) or nil
  self.step = k + 1
  self:_emit('split', { index = k, time = t, delta = self.lastDelta, checkpoint = self.seq[k] })
  if self.step > #self.seq then self:_finish(t) end
end

function Session:_finish(total)
  self.clock = total
  self.state = S.FINISHED
  local lapTimes
  if self.route.type == 'circuit' then
    lapTimes = {}
    local prev = 0
    for k = self.perLap, #self.seq, self.perLap do
      lapTimes[#lapTimes + 1] = self.splits[k] - prev
      prev = self.splits[k]
    end
  end
  local splits = {}
  for k = 1, #self.splits do splits[k] = self.splits[k] end
  -- rows are frozen now: a new best replaces self.best straight after, and
  -- the finished display must still compare against the one it raced
  self.result = { total = total, splits = splits, lapTimes = lapTimes, rows = self:passedRows() }
  self:_emit('finished', { total = total })
end

-- Cancel a staged or running run. Reasons: 'reset', 'vehicle', 'teleport',
-- 'abort', 'jump'. Elsewhere it does nothing.
function Session:cancel(reason)
  if self.state ~= S.STAGED and self.state ~= S.RUNNING then return false end
  self.state = S.CANCELLED
  self.cancelReason = reason
  self.cancelHold = self.opts.cancelHold
  self.countdownLeft = nil
  self.p0, self.p0Geo = nil, nil
  self:_emit('cancelled', { reason = reason })
  return true
end

-- The Start button: begin the countdown. Only works while the car is
-- stopped inside the start cylinder (as of the last update). Returns ok.
function Session:start()
  if self.state ~= S.APPROACH or not self.canStart then return false end
  self.canStart = false
  self.state = S.STAGED
  self.countdownLeft = self.opts.countdown
  self:_emit('staged', { countdown = self.countdownLeft })
  if self.countdownLeft <= 0 then self:_go(0) end
  return true
end

-- Back to the start of the same route (restart key, result screen).
function Session:restart()
  self:_toApproach()
  self:_emit('restart')
end

-- onBeamNGEarthRebased. purpose 'rebase' = driving on: the run carries on.
function Session:onRebased(purpose)
  self.cache = {}
  if purpose == 'rebase' then
    if self.p0Geo then
      self.p0 = self.geo.toGame(self.p0Geo[1], self.p0Geo[2], self.p0Geo[3])
      self.p0Geo = nil
    end
  else
    self.p0, self.p0Geo = nil, nil
    self:cancel('teleport')
  end
end

function Session:onTeleported()
  self.p0, self.p0Geo = nil, nil
  self:cancel('teleport')
end

-- What the HUD shows as "Checkpoint n / N" (sprint) or "Sector n / N"
-- (circuit): the number of the checkpoint being driven towards. A sprint with
-- a start, one checkpoint and a finish shows 1/2 from GO, then 2/2 on the way
-- to the finish. A circuit numbers each lap's stretches, the run back to the
-- line being the last: start/finish, 1, 2 shows 1/3, 2/3, 3/3, then 1/3 again.
function Session:progress()
  local circuit = self.route.type == 'circuit'
  local total = circuit and self.perLap or #self.seq
  local done = math.min(self.step - 1, #self.seq)
  if self.state == S.FINISHED then return total, total end
  if circuit then return (done % self.perLap) + 1, total end
  return math.min(done + 1, total), total
end

-- One row per checkpoint passed so far, for the HUD's list:
-- { lap, n, total, time, delta }. n / total numbers it like progress().
-- Sprint: time is the split (since GO), delta against the best run's split
-- at the same checkpoint. Circuit: time is the sector's own time, delta
-- against the same sector on the previous lap (none on lap 1).
function Session:passedRows()
  local rows = {}
  local circuit = self.route.type == 'circuit'
  local total = circuit and self.perLap or #self.seq
  local best = self.best and self.best.splits
  for k = 1, #self.splits do
    local t = self.splits[k]
    local row = { lap = 1, n = k, total = total }
    if circuit then
      local function sector(i) return self.splits[i] - (self.splits[i - 1] or 0) end
      row.lap = math.floor((k - 1) / self.perLap) + 1
      row.n = (k - 1) % self.perLap + 1
      row.time = sector(k)
      if k > self.perLap then row.delta = row.time - sector(k - self.perLap) end
    else
      row.time = t
      if best and best[k] then row.delta = t - best[k] end
    end
    rows[k] = row
  end
  return rows
end

function Session:snapshot()
  local next, total = self:progress()
  return {
    state = self.state,
    time = self.clock,
    countdown = self.countdownLeft,
    canStart = self.canStart,
    step = self.step,
    steps = #self.seq,
    next = next,     -- the HUD's "Checkpoint/Sector next / total"
    total = total,
    rows = (self.state == S.FINISHED and self.result) and self.result.rows or self:passedRows(),
    lap = self:lap(),
    laps = (self.route.type == 'circuit') and (self.route.laps or 1) or 1,
    lastSplit = self.lastSplit,
    lastDelta = self.lastDelta,
    cancelReason = self.cancelReason,
    result = self.result,
  }
end

return M
