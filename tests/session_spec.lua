local sessionMod = require('earthTimeTrial/session')
-- most tests count down straight from Start; the pause before it has its own test
sessionMod.defaults.startDelay = 0
local fakeGeo = require('fakeGeo')

local DT = 1 / 60
local R = 8 / 2   -- checkpoint radius: a split is timed where the car enters it

-- Drive the car from world point a to b at `speed` m/s, one update per frame.
-- `hook(fake, frame)` may run before each frame (to start a rebase, say).
local function drive(s, fake, a, b, speed, hook)
  local dx, dy = b[1] - a[1], b[2] - a[2]
  local len = math.sqrt(dx * dx + dy * dy)
  local frames = math.ceil(len / (speed * DT))
  for i = 1, frames do
    if hook then hook(fake, i) end
    local t = math.min(1, i * speed * DT / len)
    s:update({ pos = fake.carPos(a[1] + dx * t, a[2] + dy * t, 0), speed = speed, dt = DT, dtReal = DT })
  end
end

-- Sit still at a world point for `seconds`.
local function wait(s, fake, at, seconds)
  for _ = 1, math.floor(seconds / DT + 0.5) do
    s:update({ pos = fake.carPos(at[1], at[2], 0), speed = 0, dt = DT, dtReal = DT })
  end
end

-- Stop in the start cylinder, press Start, then sit there for `seconds` in
-- all (so 3.5 with a 3 s countdown leaves the clock running 0.4 s or so).
local function begin(s, fake, seconds)
  wait(s, fake, { 0, 0 }, 0.1)
  assert.is_true(s:start())
  wait(s, fake, { 0, 0 }, seconds - 0.1)
end

