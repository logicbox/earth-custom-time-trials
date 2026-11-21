local geo = require('earthTimeTrial/geo')

describe('geo math', function()
  it('measures one degree of latitude', function()
    assert.near(111195, geo.distance(0, 0, 1, 0), 2)
  end)

  it('gives compass bearings', function()
    assert.near(0, geo.bearing(0, 0, 1, 0), 1e-9)
    assert.near(90, geo.bearing(0, 0, 0, 1), 1e-9)
    assert.near(180, geo.bearing(1, 0, 0, 0), 1e-9)
    assert.near(270, geo.bearing(0, 1, 0, 0), 1e-9)
  end)

  it('round-trips destination and distance', function()
    local lat, lon = geo.destination(43.9772, 7.3895, 152, 1000)
    assert.near(1000, geo.distance(43.9772, 7.3895, lat, lon), 0.01)
    assert.near(152, geo.bearing(43.9772, 7.3895, lat, lon), 0.01)
  end)

  it('names compass points', function()
    assert.equal('N', geo.compass(0))
    assert.equal('N', geo.compass(359))
    assert.equal('NE', geo.compass(40))
    assert.equal('S', geo.compass(185))
    assert.equal('W', geo.compass(-90))
  end)

  it('round-trips a flat frame', function()
    local f = geo.flatFrame(43.97, 7.39, 100)
    local x, y, z = f.toGame(43.98, 7.40, 150)
    assert.near(geo.distance(43.97, 7.39, 43.98, 7.39), y, 2)
    assert.near(50, z, 1e-9)
    local lat, lon, alt = f.toGeo(x, y, z)
    assert.near(43.98, lat, 1e-9)
    assert.near(7.40, lon, 1e-9)
    assert.near(150, alt, 1e-9)
  end)
end)

local function fakeApi(major, minor)
  local f = geo.flatFrame(43.97, 7.39, 0)
  return {
    version = function() return major, minor end,
    ready = function() return true end,
    inWorld = function() return true end,
    rebasing = function() return false end,
    toGame = f.toGame,
    toGeo = f.toGeo,
  }
end

describe('geo adapter', function()
  it('is unavailable without the API', function()
    geo.setApi(nil)
    local ok, why = geo.isAvailable()
    assert.is_false(ok)
    assert.truthy(why)
  end)

  it('checks the API version', function()
    geo.setApi(fakeApi(1, 6)); assert.is_false((geo.isAvailable()))
    geo.setApi(fakeApi(2, 0)); assert.is_false((geo.isAvailable()))
    geo.setApi(fakeApi(1, 7)); assert.is_true((geo.isAvailable()))
    geo.setApi(fakeApi(1, 8)); assert.is_true((geo.isAvailable()))
  end)

  it('converts headings to game directions', function()
    geo.setApi(fakeApi(1, 8))
    local n = geo.headingToGame(43.97, 7.39, 0, 0)
    assert.near(0, n.x, 1e-6); assert.near(1, n.y, 1e-6)
    local e = geo.headingToGame(43.97, 7.39, 0, 90)
    assert.near(1, e.x, 1e-3); assert.near(0, e.y, 1e-3)
  end)

  it('returns game positions as tables', function()
    geo.setApi(fakeApi(1, 8))
    local p = geo.toGame(43.97, 7.39, 10)
    assert.near(0, p.x, 1e-9); assert.near(0, p.y, 1e-9); assert.near(10, p.z, 1e-9)
  end)

  it('bumps the origin epoch on rebase', function()
    local e = geo.originEpoch()
    geo.onRebased({ purpose = 'rebase' })
    assert.equal(e + 1, geo.originEpoch())
  end)

  geo.setApi(nil)
end)
