local settings = require('earthTimeTrial/settings')

local function memory(initial)
  local files = { [settings.PATH] = initial }
  return files, {
    read = function(path) return files[path] end,
    write = function(path, data) files[path] = data end,
  }
end

describe('settings', function()
  it('defaults to the GPS following the next checkpoint', function()
    local _, b = memory(nil)
    settings.setBackend(b)
    assert.is_true(settings.get('gpsToNextCheckpoint'))
  end)

  it('has barriers on by default, and keeps them turned off', function()
    local _, b = memory(nil)
    settings.setBackend(b)
    assert.is_true(settings.get('barriers'))
    assert.is_true(settings.set('barriers', false))
    settings.setBackend(b)
    assert.is_false(settings.get('barriers'))
  end)

  it('has bend barriers on by default', function()
    local _, b = memory(nil)
    settings.setBackend(b)
    assert.is_true(settings.get('bendBarriers'))
  end)

  it('has exit barriers off by default', function()
    local _, b = memory(nil)
    settings.setBackend(b)
    assert.is_false(settings.get('exitBarriers'))
  end)

  it('reads a saved value', function()
    local _, b = memory({ gpsToNextCheckpoint = false })
    settings.setBackend(b)
    assert.is_false(settings.get('gpsToNextCheckpoint'))
  end)

  it('ignores saved values of the wrong type, and a broken file', function()
    local _, b = memory({ gpsToNextCheckpoint = 'no' })
    settings.setBackend(b)
    assert.is_true(settings.get('gpsToNextCheckpoint'))
    settings.setBackend({ read = function() error('bad json') end, write = function() end })
    assert.is_true(settings.get('gpsToNextCheckpoint'))
  end)

  it('lists every setting and checks values', function()
    local _, b = memory({ gpsToNextCheckpoint = false })
    settings.setBackend(b)
    local all = settings.all()
    assert.is_false(all.gpsToNextCheckpoint)
    all.gpsToNextCheckpoint = true   -- a copy: changing it changes nothing
    assert.is_false(settings.get('gpsToNextCheckpoint'))
    assert.is_true(settings.valid('gpsToNextCheckpoint', true))
    assert.is_false(settings.valid('gpsToNextCheckpoint', 1))
    assert.is_false(settings.valid('noSuchSetting', true))
  end)

  it('saves a change, and refuses unknown settings or wrong types', function()
    local files, b = memory(nil)
    settings.setBackend(b)
    assert.is_true(settings.set('gpsToNextCheckpoint', false))
    assert.is_false(settings.get('gpsToNextCheckpoint'))
    assert.is_false(files[settings.PATH].gpsToNextCheckpoint)
    assert.is_false(settings.set('gpsToNextCheckpoint', 'off'))
    assert.is_false(settings.set('noSuchSetting', true))
    -- a fresh read of the file sees the saved value
    settings.setBackend(b)
    assert.is_false(settings.get('gpsToNextCheckpoint'))
  end)

  it('keeps what the app was left showing, without it being a setting', function()
    local files, b = memory(nil)
    settings.setBackend(b)
    assert.is_false(settings.get('mapOpen'))
    assert.is_true(settings.set('mapOpen', true))
    assert.is_true(settings.set('timesOpen', true))
    assert.is_nil(settings.all().mapOpen)   -- not in the settings panel
    settings.setBackend(b)                   -- the next play session
    assert.is_true(settings.get('mapOpen'))
    assert.is_true(settings.get('timesOpen'))
    assert.is_true(files[settings.PATH].mapOpen)
  end)

  it('tells a dev build from a release by its version', function()
    assert.is_false(settings.isDevVersion('1.1.1'))
    assert.is_true(settings.isDevVersion('1.1.1-6-gabc1234'))
    assert.is_true(settings.isDevVersion('1.1.1-6-gabc1234-dirty'))
    assert.is_true(settings.isDevVersion('0.0.0-dev'))
    assert.is_true(settings.isDevVersion(nil))
  end)

  it('reads a dev setting only in a dev build', function()
    local _, b = memory({ devRampWhenEditing = true, showLabels = true })
    settings.setBackend(b)
    assert.is_true(settings.devGet('devRampWhenEditing', true))
    assert.falsy(settings.devGet('devRampWhenEditing', false))
    assert.falsy(settings.devGet('showLabels', true))   -- not a dev setting
  end)

  it('keeps the default checkpoint width within its range', function()
    local r = settings.RANGES.checkpointWidth
    local _, b = memory({ checkpointWidth = r[2] + 1 })
    settings.setBackend(b)
    assert.equal(settings.DEFAULTS.checkpointWidth, settings.get('checkpointWidth'))   -- out of range: the default
    assert.is_true(settings.valid('checkpointWidth', r[1]))
    assert.is_false(settings.valid('checkpointWidth', r[1] - 0.1))
    assert.is_false(settings.set('checkpointWidth', r[2] + 1))
    assert.is_true(settings.set('checkpointWidth', r[2]))
    assert.equal(r[2], settings.get('checkpointWidth'))
  end)

  it('ignores saved settings it no longer has (Use Arrows, Use Debug Cylinders: removed)', function()
    local _, b = memory({ useArrows = true, debugCylinders = true, showLabels = true })
    settings.setBackend(b)
    for _, key in ipairs({ 'useArrows', 'debugCylinders' }) do
      assert.is_nil(settings.get(key))
      assert.is_nil(settings.all()[key])
      assert.is_false(settings.set(key, true))
    end
    assert.is_true(settings.get('showLabels'))
  end)

  it('keeps the barrier distance a whole number of metres within its range', function()
    local r = settings.RANGES.barrierDistance
    local _, b = memory({ barrierDistance = r[1] - 1 })
    settings.setBackend(b)
    assert.equal(settings.DEFAULTS.barrierDistance, settings.get('barrierDistance'))   -- out of range: the default
    assert.truthy(settings.DEFAULTS.barrierDistance >= r[1] and settings.DEFAULTS.barrierDistance <= r[2])
    assert.is_true(settings.valid('barrierDistance', r[1]))
    assert.is_true(settings.valid('barrierDistance', r[2]))
    assert.is_false(settings.valid('barrierDistance', r[2] + 1))
    assert.is_false(settings.valid('barrierDistance', r[1] + 0.5))
    assert.is_true(settings.set('barrierDistance', r[1]))
    assert.equal(r[1], settings.get('barrierDistance'))
  end)

  it('keeps the barrier planner version to plan as a whole number in range, off by default', function()
    local r = settings.RANGES.devBarrierPlanner
    local _, b = memory({ devBarrierPlanner = 1.5 })
    settings.setBackend(b)
    assert.equal(0, settings.DEFAULTS.devBarrierPlanner)
    assert.equal(0, settings.devGet('devBarrierPlanner', true))   -- not whole: the default
    assert.is_nil(settings.devGet('devBarrierPlanner', false))    -- dev builds only
    assert.is_false(settings.valid('devBarrierPlanner', 2.5))
    assert.is_false(settings.valid('devBarrierPlanner', r[2] + 1))
    assert.is_false(settings.valid('devBarrierPlanner', r[1] - 1))
    assert.is_true(settings.set('devBarrierPlanner', 2))
    assert.equal(2, settings.devGet('devBarrierPlanner', true))
  end)
end)
