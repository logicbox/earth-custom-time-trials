local sessionMod = require('earthTimeTrial/session')
local fakeGeo = require('fakeGeo')

local DT = 1 / 60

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

local function events(s)
  local names = {}
  for _, e in ipairs(s:popEvents()) do names[#names + 1] = e.event end
  return table.concat(names, ',')
end

local fake, route, s

describe('sequence', function()
  it('runs a sprint through gates 2..N', function()
    local r = { type = 'sprint', gates = { {}, {}, {} } }
    assert.equal('2,3', table.concat(sessionMod.sequence(r), ','))
  end)
  it('runs a circuit through 2..N then 1, once per lap', function()
    local r = { type = 'circuit', laps = 2, gates = { {}, {}, {} } }
    assert.equal('2,3,1,2,3,1', table.concat(sessionMod.sequence(r), ','))
  end)
end)

describe('sprint', function()
  before_each(function()
    fake = fakeGeo.new(43.97, 7.39)
    -- straight road north: start at 0, checkpoint at 100 m, finish at 200 m
    route = fakeGeo.route(fake, { { 0, 0, 0 }, { 0, 100, 0 }, { 0, 200, 0 } })
    s = sessionMod.new(route, fake, { countdown = 3 })
  end)

  it('stages, counts down and times the run', function()
    wait(s, fake, { 0, -5 }, 0.5)
    assert.equal('staged', s.state)
    wait(s, fake, { 0, -5 }, 3.1)
    assert.equal('running', s.state)
    s:popEvents()
    -- clock already shows the time since GO; start driving now
    local t0 = s.clock
    drive(s, fake, { 0, -5 }, { 0, 210 }, 20)
    assert.equal('finished', s.state)
    assert.equal('split,split,finished', events(s))
    -- 105 m and 205 m at 20 m/s, interpolated inside the frame
    assert.near(t0 + 105 / 20, s.result.splits[1], 1e-6)
    assert.near(t0 + 205 / 20, s.result.total, 1e-6)
  end)

  it('does not stage while moving', function()
    drive(s, fake, { 0, -20 }, { 0, -4 }, 10)
    assert.equal('approach', s.state)
  end)

  it('treats leaving the box during the countdown as a false start', function()
    wait(s, fake, { 0, -5 }, 1)
    assert.equal('staged', s.state)
    drive(s, fake, { 0, -5 }, { 0, 5 }, 5)
    assert.equal('approach', s.state)
    assert.truthy(events(s):find('falseStart'))
  end)

  it('does not count a gate passed out of order', function()
    wait(s, fake, { 0, -5 }, 3.5)
    -- pass the finish line backwards, then forwards from the far side: it is
    -- not the next gate, so nothing counts
    drive(s, fake, { 0, -5 }, { 30, -5 }, 20)
    drive(s, fake, { 30, -5 }, { 30, 210 }, 20)
    assert.equal(1, s.step)
    assert.equal('running', s.state)
  end)

  it('stops the clock while paused', function()
    wait(s, fake, { 0, -5 }, 3.5)
    local t = s.clock
    for _ = 1, 60 do s:update({ pos = fake.carPos(0, -5), speed = 0, dt = 0, dtReal = DT }) end
    assert.near(t, s.clock, 1e-12)
  end)

  it('compares splits with the best run', function()
    s = sessionMod.new(route, fake, { countdown = 0, best = { splits = { 6, 11 } } })
    wait(s, fake, { 0, -5 }, 0.1)
    assert.equal('running', s.state)
    s:popEvents()
    drive(s, fake, { 0, -5 }, { 0, 210 }, 20)
    local deltas = {}
    for _, e in ipairs(s:popEvents()) do
      if e.event == 'split' then deltas[#deltas + 1] = e.delta end
    end
    assert.near(s.result.splits[1] - 6, deltas[1], 1e-9)
    assert.near(s.result.total - 11, deltas[2], 1e-9)
  end)

  it('cancels on teleport and returns to the approach', function()
    wait(s, fake, { 0, -5 }, 3.5)
    s:onTeleported()
    assert.equal('cancelled', s.state)
    assert.equal('teleport', s.cancelReason)
    wait(s, fake, { 0, -50 }, 3)
    assert.equal('approach', s.state)
  end)

  it('cancels on a big jump with no rebase', function()
    wait(s, fake, { 0, -5 }, 3.5)
    s:update({ pos = fake.carPos(0, 400), speed = 0, dt = DT, dtReal = DT })
    assert.equal('cancelled', s.state)
    assert.equal('jump', s.cancelReason)
  end)

  it('ignores cancel requests when no run is going', function()
    assert.is_false(s:cancel('reset'))
    assert.equal('approach', s.state)
  end)

  it('counts a gate passed while the world was not ready', function()
    wait(s, fake, { 0, -5 }, 3.5)
    s:popEvents()
    local t0 = s.clock
    drive(s, fake, { 0, -5 }, { 0, 95 }, 20)
    fake.isReady = false
    drive(s, fake, { 0, 95 }, { 0, 105 }, 20)
    fake.isReady = true
    drive(s, fake, { 0, 105 }, { 0, 110 }, 20)
    assert.equal('split', events(s))
    -- interpolated over the whole gap: 105 m at 20 m/s
    assert.near(t0 + 105 / 20, s.splits[1], 1e-6)
  end)

  it('keeps timing through a rebase', function()
    wait(s, fake, { 0, -5 }, 3.5)
    local t0 = s.clock
    -- the origin jumps 1 km east and 500 m north halfway to the checkpoint
    drive(s, fake, { 0, -5 }, { 0, 210 }, 20, function(f, frame)
      if frame == 150 then f.beginRebase(1000, 500)
      elseif frame == 151 then f.endRebase(); s:onRebased('rebase') end
    end)
    assert.equal('finished', s.state)
    -- one frame happens during the rebase; the crossing test resumes after it
    assert.near(t0 + 105 / 20, s.result.splits[1], 1e-6)
    assert.near(t0 + 205 / 20, s.result.total, 1e-6)
  end)

  it('cancels when a rebase is really a teleport', function()
    wait(s, fake, { 0, -5 }, 3.5)
    s:onRebased('teleport')
    assert.equal('cancelled', s.state)
  end)
end)

describe('circuit', function()
  it('counts laps and lap times', function()
    fake = fakeGeo.new(43.97, 7.39)
    -- a 100 x 200 m rectangle driven clockwise: up x=0, across, down x=100, back
    route = fakeGeo.route(fake, { { 0, 0, 0 }, { 0, 150, 0 }, { 100, 100, 180 } }, { type = 'circuit', laps = 2 })
    s = sessionMod.new(route, fake, { countdown = 0 })
    wait(s, fake, { 0, -5 }, 0.1)
    assert.equal('running', s.state)
    local lap = { { 0, -5 }, { 0, 200 }, { 100, 200 }, { 100, -50 }, { 0, -50 }, { 0, -5 } }
    for _ = 1, 2 do
      for i = 1, #lap - 1 do drive(s, fake, lap[i], lap[i + 1], 25) end
    end
    drive(s, fake, { 0, -5 }, { 0, 10 }, 25)
    assert.equal('finished', s.state)
    assert.equal(6, #s.result.splits)
    assert.equal(2, #s.result.lapTimes)
    -- the lap is 700 m long; both laps cross the line at the same place
    assert.near(700 / 25, s.result.lapTimes[2], 0.05)
  end)
end)
