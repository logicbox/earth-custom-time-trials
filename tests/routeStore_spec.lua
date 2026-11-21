local store = require('earthTimeTrial/routeStore')

local files
local function memoryBackend()
  files = {}
  return {
    read = function(path) return files[path] end,
    write = function(path, data) files[path] = data; return true end,
    list = function(dir)
      local out = {}
      for path in pairs(files) do
        if path:sub(1, #dir) == dir then out[#out + 1] = path end
      end
      table.sort(out)
      return out
    end,
    remove = function(path) files[path] = nil end,
  }
end

local function route(id, name)
  return {
    format = 1, id = id, name = name, type = 'sprint', laps = 1,
    checkpoints = { { lat = 1, lon = 2, alt = 3, width = 8 },
              { lat = 1.001, lon = 2, alt = 3, width = 8 } },
  }
end

describe('routes', function()
  before_each(function() store.setBackend(memoryBackend()) end)

  it('saves, lists, renames and deletes', function()
    assert.is_true((store.saveRoute(route('aaaa0001', 'One'))))
    assert.is_true((store.saveRoute(route('aaaa0002', 'Two'))))
    assert.equal(2, #store.listRoutes())
    assert.is_true((store.renameRoute('aaaa0001', 'Uno')))
    assert.equal('Uno', store.loadRoute('aaaa0001').name)
    store.recordRun('aaaa0001', { vehicle = 'etk800', total = 10, splits = { 10 }, date = 'd' })
    store.deleteRoute('aaaa0001')
    assert.is_nil(store.loadRoute('aaaa0001'))
    assert.is_nil(files['settings/earthTimeTrial/times/aaaa0001.json'])
    assert.equal(1, #store.listRoutes())
  end)

  it('rejects bad routes and bad ids', function()
    local r = route('aaaa0003', 'Bad')
    r.checkpoints[2] = nil
    assert.is_false((store.saveRoute(r)))
    assert.is_false((store.saveRoute(route('../evil', 'x'))))
    assert.is_nil(store.loadRoute('../evil'))
  end)

  it('gives every checkpoint a heading, 0 by default', function()
    local r = route('aaaa0004', 'Headings')
    r.checkpoints[1].heading = 36.0
    r.checkpoints[2].heading = nil            -- an older route: no heading
    assert.is_true((store.saveRoute(r)))
    local back = store.loadRoute('aaaa0004')
    assert.equal(36.0, back.checkpoints[1].heading)
    assert.equal(0, back.checkpoints[2].heading)
    assert.equal(0, store.listRoutes()[1].checkpoints[2].heading)
  end)

  it('wraps headings into 0..360 and rejects ones that are not numbers', function()
    assert.equal(0, store.normalHeading(nil))
    assert.equal(210, store.normalHeading(210))
    assert.equal(359, store.normalHeading(359))
    assert.equal(0, store.normalHeading(360))
    assert.equal(350, store.normalHeading(-10))
    assert.equal(10, store.normalHeading(370))
    assert.is_nil(store.normalHeading('north'))
    assert.is_nil(store.normalHeading(0 / 0))
    local r = route('aaaa0005', 'Bad heading')
    r.checkpoints[1].heading = 'north'
    assert.is_false((store.saveRoute(r)))
  end)

  it('makes 8-digit hex ids', function()
    assert.truthy(store.newId():match('^%x%x%x%x%x%x%x%x$'))
  end)
end)

describe('times', function()
  before_each(function() store.setBackend(memoryBackend()) end)

  it('keeps the best per vehicle', function()
    local t = store.loadTimes('aaaa0001')
    assert.is_true((store.applyRun(t, { vehicle = 'a', total = 20, splits = { 20 } })))
    assert.is_false((store.applyRun(t, { vehicle = 'a', total = 25, splits = { 25 } })))
    local pb, prev = store.applyRun(t, { vehicle = 'a', total = 18, splits = { 18 } })
    assert.is_true(pb)
    assert.equal(20, prev.total)
    assert.is_true((store.applyRun(t, { vehicle = 'b', total = 40, splits = { 40 } })))
    assert.equal(18, t.best.a.total)
    assert.equal(40, t.best.b.total)
  end)

  it('keeps the fastest lap per vehicle, apart from the best run', function()
    local t = store.loadTimes('aaaa0001')
    local _, _, lapPB, prevLap = store.applyRun(t, { vehicle = 'a', total = 100, splits = {}, bestLap = 33 })
    assert.is_true(lapPB); assert.is_nil(prevLap)
    -- a slower run with a faster lap: not a best run, but a best lap
    local pb, _, lapPB2, prevLap2 = store.applyRun(t, { vehicle = 'a', total = 105, splits = {}, bestLap = 31 })
    assert.is_false(pb)
    assert.is_true(lapPB2)
    assert.equal(33, prevLap2.time)
    assert.equal(31, t.bestLap.a.time)
    assert.equal(100, t.best.a.total)
    -- a slower lap leaves it alone
    local _, _, lapPB3 = store.applyRun(t, { vehicle = 'a', total = 99, splits = {}, bestLap = 32 })
    assert.is_false(lapPB3)
    assert.equal(31, t.bestLap.a.time)
  end)

  it('ignores a missing best lap in older times files, and sprints', function()
    local t = { format = 1, routeId = 'aaaa0001', best = { a = { total = 90, splits = {} } }, history = {} }
    local pb, prev, lapPB, prevLap = store.applyRun(t, { vehicle = 'a', total = 95, splits = {}, bestLap = 30 })
    assert.is_false(pb); assert.equal(90, prev.total)
    assert.is_true(lapPB); assert.is_nil(prevLap)
    -- a sprint has no laps: nothing about laps changes
    local _, _, lapPB2, prevLap2 = store.applyRun(t, { vehicle = 'b', total = 50, splits = {} })
    assert.is_false(lapPB2); assert.is_nil(prevLap2)
    assert.is_nil(t.bestLap.b)
  end)

  it('caps the history', function()
    local t = store.loadTimes('aaaa0001')
    for i = 1, store.HISTORY_CAP + 10 do store.applyRun(t, { vehicle = 'a', total = 100 - i, splits = {} }) end
    assert.equal(store.HISTORY_CAP, #t.history)
    assert.equal(100 - store.HISTORY_CAP - 10, t.history[1].total)
  end)

  it('records runs to disk', function()
    store.recordRun('aaaa0001', { vehicle = 'a', total = 30, splits = { 30 } })
    assert.equal(30, store.bestFor('aaaa0001', 'a').total)
  end)
end)
