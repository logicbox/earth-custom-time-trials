-- The renderer draws through the game's debugDrawer; here a fake one records
-- what's drawn.
local drawn
_G.vec3 = _G.vec3 or function(x, y, z) return { x = x, y = y, z = z } end
_G.ColorF = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end
_G.ColorI = function() return {} end
_G.Point2F = function(a, b) return { a, b } end
_G.String = function(s) return s end
local function fakeDrawer()
  drawn = { cylinders = 0, columns = {}, prisms = {}, labels = {}, markers = {} }
  _G.debugDrawer = {
    drawCylinder = function(_, a, b, r, c)
      drawn.cylinders = drawn.cylinders + 1
      drawn.columns[#drawn.columns + 1] = { a = a, b = b, radius = r, colour = c }
    end,
    drawSquarePrism = function(_, a, b, s1, s2, c) drawn.prisms[#drawn.prisms + 1] = { a = a, b = b, size = s1, colour = c } end,
    drawTextAdvanced = function(_, p, s) drawn.labels[#drawn.labels + 1] = s end,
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

  it('stands in the middle of the finish at sign height, facing the car', function()
    local f = renderer.flagFrame(finish, p(0, -100), nil)
    assert.near(0, f.x, 1e-9); assert.near(0, f.y, 1e-9); assert.near(renderer.SIGN_HEIGHT, f.z, 1e-9)
    assert.near(1, f.rx, 1e-9); assert.near(0, f.ry, 1e-9)   -- across: the driver's right (east)
    local e = renderer.flagFrame(finish, p(100, 0), nil)       -- the car to the east
    assert.near(0, e.rx, 1e-9); assert.near(1, e.ry, 1e-9)   -- turned: right is north
    local top = renderer.flagFrame(finish, p(0.1, 0), { x = 0, y = 1 })   -- right on top: the car's direction
    assert.near(1, top.rx, 1e-9)
    local lifted = renderer.flagFrame(finish, p(0, -100), nil, 2)   -- over the finish ramp
    assert.near(renderer.SIGN_HEIGHT + 2, lifted.z, 1e-9)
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

describe('fading close up', function()
  local cp = { pos = p(0, 0), width = 8 }   -- its edge 4 m from the middle

  -- (from the tuning values, so changing them doesn't break the test)
  local START, END, MIN = renderer.NEAR_FADE_START, renderer.NEAR_FADE_END, renderer.NEAR_MIN_ALPHA
  local function at(edge) return p(0, -(edge + 4)) end   -- edge m from its edge

  it('keeps its opacity far off, fades to its minimum close up, and never goes', function()
    assert.near(0.35, renderer.nearAlpha(0.35, cp, at(START * 2)), 1e-9)                       -- far off
    assert.near(0.35, renderer.nearAlpha(0.35, cp, at(START)), 1e-9)                           -- starts fading
    assert.near((0.35 + MIN) / 2, renderer.nearAlpha(0.35, cp, at((START + END) / 2)), 1e-9)   -- halfway
    assert.near(MIN, renderer.nearAlpha(0.35, cp, at(END)), 1e-9)                              -- faded
    assert.near(MIN, renderer.nearAlpha(0.35, cp, p(0, 0)), 1e-9)                              -- inside it: still there
    assert.is_true(MIN > 0)
  end)

  it('never makes a faint column brighter', function()
    local faint = MIN / 2
    assert.near(faint, renderer.nearAlpha(faint, cp, at(START * 2)), 1e-9)
    assert.near(faint, renderer.nearAlpha(faint, cp, p(0, -5)), 1e-9)
  end)
end)

describe('column height', function()
  -- (from the tuning values, so changing them doesn't break the test)
  local HEIGHT, ABOVE, GRADE, MAX = renderer.HEIGHT, renderer.SIGHT_ABOVE, renderer.SIGHT_GRADE, renderer.MAX_HEIGHT
  local base = 100
  local cp = p(0, 0, base)
  local far = 2 * HEIGHT / GRADE   -- far enough that the line of sight sets the height

  it('is its least height close by on the level', function()
    assert.is_true(ABOVE < HEIGHT)
    assert.near(base + HEIGHT, renderer.columnTop(base, cp, p(0, -1, base)), 1e-9)
  end)

  it('grows with distance: a share of it above the car, plus a margin', function()
    assert.is_true(ABOVE + far * GRADE < MAX)
    assert.near(base + ABOVE + far * GRADE, renderer.columnTop(base, cp, p(0, -far, base)), 1e-9)
  end)

  it('rises above the car when the car is higher', function()
    local up = 300
    assert.near(base + up + ABOVE + 1000 * GRADE, renderer.columnTop(base, cp, p(0, -1000, base + up)), 1e-9)
  end)

  it('measures from its own base when the car is below it', function()
    assert.near(base + ABOVE + far * GRADE, renderer.columnTop(base, cp, p(0, -far, base - 400)), 1e-9)
  end)

  it('is never taller than its most', function()
    assert.near(base + MAX, renderer.columnTop(base, cp, p(0, -1000, base + MAX * 2)), 1e-9)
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
    assert.equal(0, drawn.cylinders)   -- no debug columns in a run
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

  it('shows the start\'s sign only until the car is in it, and none in the countdown', function()
    local fake = fakeGeo.new(43.97, 7.39)
    local route = fakeGeo.route(fake, { { 0, 0 }, { 0, 100 }, { 0, 200 } })
    local s = sessionMod.new(route, fake, { countdown = 3 })
    for _ = 1, 6 do s:update({ pos = fake.carPos(0, 0, 0), speed = 0, dt = DT, dtReal = DT }) end
    local signs = 0
    local drawTurnSign = renderer.drawTurnSign
    renderer.drawTurnSign = function(frame, turn) if frame and turn then signs = signs + 1 end end
    local arrows = { arrows = true }
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, 0, 0), true, { x = 0, y = 1 }, arrows)
    assert.equal(0, signs)                               -- in the start: no sign in the way
    for _ = 1, 3 do s:update({ pos = fake.carPos(0, -20, 0), speed = 0, dt = DT, dtReal = DT }) end
    renderer.drawSession(s, fake.carPos(0, -20, 0), true, { x = 0, y = 1 })
    assert.equal(0, signs)                               -- without the useArrows setting: none
    renderer.drawSession(s, fake.carPos(0, -20, 0), true, { x = 0, y = 1 }, arrows)
    assert.equal(1, signs)                               -- approaching it: the way out of the start
    for _ = 1, 3 do s:update({ pos = fake.carPos(0, 0, 0), speed = 0, dt = DT, dtReal = DT }) end
    s:start()
    signs = 0
    renderer.drawSession(s, fake.carPos(0, 0, 0), true, { x = 0, y = 1 }, arrows)
    assert.equal(0, signs)                               -- the countdown: no sign
    assert.is_nil(renderer.drawWall)                     -- and no start line to draw
    renderer.drawTurnSign = drawTurnSign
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

  it('draws debug cylinders instead with the debugCylinders setting, the one after faint', function()
    local s, fake = running('sprint')
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, 10, 0), true, { x = 0, y = 1 }, { debug = true })
    assert.equal(2, drawn.cylinders); assert.equal(0, #drawn.markers)
    assert.truthy(drawn.columns[2].colour.a < drawn.columns[1].colour.a)
    fakeDrawer()   -- and on the route's page
    local page = sessionMod.new(s.route, fake, {})
    renderer.drawSession(page, fake.carPos(0, -50, 0), true, { x = 0, y = 1 }, { debug = true })
    assert.equal(3, drawn.cylinders); assert.equal(0, #drawn.markers)
  end)
end)

describe('making a route', function()
  -- start, a checkpoint 100 m north, then one 100 m east of it: a right turn
  local frames = { { pos = p(0, 0), width = 8 }, { pos = p(0, 100), width = 8 }, { pos = p(100, 100), width = 8 } }

  -- the way each checkpoint's arrow points: N, E, S, W or between (NE...)
  local function pointersFor(circuit)
    local ways = {}
    local drawPointer = renderer.drawPointer
    renderer.drawPointer = function(frame, to)
      local dx, dy = to.x - frame.pos.x, to.y - frame.pos.y
      ways[#ways + 1] = (dy > 0.5 and 'N' or dy < -0.5 and 'S' or '') .. (dx > 0.5 and 'E' or dx < -0.5 and 'W' or '')
      drawPointer(frame, to, p(0, -50))
    end
    fakeDrawer()
    renderer.drawRecorder(frames, p(0, -50), { x = 0, y = 1 }, circuit)
    renderer.drawPointer = drawPointer
    return table.concat(ways, ' ')
  end

  it('points each checkpoint\'s arrow straight at the next, none on a sprint\'s finish', function()
    assert.equal('N E', pointersFor(false))
    assert.equal(4, #drawn.prisms)   -- two arrows of two prisms
    for _, pr in ipairs(drawn.prisms) do assert.near(pr.a.z, pr.b.z, 1e-9) end   -- lying flat
    assert.equal('start,default,final', modesOf(drawn.markers))   -- as cylinder markers
    assert.equal(raceMarkers.CYLINDER, drawn.markers[1].kind)
    assert.equal(0, drawn.cylinders)
  end)

  it('draws a draft moved from the car as a marker of its own, unlabelled', function()
    fakeDrawer()
    renderer.drawRecorder(frames, p(0, 100), { x = 0, y = 1 }, false, { pos = p(1, 101), width = 8 })
    assert.equal('preview', drawn.markers[1].key); assert.equal('default', drawn.markers[1].mode)
    assert.equal(4, #drawn.markers); assert.equal(3, #drawn.labels)
  end)

  it('draws debug cylinders instead with the debugCylinders setting, the start green and the rest blue', function()
    fakeDrawer()
    renderer.drawRecorder(frames, p(0, -50), { x = 0, y = 1 }, false, nil, true)
    assert.equal(3, drawn.cylinders); assert.equal(0, #drawn.markers)
    assert.truthy(drawn.columns[1].colour.g > drawn.columns[1].colour.b)   -- green
    assert.truthy(drawn.columns[2].colour.b > drawn.columns[2].colour.g)   -- blue
  end)

  it('with debug cylinders, draws a draft moved from the car unlabelled, not faded however close', function()
    local car = p(0, 100)
    fakeDrawer()
    renderer.drawRecorder(frames, car, { x = 0, y = 1 }, false, { pos = p(1, 101), width = 8 }, true)
    assert.equal(4, drawn.cylinders)
    assert.equal(3, #drawn.labels)                 -- the three placed checkpoints only
    local draft, placed = drawn.columns[1], drawn.columns[3]   -- (drawn first), checkpoint 1 under the car
    assert.near(1, draft.a.x, 1e-9)
    assert.near(renderer.NEAR_MIN_ALPHA, placed.colour.a, 1e-9)   -- faded right up close
    assert.truthy(draft.colour.a > placed.colour.a)                -- the draft isn't
  end)

  it('points a sprint\'s finish the way it faces, given its direction', function()
    local finish = frames[3]
    finish.dir = { x = 0, y = -1 }   -- facing south
    local ways = pointersFor(false)
    finish.dir = nil
    assert.equal('N E S', ways)
  end)

  it('points a circuit\'s last checkpoint back to the start', function()
    assert.equal('N E SW', pointersFor(true))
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

  it('in a run: the gate to go for red, the one after it dark, no which-way sign by default', function()
    local s, fake = running()
    s:start()
    for _ = 1, 3 do s:update({ pos = fake.carPos(0, 0, 0), speed = 0, dt = DT, dtReal = DT }) end
    local d = draw(s, fake.carPos(0, 10, 0))
    assert.is_nil(modes.cp1); assert.equal('default', modes.cp2)
    assert.equal('next', modes.cp3); assert.is_nil(modes.cp4)
    assert.equal(0, #d.prisms)
  end)

  it('shows the which-way sign in the gate to go for with the useArrows setting', function()
    local s, fake = running()
    s:start()
    for _ = 1, 3 do s:update({ pos = fake.carPos(0, 0, 0), speed = 0, dt = DT, dtReal = DT }) end
    gm.setFactory(function()
      local m = {}
      function m.setToCheckpoint() end
      function m.setMode() end
      function m.update() end
      function m.clearMarkers() end
      return m
    end)
    fakeDrawer()
    gm.beginFrame()
    renderer.drawSession(s, fake.carPos(0, 10, 0), true, { x = 0, y = 1 }, { arrows = true })
    gm.endFrame(DT, DT)
    assert.equal(2, #drawn.prisms)   -- the arrow's two prisms
  end)
end)
