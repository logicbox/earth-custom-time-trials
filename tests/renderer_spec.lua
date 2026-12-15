-- The renderer draws through the game's debugDrawer; here a fake one records
-- what's drawn.
local drawn
_G.vec3 = _G.vec3 or function(x, y, z) return { x = x, y = y, z = z } end
_G.ColorF = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end
_G.ColorI = function() return {} end
_G.Point2F = function(a, b) return { a, b } end
_G.String = function(s) return s end
local function fakeDrawer()
  drawn = { cylinders = 0, columns = {}, prisms = {}, labels = {}, markers = {}, lines = {} }
  _G.debugDrawer = {
    drawCylinder = function(_, a, b, r, c)
      drawn.cylinders = drawn.cylinders + 1
      drawn.columns[#drawn.columns + 1] = { a = a, b = b, radius = r, colour = c }
    end,
    drawSquarePrism = function(_, a, b, s1, s2, c) drawn.prisms[#drawn.prisms + 1] = { a = a, b = b, size = s1, colour = c } end,
    drawTextAdvanced = function(_, p, s) drawn.labels[#drawn.labels + 1] = s end,
    drawLine = function(_, a, b, c) drawn.lines[#drawn.lines + 1] = { a = a, b = b, colour = c } end,
  }
end

local renderer = require('earthTimeTrial/renderer')
-- the race markers wanted (raceMarkers.want), in the order drawn: {key, mode, kind}
local raceMarkers = require('earthTimeTrial/raceMarkers')
local realWant = raceMarkers.want
raceMarkers.want = function(key, pos, width, dir, mode, kind)
  if drawn then drawn.markers[#drawn.markers + 1] = { key = key, mode = mode, kind = kind } end
  realWant(key, pos, width, dir, mode, kind)
end
local function modesOf(markers)
  local out = {}
  for _, m in ipairs(markers) do out[#out + 1] = m.mode end
  return table.concat(out, ',')
end
local sessionMod = require('earthTimeTrial/session')
-- most tests count down straight from Start; the pause before it has its own test
sessionMod.defaults.startDelay = 0
local fakeGeo = require('fakeGeo')

local function p(x, y, z) return { x = x, y = y, z = z or 0 } end

describe('finish flag', function()
  local finish = { pos = p(0, 0), width = 8 }

  it('is a chequer of 8 x 6 boxes round its centre, black top left, neighbours alternating', function()
    local cells = renderer.flagLayout()
    assert.equal(48, #cells)
    local left, right, top, bottom, blacks = math.huge, -math.huge, -math.huge, math.huge, 0
    local h = renderer.FLAG_CELL / 2
    for _, c in ipairs(cells) do
      left = math.min(left, c.across - h); right = math.max(right, c.across + h)
      top = math.max(top, c.up + h); bottom = math.min(bottom, c.up - h)
      if c.black then blacks = blacks + 1 end
    end
    assert.near(-2, left, 1e-9); assert.near(2, right, 1e-9)        -- 4 m wide
    assert.near(1.5, top, 1e-9); assert.near(-1.5, bottom, 1e-9)    -- 3 m tall
    assert.equal(24, blacks)
    assert.is_true(cells[1].black)                                   -- top left: black
    assert.is_true(cells[1].black ~= cells[2].black)                 -- down
    assert.is_true(cells[1].black ~= cells[7].black)                 -- across
  end)

  it('stands in the middle of the finish at FLAG_HEIGHT, facing the car', function()
    local f = renderer.flagFrame(finish, p(0, -100), nil)
    assert.near(0, f.x, 1e-9); assert.near(0, f.y, 1e-9); assert.near(renderer.FLAG_HEIGHT, f.z, 1e-9)
    assert.near(1, f.rx, 1e-9); assert.near(0, f.ry, 1e-9)   -- across: the driver's right (east)
    local e = renderer.flagFrame(finish, p(100, 0), nil)       -- the car to the east
    assert.near(0, e.rx, 1e-9); assert.near(1, e.ry, 1e-9)   -- turned: right is north
    local top = renderer.flagFrame(finish, p(0.1, 0), { x = 0, y = 1 })   -- right on top: the car's direction
    assert.near(1, top.rx, 1e-9)
    local lifted = renderer.flagFrame(finish, p(0, -100), nil, 2)   -- over the finish ramp
    assert.near(renderer.FLAG_HEIGHT + 2, lifted.z, 1e-9)
  end)

  it('draws one box per cell, across the line of sight', function()
    fakeDrawer()
    renderer.drawFinishFlag(finish, p(0, -100), nil, false)
    assert.equal(48, #drawn.prisms)
    local b = drawn.prisms[1]
    assert.near(0, b.a.y, 1e-9); assert.near(0, b.b.y, 1e-9)    -- runs east-west through the middle
    assert.near(renderer.FLAG_CELL, b.size[1], 1e-9)
  end)
end)

describe('drawing a run', function()
  local DT = 1 / 60
  local function running(type)
    local fake = fakeGeo.new(43.97, 7.39)
    local route = fakeGeo.route(fake, { { 0, 0 }, { 0, 100 }, { 0, 200 } }, { type = type })
    local s = sessionMod.new(route, fake, { countdown = 0 })
    for _ = 1, 6 do s:update({ pos = fake.carPos(0, 0, 0), speed = 0, dt = DT, dtReal = DT }) end
    s:start()
    return s, fake
  end

  it('draws a sprint finish as a blue cylinder marker with the chequered flag in it', function()
    local s, fake = running('sprint')
    -- drive past checkpoint 1: the finish (at 200 m) is next
    for i = 1, 400 do s:update({ pos = fake.carPos(0, i * 0.4, 0), speed = 24, dt = DT, dtReal = DT }) end
    assert.equal(3, s:nextCheckpointIndex())
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, 190, 0), true, { x = 0, y = 1 })   -- close up: still its marker
    assert.equal(1, #drawn.markers)
    assert.equal('final', drawn.markers[1].mode); assert.equal(raceMarkers.CYLINDER, drawn.markers[1].kind)
    assert.equal(0, drawn.cylinders)   -- race markers, not debugDrawer cylinders
    assert.is_true(#drawn.prisms >= 48)
  end)

  it('draws it faintly while it is the checkpoint after next', function()
    local s, fake = running('sprint')
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, 10, 0), true, { x = 0, y = 1 })
    assert.equal('default,final', modesOf(drawn.markers))   -- checkpoint 1, next, and the finish far off
    local faint = drawn.prisms[#drawn.prisms].colour.a
    assert.truthy(faint < 0.5)
  end)

  it('labels the columns n/N, or not at all with labels off', function()
    local s, fake = running('sprint')
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, 10, 0), true, { x = 0, y = 1 })
    assert.equal('1/2', drawn.labels[1])
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, 10, 0), true, { x = 0, y = 1 }, { noLabels = true })
    assert.equal(0, #drawn.labels)
    assert.equal(2, #drawn.markers)       -- the markers still
  end)

  it('shows every checkpoint on the route\'s page, labelled unless labels are off', function()
    local fake = fakeGeo.new(43.97, 7.39)
    local route = fakeGeo.route(fake, { { 0, 0 }, { 0, 100 }, { 0, 200 }, { 0, 300 } })
    local s = sessionMod.new(route, fake, {})
    assert.equal('approach', s.state)
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, -50, 0), true, { x = 0, y = 1 })
    assert.equal('start,next,next,final', modesOf(drawn.markers))
    assert.equal('START,1/3,2/3,FINISH', table.concat(drawn.labels, ','))
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, -50, 0), true, { x = 0, y = 1 }, { noLabels = true })
    assert.equal(4, #drawn.markers); assert.equal(0, #drawn.labels)
    -- out of range: not drawn
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, -1850, 0), true, { x = 0, y = 1 })
    assert.equal(2, #drawn.markers)   -- (only the first two are within 2 km)
  end)

  it('leaves circuits alone', function()
    local s, fake = running('circuit')
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, 10, 0), true, { x = 0, y = 1 })
    assert.equal('default,next', modesOf(drawn.markers))   -- checkpoints 1 and 2
  end)
