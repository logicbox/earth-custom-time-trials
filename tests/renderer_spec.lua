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
local fakeGeo = require('fakeGeo')

local function p(x, y, z) return { x = x, y = y, z = z or 0 } end

describe('finish flag', function()
  local finish = { pos = p(0, 0), width = 8 }

  it('is a chequer of boxes, two rows, as wide as the start wall', function()
    local cells = renderer.flagLayout(8)
    assert.equal(0, #cells % 2)
    local left, right, blacks = math.huge, -math.huge, 0
    for _, c in ipairs(cells) do
      left = math.min(left, c.across - c.w / 2); right = math.max(right, c.across + c.w / 2)
      if c.black then blacks = blacks + 1 end
    end
    assert.near(-6, left, 1e-9); assert.near(6, right, 1e-9)   -- 12 m: 1.5 x the 8 m finish
    assert.equal(#cells / 2, blacks)
    -- neighbours alternate, across and up
    assert.is_true(cells[1].black ~= cells[2].black)
    assert.is_true(cells[1].black ~= cells[3].black)
  end)

  it('stands on the edge of the finish nearest the car, square to it', function()
    local f = renderer.flagFrame(finish, p(0, -100), nil)
    assert.near(0, f.x, 1e-9); assert.near(-4, f.y, 1e-9)   -- the near edge of the 4 m radius
    assert.near(1, f.rx, 1e-9); assert.near(0, f.ry, 1e-9)  -- across: the car's right (east)
  end)

  it('swings round the finish as the car moves', function()
    local f = renderer.flagFrame(finish, p(100, 0), nil)    -- the car to the east
    assert.near(4, f.x, 1e-9); assert.near(0, f.y, 1e-9)
    assert.near(0, f.rx, 1e-9); assert.near(1, f.ry, 1e-9)  -- facing west: right is north
  end)

  it('uses the car direction right on top of the finish', function()
    local f = renderer.flagFrame(finish, p(0.1, 0), { x = 0, y = 1 })
    assert.near(-4, f.y, 1e-9)
  end)

  it('draws one box per cell, along the barrier', function()
    fakeDrawer()
    renderer.drawFinishFlag(finish, p(0, -100), nil, false)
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

  it('draws a sprint finish as the chequered barrier, not a column', function()
    local debugCylinder = renderer.DEBUG_FINISH_CYLINDER
    renderer.DEBUG_FINISH_CYLINDER = false
    local s, fake = running('sprint')
    -- drive past checkpoint 1: the finish is next
    for i = 1, 400 do s:update({ pos = fake.carPos(0, i * 0.4, 0), speed = 24, dt = DT, dtReal = DT }) end
    assert.equal(3, s:nextCheckpointIndex())
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, 160, 0), true, { x = 0, y = 1 })
    assert.equal(0, drawn.cylinders)
    assert.is_true(#drawn.prisms >= #renderer.flagLayout(8))
    -- while debugging, the column is drawn too
    renderer.DEBUG_FINISH_CYLINDER = true
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, 160, 0), true, { x = 0, y = 1 })
    assert.equal(1, drawn.cylinders)
    renderer.DEBUG_FINISH_CYLINDER = debugCylinder
  end)

  it('draws it faintly while it is the checkpoint after next', function()
    local s, fake = running('sprint')
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, 10, 0), true, { x = 0, y = 1 })
    assert.equal(renderer.DEBUG_FINISH_CYLINDER and 2 or 1, drawn.cylinders)   -- checkpoint 1, next
    local faint = drawn.prisms[#drawn.prisms].colour.a
    assert.truthy(faint < 0.5)
  end)

  it('leaves circuits alone', function()
    local s, fake = running('circuit')
    fakeDrawer()
    renderer.drawSession(s, fake.carPos(0, 10, 0), true, { x = 0, y = 1 })
    assert.equal(2, drawn.cylinders)          -- checkpoints 1 and 2 as columns
  end)
end)
