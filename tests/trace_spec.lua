local trace = require('earthTimeTrial/trace')
local geo = require('earthTimeTrial/geo')

-- 1 m of latitude, in degrees
local M1 = 1 / (math.rad(1) * geo.EARTH_RADIUS)

-- drive north from (0, 0), a sample every `step` m, altitude alt(d)
local function drive(t, metres, step, alt, from)
  from = from or 0
  for d = from, metres, step do t:add(d * M1, 0, alt(d)) end
end

describe('trace', function()
  it('keeps a sample every 10 m travelled, whatever the frame rate', function()
    local t = trace.new()
    drive(t, 1000, 1, function() return 0 end)
    for i = 2, #t.samples do
      local gap = t.samples[i][4] - t.samples[i - 1][4]
      assert.truthy(gap >= 10 and gap < 11.01)
    end
    assert.truthy(#t.samples >= 90 and #t.samples <= 101)
  end)

  it('boils a run down to a simplified line, heights and checkpoints', function()
    local t = trace.new()
    drive(t, 500, 2, function(d) return d / 10 end)          -- 500 m north, climbing 50 m
    t:mark(500 * M1, 0, 50)                                  -- checkpoint 1 here
    for d = 2, 500, 2 do t:add(500 * M1, d * M1, 50) end    -- then 500 m east, flat
    local r = t:finish(500 * M1, 500 * M1, 50)
    assert.near(1000, r.length, 1)
    assert.equal(3, #r.points)                               -- the start, the corner, the end
    assert.equal(trace.HEIGHTS, #r.heights)
    assert.near(0.5, r.checkpoints[1], 0.01)
    assert.near(50, r.climb, 3)                              -- smoothing trims the ends a little
    assert.near(0, r.descent, 0.5)
    assert.near(50, r.maxAlt, 1)
    assert.truthy(r.heights[1] < r.heights[50] and r.heights[50] <= r.heights[100] + 0.5)
  end)

  it('adds up the falls as well as the rises: a downhill route', function()
    local t = trace.new()
    drive(t, 1000, 2, function(d) return 500 - d / 5 end)   -- down 200 m
    local r = t:finish(1000 * M1, 0, 300)
    assert.near(0, r.climb, 0.5)
    assert.near(200, r.descent, 15)
    -- a map from before descent was kept: worked out from its heights
    local ui = trace.forUi({ points = r.points, heights = { 500, 450, 460, 300 }, climb = 10 }, {})
    assert.equal(210, ui.descent)
  end)

  it('leaves the finish out of the checkpoints', function()
    local t = trace.new()
    drive(t, 300, 5, function() return 0 end)
    t:mark(300 * M1, 0, 0)                                   -- the finish's split
    local r = t:finish(300 * M1, 0, 0)
    assert.equal(0, #r.checkpoints)
  end)

  it('is spoilt by a jump (a teleport) or a reset, and too short a run keeps nothing', function()
    local t = trace.new()
    drive(t, 200, 5, function() return 0 end)
    t:add(400 * M1, 0, 0)                                    -- 200 m in one frame
    assert.is_nil(t:finish(400 * M1, 0, 0))
    local t2 = trace.new()
    drive(t2, 200, 5, function() return 0 end)
    t2:spoil()
    assert.is_nil(t2:finish(200 * M1, 0, 0))
    local t3 = trace.new()
    drive(t3, 30, 5, function() return 0 end)
    assert.is_nil(t3:finish(30 * M1, 0, 0))
  end)

  it('ends where endHere was, dropping what was driven after it (a route being made)', function()
    local t = trace.new()
    drive(t, 300, 2, function() return 0 end)
    t:endHere(300 * M1, 0, 0)                                -- checkpoint 1
    drive(t, 600, 2, function() return 0 end, 302)
    local finish = t:endHere(600 * M1, 0, 0)                 -- checkpoint 2: the finish, maybe
    drive(t, 900, 2, function() return 0 end, 602)           -- driven on past it
    t:cut(finish)
    local r = t:finish(finish.lat, finish.lon, finish.alt)
    assert.near(600, r.length, 1)
    assert.equal(1, #r.checkpoints)                          -- checkpoint 1; the finish left out
    assert.near(0.5, r.checkpoints[1], 0.01)
  end)

  it('gives no end once spoilt', function()
    local t = trace.new()
    drive(t, 100, 2, function() return 0 end)
    t:add(100 * M1 + (trace.JUMP + 1) * M1, 0, 0)            -- a jump
    assert.is_nil(t:endHere(200 * M1, 0, 0))
  end)

  it('simplifies a line, keeping the corners', function()
    local xy = { { 0, 0 }, { 5, 0.5 }, { 10, 0 }, { 10, 10 }, { 10, 20 } }
    assert.equal('1,3,5', table.concat(trace.simplify(xy, 1), ','))
  end)

  it('gives the app the line and checkpoints in metres round the centre', function()
    local t = { points = { { 0, 0 }, { 1000 * M1, 0 } }, heights = { 1, 2 }, checkpoints = {}, length = 1000 }
    local ui = trace.forUi(t, { checkpoints = { { lat = 0, lon = 0 }, { lat = 1000 * M1, lon = 0 } } })
    assert.near(-500, ui.pts[1][2], 0.2); assert.near(500, ui.pts[2][2], 0.2)
    assert.near(0, ui.pts[1][1], 0.2)
    assert.near(500, ui.cps[2][2], 0.2)
  end)

  it('draws a route with no map yet as straight lines, round to the start for a circuit', function()
    local route = { type = 'circuit', checkpoints = { { lat = 0, lon = 0 }, { lat = 1000 * M1, lon = 0 }, { lat = 1000 * M1, lon = 1000 * M1 } } }
    local ui = trace.fromCheckpoints(route)
    assert.is_true(ui.straight)
    assert.equal(4, #ui.pts)
    local x, y = trace.onMap(ui, 500 * M1, 500 * M1)   -- the middle of the square the three span
    assert.near(0, x, 0.5); assert.near(0, y, 0.5)
  end)
end)
