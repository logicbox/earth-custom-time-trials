local mm = require('earthTimeTrial/minimapMarks')

_G.vec3 = _G.vec3 or function(x, y, z) return { x = x, y = y, z = z } end

-- A stand-in for the minimap's helpers: records each call.
local calls
local function fakeUtils()
  calls = {}
  local u = {}
  for _, name in ipairs({ 'simpleLine', 'simpleLineWithEdgePointer', 'simpleCircle', 'simpleCircleWithEdgePointer' }) do
    u[name] = function(...) calls[#calls + 1] = { name = name, args = { ... } } end
  end
  return u
end
local function colour(r, g, b, a) return { r, g, b, a } end

local function p(x, y) return { x = x, y = y, z = 0 } end

describe('minimapMarks', function()
  before_each(function() mm.beginFrame() end)

  it('marks a gate as a line between its columns, across its heading', function()
    mm.add({ pos = p(10, 20), width = 8, gate = { x = 0, y = 1 } }, 'next', false, true)
    local it = mm.items()[1]
    assert.equal(10 - 4, it.a.x); assert.equal(20, it.a.y)
    assert.equal(10 + 4, it.b.x); assert.equal(20, it.b.y)
    mm.draw(fakeUtils(), colour)
    assert.equal('simpleLineWithEdgePointer', calls[1].name)
    local fill = calls[1].args[3]
    assert.equal(mm.COLOURS.next[1], fill[1]); assert.equal(mm.ALPHA, fill[4])
  end)

  it('marks a cylinder as a dot, the faint ones smaller, paler and without an edge arrow', function()
    mm.add({ pos = p(0, 0), width = 8 }, 'column', false, true)
    mm.add({ pos = p(0, 100), width = 8 }, 'after', true, false)
    mm.draw(fakeUtils(), colour)
    -- (drawn last added first: the first, the one to go for, on top)
    assert.equal('simpleCircleWithEdgePointer', calls[2].name)
    assert.equal(mm.DOT_RADIUS, calls[2].args[4])
    assert.equal('simpleCircle', calls[1].name)
    assert.equal(mm.SMALL_RADIUS, calls[1].args[4])
    assert.equal(mm.FAINT_ALPHA, calls[1].args[2][4])
  end)

  it('draws nothing once a frame marks nothing, or without the minimap', function()
    mm.add({ pos = p(0, 0), width = 8 }, 'column')
    mm.beginFrame()
    mm.draw(fakeUtils(), colour)
    assert.equal(0, #calls)
    mm.add({ pos = p(0, 0), width = 8 }, 'column')
    mm.draw(nil, nil)   -- no minimap loaded: no error
  end)
end)
