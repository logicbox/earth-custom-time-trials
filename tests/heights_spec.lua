local heights = require('earthTimeTrial/heights')

-- Flat-earth distance in "degrees" scaled to metres: lat/lon here are just
-- metres north/east, which keeps the numbers readable.
local function dist(lat1, lon1, lat2, lon2)
  local dy, dx = lat2 - lat1, lon2 - lon1
  return math.sqrt(dx * dx + dy * dy)
end

local function route(...) return { checkpoints = { ... } } end

describe('plausible', function()
  it('accepts a climb up to 50% plus slack', function()
    assert.is_true(heights.plausible(860, 800, 80))   -- 60 m over 80 m: 40 + 20
    assert.is_false(heights.plausible(861, 800, 80))
  end)
  it('rejects the ~0 m a search from underground gives', function()
    assert.is_false(heights.plausible(0.09, 800, 100))
  end)
end)

describe('update', function()
  local car = { lat = 0, lon = 0, alt = 800 }

  it('measures a GPS checkpoint once the car is near', function()
    local c = { lat = 100, lon = 0, needsAlt = true }
    local r = route(c)
    local calls = 0
    assert.is_true(heights.update(r, car, dist, function() calls = calls + 1; return 830.456 end))
    assert.equal(1, calls)
    assert.equal(830.46, c.alt)
    assert.is_nil(c.needsAlt)
  end)

  it('leaves checkpoints that are too far away alone', function()
    local c = { lat = 200, lon = 0, needsAlt = true }
    assert.is_false(heights.update(route(c), car, dist, function() error('should not measure') end))
    assert.is_true(c.needsAlt)
  end)

  it('keeps waiting when the measurement is missing or implausible', function()
    local c = { lat = 100, lon = 0, needsAlt = true }
    assert.is_false(heights.update(route(c), car, dist, function() return nil end))
    assert.is_false(heights.update(route(c), car, dist, function() return 0.1 end))
    assert.is_true(c.needsAlt)
    assert.is_nil(c.alt)
  end)

  it('does not re-measure a plausible saved altitude', function()
    local c = { lat = 50, lon = 0, alt = 805 }
    assert.is_false(heights.update(route(c), car, dist, function() error('should not measure') end))
    assert.equal(805, c.alt)
  end)

  it('repairs an implausible saved altitude', function()
    local c = { lat = 100, lon = 0, alt = 0.09 }
    assert.is_true(heights.update(route(c), car, dist, function() return 812 end))
    assert.equal(812, c.alt)
    assert.is_nil(c.needsAlt)
  end)

  it('keeps an implausible saved altitude while it cannot measure', function()
    local c = { lat = 100, lon = 0, alt = 0.27 }
    assert.is_false(heights.update(route(c), car, dist, function() return nil end))
    assert.equal(0.27, c.alt)
    assert.is_nil(c.needsAlt)
  end)

  it('keeps a saved altitude on a hairpin, well above the car close by', function()
    -- 40 m across, 60 m up: implausible from the car, but measured the same
    local c = { lat = 40, lon = 0, alt = 860 }
    assert.is_false(heights.update(route(c), car, dist, function() return 858 end))
    assert.equal(860, c.alt)
    assert.is_nil(c.needsAlt)
    -- or the measurement fails or is implausible itself
    assert.is_false(heights.update(route(c), car, dist, function() return nil end))
    assert.is_false(heights.update(route(c), car, dist, function() return 700 end))
    assert.equal(860, c.alt)
    assert.is_nil(c.needsAlt)
  end)

  it('does nothing without a car altitude', function()
    local c = { lat = 10, lon = 0, needsAlt = true }
    assert.is_false(heights.update(route(c), { lat = 0, lon = 0 }, dist, function() return 800 end))
  end)

  it('gives a passed checkpoint without an altitude the car\'s', function()
    local c = { lat = 10, lon = 0, needsAlt = true }
    assert.is_true(heights.passed(route(c), 1, 812.345))
    assert.equal(812.35, c.alt)
    assert.is_nil(c.needsAlt)
  end)

  it('leaves a passed checkpoint that has an altitude alone', function()
    local c = { lat = 10, lon = 0, alt = 800 }
    assert.is_false(heights.passed(route(c), 1, 812))
    assert.equal(800, c.alt)
    assert.is_false(heights.passed(route(c), 2, 812))
    assert.is_false(heights.passed(route({ lat = 1, lon = 0, needsAlt = true }), 1, nil))
  end)
end)
