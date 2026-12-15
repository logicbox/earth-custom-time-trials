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
    writeText = function(path, text) files[path] = text; return true end,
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

  it('clears a route\'s times, keeping the route', function()
    store.saveRoute(route('aaaa0001', 'One'))
    store.recordRun('aaaa0001', { vehicle = 'etk800', total = 10, splits = { 10 }, date = 'd' })
    assert.truthy(store.fastestRunFor('aaaa0001', 'etk800'))
    assert.is_true(store.clearTimes('aaaa0001'))
    assert.is_nil(store.fastestRunFor('aaaa0001', 'etk800'))
    assert.equal('One', store.loadRoute('aaaa0001').name)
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

  it('sorts the route list five ways, either way round, the ones without a value last', function()
    local function list()
      return {
        { id = 'a', name = 'bravo', type = 'sprint', distance = 300, estimatedDistance = 5000, lastDriven = '2026-11-20T10:00:00Z' },
        { id = 'b', name = 'Alpha', type = 'circuit', distance = 100, lastDriven = '2026-11-24T09:00:00Z' },
        { id = 'c', name = 'charlie', type = 'sprint', distance = 200, estimatedDistance = 1200 },
      }
    end
    local function ids(l) local t = {} for i, r in ipairs(l) do t[i] = r.id end return table.concat(t) end
    assert.equal('bca', ids(store.sortList(list(), 'nearest')))
    assert.equal('acb', ids(store.sortList(list(), 'nearest', true)))
    assert.equal('cab', ids(store.sortList(list(), 'distance')))        -- b has none: last
    assert.equal('acb', ids(store.sortList(list(), 'distance', true)))  -- still last
    assert.equal('bac', ids(store.sortList(list(), 'lastDriven')))      -- most recent first; c never driven
    assert.equal('abc', ids(store.sortList(list(), 'lastDriven', true)))
    assert.equal('bac', ids(store.sortList(list(), 'name')))            -- case doesn't matter
    assert.equal('cab', ids(store.sortList(list(), 'name', true)))
    assert.equal('bac', ids(store.sortList(list(), 'type')))            -- circuits first; then by name
    assert.equal('acb', ids(store.sortList(list(), 'type', true)))      -- sprints first, still A to Z
    -- no car: no distances, by name
    local l = list(); for _, r in ipairs(l) do r.distance = nil end
    assert.equal('bac', ids(store.sortList(l, 'nearest')))
  end)

  it('keeps a route map in its route file', function()
    local r = route('abcd0001', 'A')
    assert.is_nil(store.routeTrace(r))
    store.setTrace(r, { length = 812, points = { { 1, 2 }, { 1.001, 2 } }, heights = { 3, 4 } })
    store.saveRoute(r)
    local t = store.routeTrace(store.loadRoute('abcd0001'))
    assert.equal(812, t.length); assert.truthy(t.recordedAt)
    -- kept through a rename
    store.renameRoute('abcd0001', 'B')
    assert.equal(812, store.routeTrace(store.loadRoute('abcd0001')).length)
    assert.is_nil(store.routeTrace({ trace = { length = 1 } }))   -- no points
  end)

  it('keeps the barriers planned along a route map, while their planner is the current one', function()
    local r = route('abcd0001', 'A')
    assert.is_nil(store.routeBarriers(r, 1))
    store.setBarriers(r, { { cp = 2, type = 'onward', lat = 1, lon = 2, alt = 3, heading = 90, count = 3 } }, 1)
    store.saveRoute(r)
    local b = store.routeBarriers(store.loadRoute('abcd0001'), 1)
    assert.equal(1, #b.sets); assert.equal('onward', b.sets[1].type); assert.truthy(b.madeAt)
    local none, why = store.routeBarriers(store.loadRoute('abcd0001'), 2)   -- a newer planner: planned again
    assert.is_nil(none); assert.equal('planned by version 1', why)
  end)

  it('uses a dev build\'s plan of the barriers only in that build, and a release\'s only in a release', function()
    local r = route('abcd0001', 'A')
    store.setBarriers(r, {}, 2, '1.4.0-48-gabc1234')
    assert.truthy(store.routeBarriers(r, 2, '1.4.0-48-gabc1234'))
    local _, why = store.routeBarriers(r, 2, '1.4.0-49-gdef5678')   -- the next test build: planned again
    assert.equal('planned by build 1.4.0-48-gabc1234', why)
    _, why = store.routeBarriers(r, 2, nil)                        -- a release
    assert.equal('planned by build 1.4.0-48-gabc1234', why)
    store.setBarriers(r, {}, 2, nil)
    assert.truthy(store.routeBarriers(r, 2, nil))
    _, why = store.routeBarriers(r, 2, '1.4.0-49-gdef5678')
    assert.equal('planned by a release', why)
  end)

  it('uses any build\'s plan by the same planner when told any build will do', function()
    local r = route('abcd0001', 'A')
    store.setBarriers(r, {}, 2, '1.4.0-48-gabc1234')
    assert.truthy(store.routeBarriers(r, 2, nil, true))              -- another build's
    store.setBarriers(r, {}, 2, nil)
    assert.truthy(store.routeBarriers(r, 2, nil, true))              -- a release's
    local _, why = store.routeBarriers(r, 3, nil, true)              -- a newer planner: planned again
    assert.equal('planned by version 2', why)
  end)

  -- TEMP migration (remove later)
  it('moves route maps from their own files into their route files', function()
    store.saveRoute(route('abcd0001', 'A'))
    store.saveRoute(route('abcd0002', 'B'))
    files[store.ROOT .. 'traces/abcd0001.json'] = { format = 1, routeId = 'abcd0001', recordedAt = 'x', length = 812,
                                                    points = { { 1, 2 }, { 1.001, 2 } } }
    assert.equal(1, store.migrateTraces())
    local t = store.routeTrace(store.loadRoute('abcd0001'))
    assert.equal(812, t.length); assert.equal('x', t.recordedAt); assert.is_nil(t.format); assert.is_nil(t.routeId)
    assert.is_nil(files[store.ROOT .. 'traces/abcd0001.json'])
    assert.is_nil(store.routeTrace(store.loadRoute('abcd0002')))
    assert.equal(0, store.migrateTraces())   -- once only
  end)

  it('gives the Route Record page its best time and every run', function()
    local times = { fastestRun = {}, history = {} }
    store.applyRun(times, { vehicle = 'a/x', name = 'Car A', total = 90, date = 'd1' })
    store.applyRun(times, { vehicle = 'b/y', name = 'Car B', total = 80, date = 'd2' })
    store.applyRun(times, { vehicle = 'a/x', name = 'Car A', total = 85, date = 'd3' })
    local r = store.recordsOf(times, false)
    assert.equal(80, r.fastest.time); assert.equal('Car B', r.fastest.name)
    assert.equal(3, #r.runs)
    assert.equal(85, r.runs[1].time); assert.equal('d3', r.runs[1].date)   -- newest first
    assert.equal('b/y', r.fastest.vehicle); assert.equal('a/x', r.runs[1].vehicle)   -- its car, to restart with
    -- a circuit: its laps
    local laps = { fastestRun = {}, history = {} }
    store.applyLap(laps, { vehicle = 'a/x', name = 'Car A', time = 61, date = 'l1' })
    store.applyLap(laps, { vehicle = 'a/x', name = 'Car A', time = 59.5, date = 'l2' })
    local c = store.recordsOf(laps, true)
    assert.equal(59.5, c.fastest.time); assert.equal(2, #c.runs); assert.equal(2, c.total)
    -- none yet
    local none = store.recordsOf({ fastestRun = {}, history = {} }, false)
    assert.is_nil(none.fastest); assert.is_nil(none.runs); assert.equal(0, none.total)
  end)

  it('turns a record key back into its car\'s config', function()
    local path, model, config = store.configPath('bastion/sport_gt_A')
    assert.equal('vehicles/bastion/sport_gt_A.pc', path)
    assert.equal('bastion', model); assert.equal('sport_gt_A', config)
    assert.equal('bastion/sport_gt_A', store.vehicleKey(path))   -- and back
    assert.is_nil(store.configPath('bastion'))
    assert.is_nil(store.configPath('a/b/c'))
    assert.is_nil(store.configPath('../x'))
    assert.is_nil(store.configPath('a\\b/c'))
    assert.is_nil(store.configPath(nil))
  end)

  it('lists and reads the import folder\'s files, and nothing outside it', function()
    files[store.IMPORT_DIR .. 'b route.json'] = { format = 1 }
    files[store.IMPORT_DIR .. 'A route.json'] = { format = 1, name = 'A' }
    files[store.IMPORT_DIR .. 'notes.txt'] = 'x'
    assert.equal('A route.json,b route.json', table.concat(store.listImports(), ','))
    assert.equal('A', store.readImport('A route.json').name)
    local r, err = store.readImport('../routes/abcd0001.json')
    assert.is_nil(r); assert.equal('Not an import file', err)
    assert.is_nil((store.readImport('..\\x.json'))); assert.is_nil((store.readImport('.hidden.json')))
    r, err = store.readImport('missing.json')
    assert.is_nil(r); assert.equal('missing.json is missing, or not valid JSON', err)
  end)

  it('gives an imported route a name no route has, counting up', function()
    assert.equal('Turini', store.uniqueName('Turini', { 'Sospel' }))
    assert.equal('Turini (2)', store.uniqueName('Turini', { 'Turini' }))
    assert.equal('turini (2)', store.uniqueName('turini', { 'Turini' }))   -- the same whatever the case
    assert.equal('Turini (4)', store.uniqueName('Turini', { 'Turini', 'Turini (2)', 'Turini (3)' }))
    assert.equal('Turini (4)', store.uniqueName('Turini (2)', { 'Turini', 'Turini (2)', 'Turini (3)' }))   -- not (2) (2)
    assert.equal('Turini (6)', store.uniqueName('Turini (5)', { 'Turini (5)' }))   -- after the highest
    assert.equal('A.b (c) (2)', store.uniqueName('A.b (c)', { 'A.b (c)' }))   -- punctuation in the name
  end)

  it('gives a route without a cpType 1 (Simple), written on its next save', function()
    store.saveRoute(route('abcd0001', 'A'))
    assert.equal(1, store.loadRoute('abcd0001').cpType)
    assert.equal(1, files[store.ROOT .. 'routes/abcd0001.json'].cpType)
    assert.equal('Simple', store.CP_TYPES[1])
    assert.equal('Gates', store.CP_TYPES[store.CP_GATES])
    local g = route('abcd0003', 'C'); g.cpType = store.CP_GATES
    assert.is_true((store.saveRoute(g)))
    local bad = #store.CP_TYPES + 1
    local r = route('abcd0002', 'B'); r.cpType = bad
    local ok, err = store.saveRoute(r)
    assert.is_false(ok); assert.equal('unknown cpType ' .. bad, err)
  end)

  it('finds the default routes, and whether there\'s a user folder yet', function()
    assert.is_false(store.userFolderExists())
    assert.equal(0, #store.listDefaults())   -- none shipped: nothing to do
    files[store.DEFAULTS_DIR .. 'Col de Turini.json'] = { format = 1, name = 'Col de Turini' }
    files[store.DEFAULTS_DIR .. 'Bridal Veil Descent, Colorado.json'] = { format = 1 }   -- any characters but folders
    assert.equal('Bridal Veil Descent, Colorado.json,Col de Turini.json', table.concat(store.listDefaults(), ','))
    assert.equal('Col de Turini', store.readDefault('Col de Turini.json').name)
    store.saveRoute(route('abcd0001', 'A'))
    assert.is_true(store.userFolderExists())
  end)

  it('makes 8-digit hex ids', function()
    assert.truthy(store.newId():match('^%x%x%x%x%x%x%x%x$'))
  end)
end)

describe('vehicleKey', function()
  it('is the model and config from the config path', function()
    assert.equal('bastion/sport_gt_A', store.vehicleKey('vehicles/bastion/sport_gt_A.pc'))
    assert.equal('bastion/sport_gt_A', store.vehicleKey('/vehicles/bastion/sport_gt_A.pc'))
    assert.equal('pickup/base', store.vehicleKey('vehicles/pickup/base.pc'))
  end)
  it('keeps same-named configs of different models apart', function()
    assert.is_true(store.vehicleKey('vehicles/pickup/base.pc') ~= store.vehicleKey('vehicles/van/base.pc'))
  end)
  it('is nil for a setup that is not a saved config', function()
    assert.is_nil(store.vehicleKey(nil))
    assert.is_nil(store.vehicleKey({ parts = {} }))
    assert.is_nil(store.vehicleKey('{"parts":{}}'))
    assert.is_nil(store.vehicleKey('vehicles/bastion/'))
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
    assert.equal(18, t.fastestRun.a.total)
    assert.equal(40, t.fastestRun.b.total)
  end)

  it('saves each hot lap: history and the lap record', function()
    local t = store.loadTimes('aaaa0001')
    local rec, prev = store.applyLap(t, { vehicle = 'a', time = 33, date = 'd1' })
    assert.is_true(rec); assert.is_nil(prev)
    local rec2, prev2 = store.applyLap(t, { vehicle = 'a', time = 35, date = 'd2' })
    assert.is_false(rec2); assert.equal(33, prev2.time)
    local rec3 = store.applyLap(t, { vehicle = 'a', time = 31, date = 'd3' })
    assert.is_true(rec3)
    assert.equal(31, store.lapRecord(t, 'a').time)
    -- every lap is in the history, newest first, and no best run is made
    assert.equal(3, #t.history)
    assert.equal(31, t.history[1].lap); assert.equal(33, t.history[3].lap)
    assert.is_nil(t.fastestRun.a)
    -- per vehicle
    assert.is_true((store.applyLap(t, { vehicle = 'b', time = 50 })))
    assert.equal(31, store.lapRecord(t, 'a').time)
  end)

  it('treats an older times file without lap records as having none', function()
    local t = { format = 1, routeId = 'aaaa0001', fastestRun = { a = { total = 90, splits = {} } }, history = {} }
    assert.is_nil(store.lapRecord(t, 'a'))
    local rec, prev = store.applyLap(t, { vehicle = 'a', time = 30 })
    assert.is_true(rec); assert.is_nil(prev)
    assert.equal(90, t.fastestRun.a.total)
  end)

  it('writes each lap to disk as it is recorded', function()
    store.recordLap('aaaa0001', { vehicle = 'a', time = 40 })
    assert.equal(40, store.lapRecordFor('aaaa0001', 'a').time)
    store.recordLap('aaaa0001', { vehicle = 'a', time = 38 })
    assert.equal(38, store.lapRecordFor('aaaa0001', 'a').time)
    assert.equal(2, #store.loadTimes('aaaa0001').history)
  end)

  it('keeps the readable vehicle name with records and history', function()
    local t = store.loadTimes('aaaa0001')
    store.applyRun(t, { vehicle = 'bastion/sport_gt_A', name = 'Bastion Sport GT (A)', total = 90, splits = {} })
    assert.equal('Bastion Sport GT (A)', t.fastestRun['bastion/sport_gt_A'].name)
    assert.equal('Bastion Sport GT (A)', t.history[1].name)
    store.applyLap(t, { vehicle = 'bastion/sport_gt_A', name = 'Bastion Sport GT (A)', time = 30 })
    assert.equal('Bastion Sport GT (A)', t.fastestLap['bastion/sport_gt_A'].name)
    assert.equal('Bastion Sport GT (A)', t.history[1].name)
  end)

  it('keeps every run, and lists the newest on the Route Record page', function()
    local t = store.loadTimes('aaaa0001')
    local n = store.RECORDS_SHOWN + 10
    for i = 1, n do store.applyRun(t, { vehicle = 'a', total = 1000 - i, splits = {} }) end
    assert.equal(n, #t.history)
    local r = store.recordsOf(t, false)
    assert.equal(store.RECORDS_SHOWN, #r.runs)
    assert.equal(1000 - n, r.runs[1].time)   -- the newest
    assert.equal(n, r.total)   -- every run counted, not only those listed
  end)

  it('records runs to disk', function()
    store.recordRun('aaaa0001', { vehicle = 'a', total = 30, splits = { 30 } })
    assert.equal(30, store.fastestRunFor('aaaa0001', 'a').total)
  end)
end)

describe('saving an export to a file', function()
  before_each(function() store.setBackend(memoryBackend()) end)

  it('names it after the route, made safe for a file name', function()
    assert.equal('Col de Turini', store.fileNameFor('Col de Turini'))
    assert.equal('A-B- C-', store.fileNameFor('A/B: C?'))
    assert.equal('Hidden', store.fileNameFor('..Hidden. '))
    assert.equal('route', store.fileNameFor('...'))
    assert.equal(store.FILE_NAME_MAX, #store.fileNameFor(string.rep('x', store.FILE_NAME_MAX + 20)))
  end)

  it('writes the text as it is in the export folder, never overwriting', function()
    assert.equal('Col de Turini.json', store.saveExport('Col de Turini', '{ "a": 1 }'))
    assert.equal('{ "a": 1 }', files[store.EXPORT_DIR .. 'Col de Turini.json'])
    assert.equal('Col de Turini (2).json', store.saveExport('Col de Turini', '{}'))
    assert.equal('col de turini (3).json', store.saveExport('col de turini', '{}'))   -- (case doesn't make it new)
  end)

  it('saves nothing without text', function()
    local file, err = store.saveExport('One', '')
    assert.is_nil(file); assert.equal('Nothing to save', err)
  end)
end)

describe('the import folder', function()
  it('is made on load if it isn\'t there', function()
    local made
    local b = memoryBackend()
    b.makeDir = function(dir) made = dir end
    store.setBackend(b)
    store.ensureImportDir()
    assert.equal((store.IMPORT_DIR:gsub('/$', '')), made)
  end)
end)

describe('an imported file', function()
  before_each(function() store.setBackend(memoryBackend()) end)

  it('is deleted from the import folder', function()
    files[store.IMPORT_DIR .. 'Col de Turini.json'] = { name = 'x' }
    assert.is_true(store.removeImport('Col de Turini.json'))
    assert.is_nil(files[store.IMPORT_DIR .. 'Col de Turini.json'])
  end)

  it('only by a name inside the folder', function()
    files[store.ROOT .. 'settings.json'] = {}
    assert.is_false(store.removeImport('../settings.json'))
    assert.is_not_nil(files[store.ROOT .. 'settings.json'])
  end)
end)
