local sessionMod = require('earthTimeTrial/session')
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
  it('runs a circuit through 2..N then 1, once per lap', function()
    local r = { type = 'circuit', laps = 2, checkpoints = { {}, {}, {} } }
    assert.equal('2,3,1,2,3,1', table.concat(sessionMod.sequence(r), ','))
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

  it('treats leaving the start cylinder during the countdown as a false start', function()
    begin(s, fake, 1)
    assert.equal('staged', s.state)
    drive(s, fake, { 0, 0 }, { 0, 5 }, 5)
    assert.equal('approach', s.state)
    assert.truthy(events(s):find('falseStart'))
    -- and it needs Start again
    wait(s, fake, { 0, 0 }, 5)
    assert.equal('approach', s.state)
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
    s = sessionMod.new(route, fake, { countdown = 0, best = { splits = { 6, 11 } } })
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
    s = sessionMod.new(route, fake, { countdown = 0, best = { splits = { 60, 110 }, total = 110 } })
    begin(s, fake, 0.1)
    drive(s, fake, { 0, 0 }, { 0, 210 }, 20)
    assert.equal('finished', s.state)
    -- a personal best: the extension makes it the new best straight away
    s.best = { splits = s.result.splits, total = s.result.total }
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
    s = sessionMod.new(route, fake, { countdown = 0, best = { splits = { 6, 11 } } })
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

  it('cancels on a big jump with no rebase', function()
    begin(s, fake, 3.5)
    s:update({ pos = fake.carPos(0, 400), speed = 0, dt = DT, dtReal = DT })
    assert.equal('cancelled', s.state)
    assert.equal('jump', s.cancelReason)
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

describe('circuit', function()
  it('numbers sectors per lap, the run back to the line last', function()
    fake = fakeGeo.new(43.97, 7.39)
    route = fakeGeo.route(fake, { { 0, 0 }, { 0, 150 }, { 100, 100 } }, { type = 'circuit', laps = 2 })
    s = sessionMod.new(route, fake, { countdown = 0 })
    begin(s, fake, 0.1)
    local function count()
      local snap = s:snapshot()
      return 'lap ' .. snap.lap .. ' ' .. snap.next .. '/' .. snap.total
    end
    local seen = { count() }
    local lap = { { 0, 0 }, { 0, 200 }, { 100, 200 }, { 100, -50 }, { 0, -50 }, { 0, 0 } }
    for _ = 1, 2 do
      for i = 1, #lap - 1 do
        drive(s, fake, lap[i], lap[i + 1], 25)
        if i % 2 == 1 then seen[#seen + 1] = count() end
      end
    end
    assert.equal('finished', s.state)
    -- after GO, then after each checkpoint: 1 (at 0,150), 2 (at 100,100), the line
    assert.equal(table.concat({ 'lap 1 1/3', 'lap 1 2/3', 'lap 1 3/3', 'lap 2 1/3',
                                'lap 2 2/3', 'lap 2 3/3', 'lap 2 3/3' }, ', '),
                 table.concat(seen, ', '))
  end)

  it('lists sector times, with deltas on the same sector last lap', function()
    fake = fakeGeo.new(43.97, 7.39)
    route = fakeGeo.route(fake, { { 0, 0 }, { 0, 150 }, { 100, 100 } }, { type = 'circuit', laps = 2 })
    s = sessionMod.new(route, fake, { countdown = 0, best = { splits = { 1, 2, 3, 4, 5, 6 } } })
    begin(s, fake, 0.1)
    local lap = { { 0, 0 }, { 0, 200 }, { 100, 200 }, { 100, -50 }, { 0, -50 }, { 0, 0 } }
    for i = 1, #lap - 1 do drive(s, fake, lap[i], lap[i + 1], 25) end   -- lap 1 at 25 m/s
    for i = 1, #lap - 1 do drive(s, fake, lap[i], lap[i + 1], 20) end   -- lap 2 slower
    assert.equal('finished', s.state)
    local rows = s:passedRows()
    assert.equal(6, #rows)
    local labels = {}
    for k, r in ipairs(rows) do labels[k] = r.lap .. ':' .. r.n .. '/' .. r.total end
    assert.equal('1:1/3,1:2/3,1:3/3,2:1/3,2:2/3,2:3/3', table.concat(labels, ','))
    -- sector times are each stretch on its own, and add up to the total
    local sum = 0
    for k, r in ipairs(rows) do
      assert.near(s.splits[k] - (s.splits[k - 1] or 0), r.time, 1e-9)
      sum = sum + r.time
    end
    assert.near(s.result.total, sum, 1e-9)
    -- no delta on lap 1 (and never against the best run); lap 2 against lap 1
    for k = 1, 3 do assert.is_nil(rows[k].delta) end
    for k = 4, 6 do assert.near(rows[k].time - rows[k - 3].time, rows[k].delta, 1e-9) end
    -- lap 2 was slower in the middle sector, which is driven at speed all the way
    assert.truthy(rows[5].delta > 0)
  end)

  it('counts laps and lap times', function()
    fake = fakeGeo.new(43.97, 7.39)
    -- a 100 x 200 m rectangle driven clockwise: up x=0, across, down x=100, back
    route = fakeGeo.route(fake, { { 0, 0 }, { 0, 150 }, { 100, 100 } }, { type = 'circuit', laps = 2 })
    s = sessionMod.new(route, fake, { countdown = 0 })
    begin(s, fake, 0.1)
    assert.equal('running', s.state)
    local lap = { { 0, 0 }, { 0, 200 }, { 100, 200 }, { 100, -50 }, { 0, -50 }, { 0, 0 } }
    for _ = 1, 2 do
      for i = 1, #lap - 1 do drive(s, fake, lap[i], lap[i + 1], 25) end
    end
    drive(s, fake, { 0, 0 }, { 0, 10 }, 25)
    assert.equal('finished', s.state)
    assert.equal(6, #s.result.splits)
    assert.equal(2, #s.result.lapTimes)
    -- the lap is 700 m long; both laps cross the line at the same place
    assert.near(700 / 25, s.result.lapTimes[2], 0.05)
  end)
end)