end)

describe('making a route', function()
  -- start, a checkpoint 100 m north, then one 100 m east of it: a right turn
  local frames = { { pos = p(0, 0), width = 8 }, { pos = p(0, 100), width = 8 }, { pos = p(100, 100), width = 8 } }

  it('draws the start green, a sprint\'s finish blue and the rest red, as cylinder markers', function()
    fakeDrawer()
    renderer.drawRecorder(frames, p(0, -50), { x = 0, y = 1 }, false)
    assert.equal(0, #drawn.prisms)
    assert.equal('start,default,final', modesOf(drawn.markers))
    assert.equal(raceMarkers.CYLINDER, drawn.markers[1].kind)
    assert.equal(0, drawn.cylinders)
  end)

  it('draws a draft moved from the car as a marker of its own, unlabelled', function()
    fakeDrawer()
    renderer.drawRecorder(frames, p(0, 100), { x = 0, y = 1 }, false, { pos = p(1, 101), width = 8 })
    assert.equal('preview', drawn.markers[1].key); assert.equal('default', drawn.markers[1].mode)
    assert.equal(4, #drawn.markers); assert.equal(3, #drawn.labels)
  end)
end)

describe('the way through, while making a route', function()
  it('draws an arrow on a checkpoint with one, ARROW_LIFT m up, ARROW_LENGTH of its width long, pointing the way through', function()
    fakeDrawer()
    local frames = { { pos = p(0, 0, 50), width = 8, arrow = { x = 0, y = 1 } }, { pos = p(0, 100, 50), width = 8 } }
    renderer.drawRecorder(frames, p(0, -20, 50), { x = 0, y = 1 }, false)
    assert.equal(3, #drawn.lines)                                  -- the second has none: no arrow
    local len = 8 * renderer.ARROW_LENGTH
    local shaft = drawn.lines[1]
    assert.near(50 + renderer.ARROW_LIFT, shaft.a.z, 1e-9)
    assert.near(-len / 2, shaft.a.y, 1e-9); assert.near(len / 2, shaft.b.y, 1e-9)   -- tail to tip, along it
    local head = drawn.lines[2]
    assert.near(len / 2, head.a.y, 1e-9)                            -- from the tip...
    assert.near(len / 2 - len * renderer.ARROW_HEAD, head.b.y, 1e-9)   -- ...back
    assert.near(len * renderer.ARROW_SPREAD, math.abs(head.b.x), 1e-9)
  end)

  it('draws one on a draft moved from the car too', function()
    fakeDrawer()
    renderer.drawRecorder({}, p(0, 0), { x = 0, y = 1 }, false, { pos = p(1, 1), width = 8, start = true, arrow = { x = 1, y = 0 } })
    assert.equal(3, #drawn.lines)
  end)
end)

describe('drawing gates', function()
  local DT = 1 / 60
  local gm = require('earthTimeTrial/raceMarkers')
  local modes
  local function running()
    local fake = fakeGeo.new(43.97, 7.39)
    local route = fakeGeo.route(fake, { { 0, 0 }, { 0, 100 }, { 0, 200 }, { 0, 300 } },
      { cpType = sessionMod.CP_GATES, headings = { 0, 0, 0, 0 } })
    local s = sessionMod.new(route, fake, { countdown = 0 })
    for _ = 1, 6 do s:update({ pos = fake.carPos(0, 0, 0), speed = 0, dt = DT, dtReal = DT }) end
    return s, fake
  end
  -- what each gate was drawn as this frame: key -> mode
  local function draw(s, car)
    modes = {}
    gm.setFactory(function()
      local m = {}
      function m.setToCheckpoint() end
      function m:setMode(mode) self.mode = mode end
      function m.update() end
      function m.clearMarkers() end
      return m
    end)
    gm.clear()
    fakeDrawer()
    local real = gm.want
    gm.want = function(key, pos, width, dir, mode) modes[key] = mode; real(key, pos, width, dir, mode) end
    gm.beginFrame()
    renderer.drawSession(s, car, true, { x = 0, y = 1 })
    gm.endFrame(DT, DT)
    gm.want = real
    return drawn
  end

  it('shows the route on its page: the start green, the finish blue, the rest dark, and no columns', function()
    local s, fake = running()
    local d = draw(s, fake.carPos(0, -20, 0))
    assert.equal('start', modes.cp1); assert.equal('next', modes.cp2)
    assert.equal('next', modes.cp3); assert.equal('final', modes.cp4)
    assert.equal(0, d.cylinders)
    assert.is_true(#d.prisms >= #renderer.flagLayout())   -- the finish's flag stays
  end)

  it('marks the gate to go for and the one after on the minimap, both with an edge arrow, the one after grey', function()
    local mm = require('earthTimeTrial/minimapMarks')
    local s, fake = running()
    s:start()
    for _ = 1, 3 do s:update({ pos = fake.carPos(0, 0, 0), speed = 0, dt = DT, dtReal = DT }) end
    mm.beginFrame()
    draw(s, fake.carPos(0, 10, 0))
    local items = mm.items()
    assert.equal(2, #items)
    assert.is_true(items[1].pointer); assert.falsy(items[1].faint); assert.truthy(items[1].a)   -- a line
    assert.equal(mm.COLOURS.next, items[1].colour)
    assert.is_true(items[2].pointer); assert.falsy(items[2].faint)
    assert.equal(mm.COLOURS.after, items[2].colour)
  end)

  it('in a run: the gate to go for red, the one after it dark', function()
    local s, fake = running()
    s:start()
    for _ = 1, 3 do s:update({ pos = fake.carPos(0, 0, 0), speed = 0, dt = DT, dtReal = DT }) end
    local d = draw(s, fake.carPos(0, 10, 0))
    assert.is_nil(modes.cp1); assert.equal('default', modes.cp2)
    assert.equal('next', modes.cp3); assert.is_nil(modes.cp4)
    assert.equal(0, #d.prisms)
  end)
end)
