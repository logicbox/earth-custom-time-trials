local transfer = require('earthTimeTrial/transfer')
local recorder = require('earthTimeTrial/recorder')
local routeStore = require('earthTimeTrial/routeStore')

local function route(extra)
  local r = {
    format = 1, id = 'abcd0001', name = 'Col de Turini', type = 'sprint',
    createdAt = '2026-11-19T16:00:00Z', createdWith = { mod = '0.1.0', game = '0.40', earth = '1.7' },
    estimatedDistance = 812, lastDriven = '2026-11-20T10:00:00Z',
    checkpoints = {
      { lat = 43.9772, lon = 7.3895, alt = 1607, heading = 152, width = 8 },
      { lat = 43.9701, lon = 7.3934, heading = 0, width = 8, needsAlt = true },
      { lat = 43.9650, lon = 7.3990, alt = 1500.5, heading = 0, width = 10 },
    },
    trace = { recordedAt = '2026-11-19T16:20:00Z', length = 1500, climb = 12, descent = 120, minAlt = 1490, maxAlt = 1610,
              points = { { 43.9772, 7.3895 }, { 43.9701, 7.3934 }, { 43.9650, 7.3990 } },
              heights = { 1607, 1550, 1500 }, checkpoints = { 0.5 } },
    barriers = { planner = 1, madeAt = '2026-11-19T16:20:00Z',
                 sets = { { cp = 2, type = 'bendExit', lat = 43.9702, lon = 7.3935, alt = 1550, heading = 30, count = 3 },
                          { cp = 2, type = 'bendOutside', lat = 43.9703, lon = 7.3936, alt = 1550, heading = 90, count = 2,
                            curve = 12.5 },
                          { cp = 2, type = 'sideExit', lat = 43.9704, lon = 7.3937, alt = 1550, heading = 180, count = 1 } } },
  }
  for k, v in pairs(extra or {}) do r[k] = v end
  return r
end

-- validate a copy of an exported route with one change made to it
local function withChange(change)
  local data = transfer.toExport(route(), true)
  change(data)
  return transfer.validate(data)
end

