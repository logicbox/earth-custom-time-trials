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
    gates = { { lat = 1, lon = 2, alt = 3, heading = 0, width = 12 },
              { lat = 1.001, lon = 2, alt = 3, heading = 0, width = 12 } },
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
    r.gates[2] = nil
    assert.is_false((store.saveRoute(r)))
    assert.is_false((store.saveRoute(route('../evil', 'x'))))
    assert.is_nil(store.loadRoute('../evil'))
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
