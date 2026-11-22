-- The renderer draws through the game's debugDrawer; here a fake one records
-- what's drawn.
local drawn
_G.vec3 = _G.vec3 or function(x, y, z) return { x = x, y = y, z = z } end
_G.ColorF = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end
_G.ColorI = function() return {} end
_G.Point2F = function(a, b) return { a, b } end
_G.String = function(s) return s end
local function fakeDrawer()
  drawn = { cylinders = 0, prisms = {}, labels = {} }
  _G.debugDrawer = {
    drawCylinder = function() drawn.cylinders = drawn.cylinders + 1 end,
    drawSquarePrism = function(_, a, b, s1, s2, c) drawn.prisms[#drawn.prisms + 1] = { a = a, b = b, size = s1, colour = c } end,
    drawTextAdvanced = function(_, p, s) drawn.labels[#drawn.labels + 1] = s end,
  }
end

local renderer = require('earthTimeTrial/renderer')
local sessionMod = require('earthTimeTrial/session')
-- most tests count down straight from Start; the pause before it has its own test
sessionMod.defaults.startDelay = 0
local fakeGeo = require('fakeGeo')

local function p(x, y, z) return { x = x, y = y, z = z or 0 } end

describe('finish flag', function()
  local finish = { pos = p(0, 0), width = 8 }

  it('is a chequer of boxes, two rows, twice as wide as the finish', function()
    local cells = renderer.flagLayout(8)
    assert.equal(0, #cells % 2)
    local left, right, blacks = math.huge, -math.huge, 0
    for _, c in ipairs(cells) do
      left = math.min(left, c.across - c.w / 2); right = math.max(right, c.across + c.w / 2)
      if c.black then blacks = blacks + 1 end
    end
    assert.near(-8, left, 1e-9); assert.near(8, right, 1e-9)   -- 16 m: twice the 8 m finish
    assert.equal(#cells / 2, blacks)
    -- neighbours alternate, across and up
    assert.is_true(cells[1].black ~= cells[2].black)
    assert.is_true(cells[1].black ~= cells[3].black)
  end)

  it('draws one box per cell, along the barrier', function()
    fakeDrawer()
    local gd = require('earthTimeTrial/checkpointDetector')
    renderer.drawFinishFlag(gd.finishLine(finish, p(0, -100), nil, nil), p(0, -100), false)
    assert.equal(#renderer.flagLayout(8), #drawn.prisms)
    local b = drawn.prisms[1]
    assert.near(-4, b.a.y, 1e-9); assert.near(-4, b.b.y, 1e-9)   -- runs across (east-west) at the near edge
    assert.near(1.25 / 2, b.size[1], 1e-9)                       -- two rows in 1.25 m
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

  it('draws a sprint finish as the chequered barrier, its column fading out close up', function()
    local s, fake = running('sprint')
    -- drive past checkpoint 1: the finish (at 200 m) is next
    for i = 1, 400 do s:update({ pos = fake.carPos(0, i * 0.4, 0), speed = 24, dt = DT, dtReal = DT }) end
    assert.equal(3, s:nextCheckpointIndex())
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, 140, 0), true, { x = 0, y = 1 })   -- 56 m from its edge: faint
    assert.equal(1, drawn.cylinders)
    assert.is_true(#drawn.prisms >= #renderer.flagLayout(8))
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, 150, 0), true, { x = 0, y = 1 })   -- 46 m: gone
    assert.equal(0, drawn.cylinders)
    assert.is_true(#drawn.prisms >= #renderer.flagLayout(8))
  end)

  it('fades the finish column between 100 m and 50 m from its edge', function()
    local finish = { pos = p(0, 0), width = 8 }
    assert.equal(1, renderer.finishFade(finish, p(0, -104)))
    assert.near(0.5, renderer.finishFade(finish, p(0, -79)), 1e-9)
    assert.equal(0, renderer.finishFade(finish, p(0, -54)))
    assert.equal(0, renderer.finishFade(finish, p(0, -10)))
  end)

  it('draws it faintly while it is the checkpoint after next', function()
    local s, fake = running('sprint')
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, 10, 0), true, { x = 0, y = 1 })
    assert.equal(2, drawn.cylinders)   -- checkpoint 1, next, and the finish's column far off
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
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, 0, 0), true, { x = 0, y = 1 })
    assert.equal(0, signs)                               -- in the start: no sign in the way
    for _ = 1, 3 do s:update({ pos = fake.carPos(0, -20, 0), speed = 0, dt = DT, dtReal = DT }) end
    renderer.drawSession(s, fake.carPos(0, -20, 0), true, { x = 0, y = 1 })
    assert.equal(1, signs)                               -- approaching it: the way out of the start
    for _ = 1, 3 do s:update({ pos = fake.carPos(0, 0, 0), speed = 0, dt = DT, dtReal = DT }) end
    s:start()
    signs = 0
    renderer.drawSession(s, fake.carPos(0, 0, 0), true, { x = 0, y = 1 })
    assert.equal(0, signs)                               -- the countdown: no sign
    assert.is_nil(renderer.drawWall)                     -- and no start line to draw
    renderer.drawTurnSign = drawTurnSign
  end)

  it('leaves circuits alone', function()
    local s, fake = running('circuit')
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, 10, 0), true, { x = 0, y = 1 })
    assert.equal(2, drawn.cylinders)          -- checkpoints 1 and 2 as columns
  end)
end)