local function events(s)
  local names = {}
  for _, e in ipairs(s:popEvents()) do names[#names + 1] = e.event end
  return table.concat(names, ',')
end

local fake, route, s

describe('sequence', function()
  it('runs a sprint through checkpoints 2..N', function()
    local r = { type = 'sprint', checkpoints = { {}, {}, {} } }
    assert.equal('2,3', table.concat(sessionMod.sequence(r), ','))
  end)
  it('runs a circuit lap as 2..N then 1, repeated until stopped', function()
    local r = { type = 'circuit', checkpoints = { {}, {}, {} } }
    assert.equal('2,3,1', table.concat(sessionMod.sequence(r), ','))
  end)
end)

describe('sprint', function()
  before_each(function()
    fake = fakeGeo.new(43.97, 7.39)
    -- straight road north: start at 0, checkpoint at 100 m, finish at 200 m
    route = fakeGeo.route(fake, { { 0, 0 }, { 0, 100 }, { 0, 200 } })
    s = sessionMod.new(route, fake, { countdown = 3 })
  end)

  it('waits for Start, counts down and times the run', function()
    wait(s, fake, { 0, 0 }, 0.5)
    assert.equal('approach', s.state)
    assert.is_true(s.canStart)
    assert.is_true(s:start())
    assert.equal('staged', s.state)
    wait(s, fake, { 0, 0 }, 3.1)
    assert.equal('running', s.state)
    s:popEvents()
    -- clock already shows the time since GO; start driving now
    local t0 = s.clock
    drive(s, fake, { 0, 0 }, { 0, 210 }, 20)
    assert.equal('finished', s.state)
    assert.equal('split,split,finished', events(s))
    -- the cylinders' edges at 100 - R and 200 - R m, at 20 m/s, interpolated inside the frame
    assert.near(t0 + (100 - R) / 20, s.result.splits[1], 1e-6)
    assert.near(t0 + (200 - R) / 20, s.result.total, 1e-6)
  end)

  it('never starts on its own', function()
    wait(s, fake, { 0, 0 }, 10)
    assert.equal('approach', s.state)
  end)

  it('only allows Start just inside the start cylinder', function()
    wait(s, fake, { 0, -(R + 0.2) }, 0.1)
    assert.is_false(s.canStart)
    assert.is_false(s:start())
    assert.equal('approach', s.state)
    wait(s, fake, { R - 0.2, 0 }, 0.1)
    assert.is_true(s.canStart)
    assert.is_true(s:start())
    assert.equal('staged', s.state)
  end)

  it('does not allow Start while moving', function()
    drive(s, fake, { 0, -2 }, { 0, 2 }, 10)
    assert.is_false(s.canStart)
    assert.is_false(s:start())
  end)

  it('does not allow Start before the world is ready', function()
    wait(s, fake, { 0, 0 }, 0.1)
    fake.isReady = false
    wait(s, fake, { 0, 0 }, 0.1)
    assert.is_false(s.canStart)
    assert.is_false(s:start())
  end)

  it('allows Start with the nose past the start line (the car is set down behind it)', function()
    -- a long car stopped near the front of the start: its nose is past the line
    local car = { dx = 0, dy = 0, fwd = { x = 0, y = 1 }, halfLength = 2.4, halfWidth = 0.9 }
    for _ = 1, 5 do s:update({ pos = fake.carPos(0, 2.5, 0), speed = 0, dt = DT, dtReal = DT, shape = car }) end
    assert.is_true(s.canStart)
    assert.is_true(s:start())
  end)

  it('makes checkpoint 1 the next one as soon as Start is pressed', function()
    wait(s, fake, { 0, 0 }, 0.1)
    assert.equal(1, s:nextCheckpointIndex())
    s:start()
    assert.equal('staged', s.state)
    assert.equal(2, s:nextCheckpointIndex())
    assert.equal('2,3', table.concat(s:upcoming(2), ','))
  end)

  it('counts down 3, 2, 1, then GO, one event per whole second', function()
    wait(s, fake, { 0, 0 }, 0.1)
    s:popEvents()
    assert.is_true(s:start())
    local counts = {}
    local function take()
      for _, e in ipairs(s:popEvents()) do
        if e.event == 'count' then counts[#counts + 1] = tostring(e.n)
        elseif e.event == 'go' then counts[#counts + 1] = 'go' end
      end
    end
    take()
    assert.equal('3', table.concat(counts, ','))   -- 3 as soon as Start is pressed
    for _ = 1, 4 / 0.25 do
      s:update({ pos = fake.carPos(0, 0), speed = 0, dt = 0.25, dtReal = 0.25 })
      take()
    end
    assert.equal('3,2,1,go', table.concat(counts, ','))
  end)

  it('pauses a second after Start before the countdown begins', function()
    s = sessionMod.new(route, fake, { countdown = 3, startDelay = 1 })
    wait(s, fake, { 0, 0 }, 0.1)
    s:popEvents()
    assert.is_true(s:start())
    assert.is_true(s:snapshot().ready)
    local log = {}
    local function take()
      for _, e in ipairs(s:popEvents()) do
        if e.event == 'count' then log[#log + 1] = tostring(e.n)
        elseif e.event == 'go' then log[#log + 1] = 'go' end
      end
    end
    take()
    assert.equal('', table.concat(log, ','))          -- nothing yet
    for _ = 1, 3 do s:update({ pos = fake.carPos(0, 0), speed = 0, dt = 0.25, dtReal = 0.25 }); take() end
    assert.equal('', table.concat(log, ','))          -- 0.75 s: still waiting
    s:update({ pos = fake.carPos(0, 0), speed = 0, dt = 0.25, dtReal = 0.25 }); take()
    assert.equal('3', table.concat(log, ','))         -- 1 s: the 3
    assert.is_nil(s:snapshot().ready)
    for _ = 1, 12 do s:update({ pos = fake.carPos(0, 0), speed = 0, dt = 0.25, dtReal = 0.25 }); take() end
    assert.equal('3,2,1,go', table.concat(log, ','))  -- GO 4 s after Start
    assert.equal('running', s.state)
  end)

  it('has no false start: the countdown runs on wherever the car goes', function()
    begin(s, fake, 1)
    assert.equal('staged', s.state)
    drive(s, fake, { 0, 0 }, { 0, 6 }, 5)      -- over the front edge of the start
    assert.equal('staged', s.state)
    wait(s, fake, { 0, 6 }, 3)
    assert.equal('running', s.state)
  end)

  it('needs Start again after a restart', function()
    begin(s, fake, 3.5)
    s:restart()
    wait(s, fake, { 0, 0 }, 5)
    assert.equal('approach', s.state)
  end)

  it('numbers the checkpoint being driven towards', function()
    begin(s, fake, 3.5)
    local function count() local snap = s:snapshot(); return snap.next .. '/' .. snap.total end
    assert.equal('1/2', count())
    drive(s, fake, { 0, 0 }, { 0, 150 }, 20)
    assert.equal('2/2', count())
    drive(s, fake, { 0, 150 }, { 0, 210 }, 20)
    assert.equal('finished', s.state)
    assert.equal('2/2', count())
  end)

  it('lists passed checkpoints with splits and deltas on the best run', function()
    s = sessionMod.new(route, fake, { countdown = 0, fastestRun = { splits = { 6, 11 } } })
    begin(s, fake, 0.1)
    assert.equal(0, #s:passedRows())
    drive(s, fake, { 0, 0 }, { 0, 150 }, 20)
    local rows = s:passedRows()
    assert.equal(1, #rows)
    assert.equal(1, rows[1].n); assert.equal(2, rows[1].total)
    assert.near(s.splits[1], rows[1].time, 1e-9)         -- time since GO
    assert.near(s.splits[1] - 6, rows[1].delta, 1e-9)    -- on the best run
    drive(s, fake, { 0, 150 }, { 0, 210 }, 20)
    rows = s:passedRows()
    assert.equal(2, #rows)
    assert.near(s.result.total, rows[2].time, 1e-9)
    assert.near(s.result.total - 11, rows[2].delta, 1e-9)
  end)

  it('keeps the finished rows compared with the best it raced', function()
    s = sessionMod.new(route, fake, { countdown = 0, fastestRun = { splits = { 60, 110 }, total = 110 } })
    begin(s, fake, 0.1)
    drive(s, fake, { 0, 0 }, { 0, 210 }, 20)
    assert.equal('finished', s.state)
    -- a personal best: the extension makes it the new best straight away
    s.fastestRun = { splits = s.result.splits, total = s.result.total }
    local rows = s:snapshot().rows
    assert.near(s.result.splits[1] - 60, rows[1].delta, 1e-9)
    assert.near(s.result.total - 110, rows[2].delta, 1e-9)
    assert.truthy(rows[2].delta < 0)
  end)

  it('lists passed checkpoints without deltas when there is no best run', function()
    begin(s, fake, 3.5)
    drive(s, fake, { 0, 0 }, { 0, 150 }, 20)
    assert.is_nil(s:passedRows()[1].delta)
  end)

  it('counts clipping a checkpoint with the side of the car', function()
    local car = { dx = 0, dy = 0, fwd = { x = 0, y = 1 }, halfLength = 2.2, halfWidth = 0.9 }
    begin(s, fake, 3.5)
    s:popEvents()
    -- drive north 4.5 m east of the checkpoints' centres: the car's centre
    -- never gets within the 4 m radius, but its left side does
    local x = R + 0.5
    for i = 0, 250 do
      s:update({ pos = fake.carPos(x, -5 + i, 0), speed = 60, dt = 1 / 60, dtReal = 1 / 60, shape = car })
    end
    assert.equal('finished', s.state)
  end)

  it('still needs the car itself inside the start, footprint or not', function()
    local car = { dx = 0, dy = 0, fwd = { x = 0, y = 1 }, halfLength = 2.2, halfWidth = 0.9 }
    for _ = 1, 10 do
      s:update({ pos = fake.carPos(R + 0.5, 0, 0), speed = 0, dt = DT, dtReal = DT, shape = car })
    end
    assert.is_false(s.canStart)
  end)

  it('does not count a checkpoint passed out of order', function()
    begin(s, fake, 3.5)
    -- go round the first checkpoint and into the finish: it is not the next
    -- checkpoint, so nothing counts
    drive(s, fake, { 0, 0 }, { 30, 0 }, 20)
    drive(s, fake, { 30, 0 }, { 30, 200 }, 20)
    drive(s, fake, { 30, 200 }, { 0, 200 }, 20)
    assert.equal(1, s.step)
    assert.equal('running', s.state)
  end)

  it('stops the clock while paused', function()
    begin(s, fake, 3.5)
    local t = s.clock
    for _ = 1, 60 do s:update({ pos = fake.carPos(0, -5), speed = 0, dt = 0, dtReal = DT }) end
    assert.near(t, s.clock, 1e-12)
  end)

  it('compares splits with the best run', function()
    s = sessionMod.new(route, fake, { countdown = 0, fastestRun = { splits = { 6, 11 } } })
    begin(s, fake, 0.1)
    assert.equal('running', s.state)
    s:popEvents()
    drive(s, fake, { 0, 0 }, { 0, 210 }, 20)
    local deltas = {}
    for _, e in ipairs(s:popEvents()) do
      if e.event == 'split' then deltas[#deltas + 1] = e.delta end
    end
    assert.near(s.result.splits[1] - 6, deltas[1], 1e-9)
    assert.near(s.result.total - 11, deltas[2], 1e-9)
  end)

  it('cancels on teleport and returns to the approach', function()
    begin(s, fake, 3.5)
    s:onTeleported()
    assert.equal('cancelled', s.state)
    assert.equal('teleport', s.cancelReason)
    wait(s, fake, { 0, -50 }, 3)
    assert.equal('approach', s.state)
  end)

  it('cancels on a big jump with no rebase and no reset', function()
    begin(s, fake, 3.5)
    s:update({ pos = fake.carPos(0, 400), speed = 0, dt = DT, dtReal = DT })
    assert.equal('running', s.state)        -- waits a moment for a reset
    wait(s, fake, { 0, 400 }, 0.6)
    assert.equal('cancelled', s.state)
    assert.equal('jump', s.cancelReason)
  end)

  it('lets a run carry on through a reset, adding the penalty at once', function()
    begin(s, fake, 3.5)
    drive(s, fake, { 0, 0 }, { 0, 50 }, 20)
    local before = s.clock
    s:onReset()
    assert.equal('running', s.state)
    assert.near(before + sessionMod.defaults.resetPenalty, s.clock, 1e-9)
    assert.equal(1, s.resets)
    -- the car comes back 30 m down the road: no jump, and nothing passed across the move
    s:update({ pos = fake.carPos(0, 20), speed = 0, dt = DT, dtReal = DT })
    wait(s, fake, { 0, 20 }, 1)
    assert.equal('running', s.state)
    assert.equal(2, s:nextCheckpointIndex())
    drive(s, fake, { 0, 20 }, { 0, 210 }, 20)
    assert.equal('finished', s.state)
  end)

  it('accepts a reset reported after the frame that sees the car move', function()
    begin(s, fake, 3.5)
    drive(s, fake, { 0, 0 }, { 0, 90 }, 20)
    s:update({ pos = fake.carPos(0, 150), speed = 0, dt = DT, dtReal = DT })   -- moved past checkpoint 1
    s:onReset()
    wait(s, fake, { 0, 150 }, 1)
    assert.equal('running', s.state)
    assert.equal(2, s:nextCheckpointIndex())   -- checkpoint 1 wasn't passed across the move
  end)

  it('shows the penalties on the split they were added in', function()
    local P = sessionMod.defaults.resetPenalty
    begin(s, fake, 3.5)
    drive(s, fake, { 0, 0 }, { 0, 50 }, 20)
    s:onReset()
    s:onReset()
    s:update({ pos = fake.carPos(0, 50), speed = 0, dt = DT, dtReal = DT })
    wait(s, fake, { 0, 50 }, 1)
    drive(s, fake, { 0, 50 }, { 0, 210 }, 20)
    assert.equal('finished', s.state)
    local rows = s:snapshot().rows
    assert.near(2 * P, rows[1].penalty, 1e-9)
    assert.is_nil(rows[2].penalty)
  end)

  it('adds the reset penalty to the clock', function()
    s = sessionMod.new(route, fake, { countdown = 3, resetPenalty = 5 })
    begin(s, fake, 3.5)
    local before = s.clock
    s:onReset()
    assert.near(before + 5, s.clock, 1e-9)
  end)

  it('cancels when the car is reset during the countdown', function()
    wait(s, fake, { 0, 0 }, 0.1)
    assert.is_true(s:start())
    s:onReset()
    assert.equal('cancelled', s.state)
    assert.equal('reset', s.cancelReason)
  end)

  it('counts as stopped once the car has been still for stopDelay while running', function()
    local d = sessionMod.defaults
    begin(s, fake, d.countdown + 0.5)
    drive(s, fake, { 0, 0 }, { 0, 50 }, 20)
    assert.is_false(s.stopped)
    wait(s, fake, { 0, 50 }, d.stopDelay - 0.2)
    assert.is_false(s.stopped)
    wait(s, fake, { 0, 50 }, 0.3)
    assert.is_true(s.stopped)
    assert.is_true(s:snapshot().stopped)
    -- creeping below stageSpeed still counts; driving on clears it
    s:update({ pos = fake.carPos(0, 50, 0), speed = d.stageSpeed / 2, dt = DT, dtReal = DT })
    assert.is_true(s.stopped)
    drive(s, fake, { 0, 50 }, { 0, 60 }, 20)
    assert.is_false(s.stopped)
    assert.is_nil(s:snapshot().stopped)
  end)

  it('is not stopped while approaching or counting down', function()
    wait(s, fake, { 0, 0 }, sessionMod.defaults.stopDelay + 1)
    assert.is_false(s.stopped)
    assert.is_true(s:start())
    wait(s, fake, { 0, 0 }, sessionMod.defaults.countdown - 0.5)
    assert.is_false(s.stopped)
  end)

  it('goes straight back to approaching the start when aborted', function()
    begin(s, fake, 3.5)
    s:popEvents()
    assert.is_true(s:cancel('abort'))
    assert.equal('approach', s.state)          -- no cancelled pause
    assert.equal('cancelled', events(s))       -- (the app is still told)
    -- and any other reason still pauses to say why
    begin(s, fake, 3.5)
    s:cancel('vehicle')
    assert.equal('cancelled', s.state)
  end)

  it('ignores cancel requests when no run is going', function()
    assert.is_false(s:cancel('reset'))
    assert.equal('approach', s.state)
  end)

  it('counts a checkpoint passed while the world was not ready', function()
    begin(s, fake, 3.5)
    s:popEvents()
    local t0 = s.clock
    drive(s, fake, { 0, 0 }, { 0, 95 }, 20)
    fake.isReady = false
    drive(s, fake, { 0, 95 }, { 0, 105 }, 20)
    fake.isReady = true
    drive(s, fake, { 0, 105 }, { 0, 110 }, 20)
    assert.equal('split', events(s))
    -- interpolated over the whole gap
    assert.near(t0 + (100 - R) / 20, s.splits[1], 1e-6)
  end)

  it('keeps timing through a rebase', function()
    begin(s, fake, 3.5)
    local t0 = s.clock
    -- the origin jumps 1 km east and 500 m north halfway to the checkpoint
    drive(s, fake, { 0, 0 }, { 0, 210 }, 20, function(f, frame)
      if frame == 150 then f.beginRebase(1000, 500)
      elseif frame == 151 then f.endRebase(); s:onRebased('rebase') end
    end)
    assert.equal('finished', s.state)
    -- one frame happens during the rebase; the crossing test resumes after it
    assert.near(t0 + (100 - R) / 20, s.result.splits[1], 1e-6)
    assert.near(t0 + (200 - R) / 20, s.result.total, 1e-6)
  end)

  it('cancels when a rebase is really a teleport', function()
    begin(s, fake, 3.5)
    s:onRebased('teleport')
    assert.equal('cancelled', s.state)
  end)
end)

describe('turn hint', function()
  -- a sprint with a right-angle turn: up to (0,100), then east to (150,100)
  local function sprintRoute()
    fake = fakeGeo.new(43.97, 7.39)
    route = fakeGeo.route(fake, { { 0, 0 }, { 0, 100 }, { 150, 100 } })
    s = sessionMod.new(route, fake, { countdown = 0 })
  end
  local north = { x = 0, y = 1 }

  it('says which way out of the start before Start is pressed', function()
    fake = fakeGeo.new(43.97, 7.39)
    route = fakeGeo.route(fake, { { 0, 0 }, { 100, 0 }, { 200, 0 } })
    s = sessionMod.new(route, fake, { countdown = 0 })
    wait(s, fake, { 0, -1 }, 0.1)
    -- in the start facing north; checkpoint 1 is off to the east
    local h = s:turnHint(fake.carPos(0, -1), north)
    assert.equal('right', h.kind)
  end)

  it('says which way after the next checkpoint, within range of it', function()
    sprintRoute()
    begin(s, fake, 0.1)
    local h = s:turnHint(fake.carPos(0, 20), north)
    assert.equal('right', h.kind)
    assert.near(90, h.angle, 1e-6)
    assert.near(80, h.distance, 1e-6)
  end)

  it('says finish before the last checkpoint of a sprint', function()
    sprintRoute()
    begin(s, fake, 0.1)
    drive(s, fake, { 0, 0 }, { 0, 100 }, 20)
    local h = s:turnHint(fake.carPos(0, 100), { x = 1, y = 0 })
    assert.equal('finish', h.kind)
  end)

  it('gives nothing when the next checkpoint is beyond range', function()
    fake = fakeGeo.new(43.97, 7.39)
    route = fakeGeo.route(fake, { { 0, 0 }, { 0, 600 }, { 100, 600 } })
    s = sessionMod.new(route, fake, { countdown = 0 })
    begin(s, fake, 0.1)
    assert.is_nil(s:turnHint(fake.carPos(0, 0), north))
  end)

  it('carries on round a circuit: after the line comes checkpoint 1 again', function()
    fake = fakeGeo.new(43.97, 7.39)
    route = fakeGeo.route(fake, { { 0, 0 }, { 0, 150 }, { 100, 100 } }, { type = 'circuit' })
    s = sessionMod.new(route, fake, { countdown = 0 })
    begin(s, fake, 0.1)
    local LAP = { { 0, 0 }, { 0, 200 }, { 100, 200 }, { 100, -50 }, { 0, -50 } }
    for i = 1, #LAP - 1 do drive(s, fake, LAP[i], LAP[i + 1], 25) end
    -- heading west along y = -50 towards the line at (0,0): then north to (0,150)
    local h = s:turnHint(fake.carPos(20, -50), { x = -1, y = 0 })
    assert.truthy(h and h.kind ~= 'finish')
  end)
end)

describe('gates', function()
  local fake, route, s
  -- a sprint of gates north: the start at the origin, gates at (0,100) and
  -- (0,200), all facing north, so their lines run east-west
  local function gates()
    fake = fakeGeo.new(43.97, 7.39)
    route = fakeGeo.route(fake, { { 0, 0 }, { 0, 100 }, { 0, 200 } },
      { cpType = sessionMod.CP_GATES, headings = { 0, 0, 0 } })
    s = sessionMod.new(route, fake, { countdown = 0 })
  end

  it('gives each checkpoint frame its gate direction', function()
    gates()
    local f = s:checkpointFrame(2)
    assert.near(0, f.gate.x, 1e-6); assert.near(1, f.gate.y, 1e-6)
  end)

  it('passes a gate by crossing its line, not by coming near it', function()
    gates()
    begin(s, fake, 0.1)
    -- 3 m short of gate 1, then sideways along it: a cylinder would count this
    drive(s, fake, { 0, 0 }, { 0, 97 }, 20)
    drive(s, fake, { 0, 97 }, { 3, 97 }, 5)
    assert.equal(1, s.step)
    drive(s, fake, { 3, 97 }, { 3, 101 }, 20)
    assert.equal(2, s.step)
  end)

  it('finishes through the last gate', function()
    gates()
    begin(s, fake, 0.1)
    drive(s, fake, { 0, 0 }, { 0, 210 }, 25)
    assert.equal('finished', s.state)
  end)
end)

describe('circuit (hot lapping)', function()
  -- a 100 x 200 m rectangle driven clockwise: up x=0, across, down x=100, back;
  -- 700 m a lap. Checkpoint 1 at (0,150), 2 at (100,100), the line at (0,0).
  local LAP = { { 0, 0 }, { 0, 200 }, { 100, 200 }, { 100, -50 }, { 0, -50 }, { 0, 0 } }
  local function newCircuit(opts)
    fake = fakeGeo.new(43.97, 7.39)
    route = fakeGeo.route(fake, { { 0, 0 }, { 0, 150 }, { 100, 100 } }, { type = 'circuit' })
    s = sessionMod.new(route, fake, opts or { countdown = 0 })
    begin(s, fake, 0.1)
  end
  local function lap(speed, each)
    for i = 1, #LAP - 1 do
      drive(s, fake, LAP[i], LAP[i + 1], speed)
      if each then each(i) end
    end
  end
  local function eventsOf(name)
    local out = {}
    for _, e in ipairs(s:popEvents()) do if e.event == name then out[#out + 1] = e end end
    return out
  end

  it('shows the penalties on the sector they were added in', function()
    local P = sessionMod.defaults.resetPenalty
    newCircuit()
    drive(s, fake, LAP[1], LAP[2], 25)   -- past checkpoint 1
    s:onReset()
    s:update({ pos = fake.carPos(0, 200), speed = 0, dt = DT, dtReal = DT })
    wait(s, fake, { 0, 200 }, 1)
    for i = 2, #LAP - 1 do drive(s, fake, LAP[i], LAP[i + 1], 25) end
    local rows = s:snapshot().rows
    assert.equal(3, #rows)
    assert.is_nil(rows[1].penalty)
    assert.near(P, rows[2].penalty, 1e-9)
    assert.is_nil(rows[3].penalty)
  end)

  it('keeps lapping until Stop', function()
    newCircuit()
    for _ = 1, 5 do lap(25) end
    assert.equal('running', s.state)
    assert.equal(6, s:lap())
    assert.is_true(s:stop())
    assert.equal('finished', s.state)
    assert.equal(5, #s.result.lapTimes)
  end)

  it('numbers sectors per lap, the run back to the line last', function()
    newCircuit()
    local function count()
      local snap = s:snapshot()
      return 'lap ' .. snap.lap .. ' ' .. snap.next .. '/' .. snap.total
    end
    local seen = { count() }
    for _ = 1, 2 do lap(25, function(i) if i % 2 == 1 then seen[#seen + 1] = count() end end) end
    -- after GO, then after each checkpoint: 1, 2, the line (a new lap begins)
    assert.equal(table.concat({ 'lap 1 1/3', 'lap 1 2/3', 'lap 1 3/3', 'lap 2 1/3',
                                'lap 2 2/3', 'lap 2 3/3', 'lap 3 1/3' }, ', '),
                 table.concat(seen, ', '))
  end)

  it('reports each lap as it is done', function()
    newCircuit()
    s:popEvents()
    lap(25)
    local laps = eventsOf('lap')
    assert.equal(1, #laps)
    assert.equal(1, laps[1].lap)
    -- lap 1 starts standing at the line, so it's 700 m less the cylinder's
    -- radius it was already inside; lap 2 is the full 700 m
    lap(25)
    laps = eventsOf('lap')
    assert.equal(2, laps[1].lap)
    assert.near(700 / 25, laps[1].time, 0.05)
  end)

  it('lists sector time, lap time so far, and the delta on the best at that point', function()
    newCircuit()
    lap(25)   -- lap 1
    lap(20)   -- lap 2, slower
    lap(30)   -- lap 3, faster than both
    local rows = s:passedRows()
    assert.equal(9, #rows)
    local labels = {}
    for k, r in ipairs(rows) do labels[k] = r.lap .. ':' .. r.n .. '/' .. r.total end
    assert.equal('1:1/3,1:2/3,1:3/3,2:1/3,2:2/3,2:3/3,3:1/3,3:2/3,3:3/3', table.concat(labels, ','))
    for k, r in ipairs(rows) do
      -- each stretch on its own; the lap time so far adds them up within a lap
      assert.near(s.splits[k] - (s.splits[k - 1] or 0), r.time, 1e-9)
      local first = k - (r.n - 1)
      local sum = 0
      for i = first, k do sum = sum + rows[i].time end
      assert.near(sum, r.lapTime, 1e-9)
    end
    -- no delta in lap 1; then against the best lap time at that point in any
    -- earlier lap: lap 2 against lap 1, lap 3 against lap 1 (lap 2 was slower)
    for k = 1, 3 do assert.is_nil(rows[k].delta) end
    for k = 4, 6 do assert.near(rows[k].lapTime - rows[k - 3].lapTime, rows[k].delta, 1e-9) end
    for k = 7, 9 do
      local best = math.min(rows[k - 6].lapTime, rows[k - 3].lapTime)
      assert.near(rows[k].lapTime - best, rows[k].delta, 1e-9)
      assert.truthy(rows[k].delta < 0)
    end
    -- the last sector's delta is the lap time against the best earlier lap
    assert.near(s.lapTimes[3] - math.min(s.lapTimes[1], s.lapTimes[2]), rows[9].delta, 1e-9)
  end)

  it('shows the current lap on the big timer, and the best lap once stopped', function()
    newCircuit()
    lap(25)
    -- the new lap began entering the line's cylinder, R m before its centre,
    -- where the lap's last drive ends
    assert.near(R / 25, s:snapshot().time, 0.05)
    drive(s, fake, { 0, 0 }, { 0, 100 }, 25)
    assert.near((R + 100) / 25, s:snapshot().time, 0.05)
    -- finish lap 2 from there
    drive(s, fake, { 0, 100 }, { 0, 200 }, 25)
    for i = 2, #LAP - 1 do drive(s, fake, LAP[i], LAP[i + 1], 25) end
    s:stop()
    assert.equal(s.result.fastestLap, s:snapshot().time)
    assert.equal(math.min(s.lapTimes[1], s.lapTimes[2]), s.result.fastestLap)
  end)

  it('drops the lap in progress when stopped', function()
    newCircuit()
    lap(25)
    drive(s, fake, { 0, 0 }, { 0, 180 }, 25)   -- past checkpoint 1 of lap 2
    s:stop()
    assert.equal(1, #s.result.lapTimes)
    assert.equal(4, #s.result.rows)            -- the rows stay as they were
  end)

  it('can stop with no laps done', function()
    newCircuit()
    drive(s, fake, { 0, 0 }, { 0, 180 }, 25)
    assert.is_true(s:stop())
    assert.equal(0, #s.result.lapTimes)
    assert.is_nil(s.result.fastestLap)
  end)

  it('only stops a circuit that is running', function()
    newCircuit()
    s:stop()
    assert.is_false(s:stop())                  -- already stopped
    local sprintRoute = fakeGeo.route(fake, { { 0, 0 }, { 0, 100 }, { 0, 200 } })
    local sprint = sessionMod.new(sprintRoute, fake, { countdown = 0 })
    assert.is_false(sprint:stop())
  end)
end)