describe('export', function()
  it('leaves out the id and lastDriven, and the map unless asked', function()
    local e = transfer.toExport(route(), false)
    assert.is_nil(e.id); assert.is_nil(e.lastDriven); assert.is_nil(e.trace)
    assert.equal('Col de Turini', e.name); assert.equal(3, #e.checkpoints); assert.equal(1, e.format)
    assert.is_true(e.checkpoints[2].needsAlt)
    assert.is_nil(e.barriers)
    local m = transfer.toExport(route(), true)
    assert.equal(1500, m.trace.length)
    assert.equal('bendExit', m.barriers.sets[1].type)
    assert.is_nil(transfer.toExport(route({ trace = false }), true).barriers)   -- not without its map
  end)

  it('doesn\'t share tables with the route', function()
    local r = route()
    local e = transfer.toExport(r, true)
    e.trace.points[1][1] = 0
    assert.equal(43.9772, r.trace.points[1][1])
  end)
end)

describe('import', function()
  it('takes back what was exported, with or without its map', function()
    local r, err = transfer.validate(transfer.toExport(route(), true))
    assert.is_nil(err)
    assert.equal('Col de Turini', r.name); assert.equal('sprint', r.type); assert.is_nil(r.id)
    assert.equal(1500, r.estimatedDistance)   -- the map's length
    assert.equal(3, #r.trace.points); assert.is_true(r.checkpoints[2].needsAlt); assert.is_nil(r.checkpoints[2].alt)
    assert.equal(3, #r.barriers.sets); assert.equal(3, r.barriers.sets[1].count)
    assert.equal(12.5, r.barriers.sets[2].curve, 'a bent set\'s curve')
    assert.equal('sideExit', r.barriers.sets[3].type, 'an exit row (optional) kept')
    local plain = transfer.validate(transfer.toExport(route(), false))
    assert.is_nil(plain.trace); assert.is_nil(plain.barriers)
    assert.truthy(plain.estimatedDistance > 0 and plain.estimatedDistance ~= 812)   -- worked out again
  end)

  it('takes a route file as it is (its id and lastDriven dropped)', function()
    local r = transfer.validate(route())
    assert.is_nil(r.id); assert.is_nil(r.lastDriven)
  end)

  it('fills in a missing heading and width', function()
    local r = withChange(function(d) d.checkpoints[3].heading = nil; d.checkpoints[3].width = nil end)
    assert.equal(0, r.checkpoints[3].heading); assert.equal(recorder.DEFAULT_WIDTH, r.checkpoints[3].width)
  end)

  it('takes an empty list of map checkpoints however it arrives', function()
    local r = withChange(function(d) d.trace.checkpoints = {} end)
    assert.is_not_nil(r)
  end)

  local function rejects(change, expected)
    local r, err = withChange(change)
    assert.is_nil(r, 'should be rejected: ' .. expected)
    assert.equal(expected, err)
  end

  it('exports cpType, and takes it as 1 when missing', function()
    assert.equal(1, transfer.toExport(route(), false).cpType)
    local r = withChange(function(d) d.cpType = nil end)
    assert.equal(1, r.cpType)
  end)

  it('rejects what isn\'t a route', function()
    local r, err = transfer.validate('hello')
    assert.is_nil(r); assert.equal('Not a route: expected a JSON object', err)
    r, err = transfer.validate({ 1, 2 })
    assert.equal('Not a route: expected a JSON object', err)
  end)

  it('rejects unknown and missing fields', function()
    rejects(function(d) d.colour = 'red' end, 'Unknown field "colour"')
    rejects(function(d) d.name = nil end, 'Missing "name"')
    rejects(function(d) d.checkpoints[2].speed = 3 end, 'Checkpoint 1: unknown field "speed"')
    rejects(function(d) d.trace.length = nil end, 'Route map: missing "length"')
    rejects(function(d) d.createdWith.os = 'x' end, 'createdWith: unknown field "os"')
  end)

  it('rejects a bad format, name or type', function()
    rejects(function(d) d.format = 2 end, 'Unknown format 2 (expected 1)')
    rejects(function(d) d.name = '   ' end, 'name must be 1 to 80 characters')
    rejects(function(d) d.name = 5 end, 'name must be text')
    rejects(function(d) d.type = 'rally' end, 'type must be "sprint" or "circuit"')
    rejects(function(d) d.cpType = #routeStore.CP_TYPES + 1 end, 'cpType must be 1 or 2')
    rejects(function(d) d.cpType = 'Simple' end, 'cpType must be 1 or 2')
  end)

  it('rejects too few checkpoints', function()
    rejects(function(d) d.checkpoints = { d.checkpoints[1] }; d.trace = nil end, 'checkpoints must be a list of 2 or more')
    rejects(function(d) d.type = 'circuit'; d.checkpoints[3] = nil; d.trace = nil end, 'A circuit needs at least 3 checkpoints')
  end)

  it('rejects checkpoints out of range', function()
    rejects(function(d) d.checkpoints[1].lat = 91 end, 'The start: lat must be a number from -90 to 90')
    rejects(function(d) d.checkpoints[2].lon = 'east' end, 'Checkpoint 1: lon must be a number from -180 to 180')
    rejects(function(d) d.checkpoints[3].width = 100 end, 'Checkpoint 2: width must be a number from 3 to 60')
    rejects(function(d) d.checkpoints[3].alt = nil end, 'Checkpoint 2: needs an alt, or needsAlt')
    rejects(function(d) d.checkpoints[2].alt = 5 end, 'Checkpoint 1: has an alt and needsAlt')
    rejects(function(d) d.checkpoints[2].needsAlt = false; d.checkpoints[2].alt = 5 end, 'Checkpoint 1: needsAlt can only be true')
    rejects(function(d) d.checkpoints[1].alt = 20000 end, 'The start: alt must be a number from -9000 to 9000')
  end)

  it('rejects a bad route map', function()
    rejects(function(d) d.trace.points = { { 1, 2 } } end, 'Route map: points must be a list of 2 to 20000 [lat, lon]')
    rejects(function(d) d.trace.points[2] = { 1 } end, 'Route map: point 2 must be [lat, lon]')
    rejects(function(d) d.trace.heights[2] = 'x' end, 'Route map: height 2 must be a number')
    rejects(function(d) d.trace.checkpoints = { 1.5 } end, 'Route map: checkpoint 1 must be a fraction from 0 to 1')
    rejects(function(d) d.trace.checkpoints = { 0.2, 0.4 } end, 'Route map: checkpoints must be a list of at most 1 fractions')
    rejects(function(d) d.trace.minAlt = 2000 end, 'Route map: minAlt and maxAlt must be numbers, the lowest first')
    rejects(function(d) d.trace.length = 0 end, 'Route map: length must be a number above 0')
    rejects(function(d) d.trace = nil end, 'Barriers: only with a route map')
    rejects(function(d) d.barriers.planner = 0 end, 'Barriers: planner must be a whole number from 1')
    rejects(function(d) d.barriers.build = 3 end, 'Barriers: build must be text')
    rejects(function(d) d.barriers.sets[1].cp = 4 end, 'Barriers: set 1: cp must be a checkpoint, 1 to 3')
    rejects(function(d) d.barriers.sets[1].type = 'wall' end, 'Barriers: set 1: unknown type wall')
    rejects(function(d) d.barriers.sets[1].count = 0 end, 'Barriers: set 1: count must be a whole number from 1 to ' .. transfer.SET_COUNT_MAX)
    rejects(function(d) d.barriers.sets[1].x = 1 end, 'Barriers: set 1: unknown field "x"')
    rejects(function(d) d.barriers.sets[1].heading = nil end, 'Barriers: set 1: missing "heading"')
    rejects(function(d) d.barriers.sets[1].curve = 'round' end,
      'Barriers: set 1: curve must be a number from ' .. -transfer.SET_CURVE_MAX .. ' to ' .. transfer.SET_CURVE_MAX)
  end)
end)
