local geo = require('earthTimeTrial/geo')
local recorder = require('earthTimeTrial/recorder')

describe('recorder', function()
  it('adds a checkpoint at the car', function()
    local r = recorder.new()
    local g = r:addFromCar({ lat = 43.1, lon = 7.2, alt = 500, heading = 370 })
    assert.equal(43.1, g.lat)
    assert.equal(10, g.heading)   -- the car's heading (370), in range
    assert.equal(8, g.width)
  end)

  it('refuses the free camera', function()
    local r = recorder.new()
    local g, err = r:addFromCar({ lat = 1, lon = 2, alt = 0, camera = true })
    assert.is_nil(g)
    assert.truthy(err)
  end)

  it('rounds the car heading to 0.1 and keeps it under 360', function()
    local r = recorder.new()
    assert.equal(36.1, r:addFromCar({ lat = 1, lon = 2, alt = 0, heading = 36.06 }).heading)
    assert.equal(0, r:addFromCar({ lat = 1, lon = 2, alt = 0, heading = 359.97 }).heading)
    assert.equal(0, r:addFromCar({ lat = 1, lon = 2, alt = 0 }).heading)   -- no heading given
  end)

  it('will not add the start from the GPS', function()
    local r = recorder.new()
    local g, err = r:addFromGps({ lat = 43.2, lon = 7.3 })
    assert.is_nil(g)
    assert.truthy(err:find('car'))
    assert.equal(0, #r.checkpoints)
  end)

  it('adds a GPS checkpoint after the start, with no altitude or heading yet', function()
    local r = recorder.new()
    r:addFromCar({ lat = 43.1, lon = 7.2, alt = 500, heading = 90 })
    local g = r:addFromGps({ lat = 43.2, lon = 7.3 })
    assert.equal(0, g.heading)
    assert.is_true(g.fromGps)                      -- the app warns to test drive the route
    assert.equal(43.2, g.lat)
    assert.is_true(g.needsAlt)
    assert.is_nil(g.alt)
  end)

  it('needs a GPS destination', function()
    local r = recorder.new()
    r:addFromCar({ lat = 43.1, lon = 7.2, alt = 500, heading = 90 })
    local g, err = r:addFromGps(nil)
    assert.is_nil(g)
    assert.truthy(err:find('world map'))
  end)

  it('clamps widths', function()
    local r = recorder.new()
    r:addFromCar({ lat = 1, lon = 2, alt = 0 })
    r:setWidth(1, 1000)
    assert.equal(recorder.MAX_WIDTH, r.checkpoints[1].width)
  end)

  it('builds sprints and circuits', function()
    local r = recorder.new()
    assert.is_nil((r:build({ name = 'x' })))
    r:addFromCar({ lat = 1, lon = 2, alt = 0 })
    r:addFromCar({ lat = 1.001, lon = 2, alt = 0 })
    assert.is_nil((r:build({ name = '  ' })))
    local sprint = r:build({ name = ' Hill ', id = 'abcd0001' })
    assert.equal('Hill', sprint.name)
    assert.equal('sprint', sprint.type)
    assert.equal(1, sprint.cpType)   -- Simple, unless asked for
    assert.is_nil(sprint.laps)
    assert.equal(0, sprint.checkpoints[1].heading)
    -- a circuit needs three checkpoints to go round
    local none, err = r:build({ name = 'Loop', circuit = true, id = 'abcd0002' })
    assert.is_nil(none); assert.truthy(err:find('three') or err:find('3'))
    assert.is_false(r:canCircuit())
    r:addFromGps({ lat = 1.002, lon = 2.001 })
    assert.is_true(r:canCircuit())
    local circuit = r:build({ name = 'Loop', circuit = true, id = 'abcd0002' })
    assert.equal('circuit', circuit.type)
    assert.is_nil(circuit.laps)   -- hot lapping: no lap count
  end)

  it('saves the route\'s estimated distance, a circuit\'s round the lap', function()
    local r = recorder.new()
    r:addFromCar({ lat = 0, lon = 0, alt = 0 })
    r:addFromCar({ lat = 0.001, lon = 0, alt = 0 })
    r:addFromGps({ lat = 0.001, lon = 0.001 })
    local leg = geo.distance(0, 0, 0.001, 0)            -- about 111 m
    local sprint = r:build({ name = 'S', id = 'abcd0001' })
    assert.near(leg * 2, sprint.estimatedDistance, 1)
    assert.equal(math.floor(sprint.estimatedDistance), sprint.estimatedDistance)   -- whole metres
    local circuit = r:build({ name = 'C', circuit = true, id = 'abcd0002' })
    assert.near(leg * 2 + geo.distance(0.001, 0.001, 0, 0), circuit.estimatedDistance, 1)
  end)

  it('keeps when the route was last driven through an edit', function()
    local route = { id = 'abcd0001', name = 'S', type = 'sprint', lastDriven = '2026-11-20T10:00:00Z',
                    checkpoints = { { lat = 0, lon = 0, alt = 0 }, { lat = 0.001, lon = 0, alt = 0 } } }
    local r = recorder.fromRoute(route)
    assert.equal('2026-11-20T10:00:00Z', r:build({ name = 'S', id = route.id, lastDriven = route.lastDriven }).lastDriven)
  end)

  it('waits for a new GPS destination before adding from the GPS again', function()
    local r = recorder.new()
    r:addFromCar({ lat = 1, lon = 2, alt = 0, heading = 90 })
    local gps = { lat = 1.10000001, lon = 2.2 }
    assert.is_false(r:hasGpsPoint(gps))
    assert.truthy(r:addFromGps(gps))
    assert.is_true(r:hasGpsPoint(gps))
    local none, err = r:addFromGps(gps)
    assert.is_nil(none); assert.truthy(err:find('new destination'))
    assert.truthy(r:addFromGps({ lat = 1.2, lon = 2.2 }))    -- a new one is fine
    r:remove(2)                                              -- removing it frees it again
    assert.is_false(r:hasGpsPoint(gps))
  end)

  it('moves a checkpoint to the car, a GPS point or typed coordinates', function()
    local r = recorder.new()
    r:addFromCar({ lat = 1, lon = 2, alt = 10, heading = 90 })
    r:addFromGps({ lat = 1.1, lon = 2 })
    -- CP 1 to the car: a height and the car's heading, no longer from the GPS
    local g = r:replace(2, recorder.pointFromCar({ lat = 1.2, lon = 2.1, alt = 50, heading = 45 }))
    assert.equal(1.2, g.lat); assert.equal(50, g.alt); assert.equal(45, g.heading)
    assert.is_nil(g.needsAlt); assert.is_nil(g.fromGps)
    assert.equal(r.checkpoints[2], g)
    assert.equal(recorder.DEFAULT_WIDTH, g.width)
    -- the start to typed coordinates: no height yet, but it keeps its heading
    local s = r:replace(1, recorder.pointFromText('1.05', '2.05'))
    assert.equal(1.05, s.lat); assert.is_true(s.needsAlt); assert.equal(90, s.heading)
    -- not a place
    assert.is_nil((recorder.pointFromText('91', '2')))
    assert.is_nil((recorder.pointFromText('x', '2')))
    assert.is_nil(r:replace(9, recorder.pointFromText(1, 2)))
  end)

  it('takes a height and heading typed in (Advanced), the start too', function()
    local r = recorder.new()
    r:addFromCar({ lat = 1, lon = 2, alt = 10, heading = 90 })
    local p = recorder.pointFromText(1.01, 2.01)
    assert.is_true(recorder.setPointField(p, 'alt', '123.456'))
    assert.is_true(recorder.setPointField(p, 'heading', '-10'))
    local s = r:replace(1, p)
    assert.equal(123.46, s.alt); assert.is_nil(s.needsAlt)
    assert.equal(350, s.heading)                 -- typed: used even on a typed point
    assert.is_true(recorder.setPointField(p, 'alt', ''))
    assert.is_true(p.needsAlt); assert.is_nil(p.alt)
    assert.is_nil((recorder.setPointField(p, 'alt', 'high')))
    assert.is_nil((recorder.setPointField(p, 'heading', 'north')))
    -- the width, within limits
    assert.is_true(recorder.setPointField(p, 'width', '12.34'))
    assert.equal(12.3, r:replace(1, p).width)
    assert.is_nil((recorder.setPointField(p, 'width', '1')))
    assert.is_nil((recorder.setPointField(p, 'width', '100')))
  end)

  it('nudges a gate\'s draft: turned from the gate\'s heading, moved, wider, higher', function()
    local p = { lat = 43.97, lon = 7.39, alt = 100, heading = 0, width = 8 }
    -- turned from the heading the gate shows until one is set, wrapping round
    assert.is_true(recorder.nudgePoint(p, 'heading', -0.1, 90))
    assert.equal(89.9, p.heading); assert.is_true(p.headingSet)
    assert.is_true(recorder.nudgePoint(p, 'heading', 0.2, 10))   -- (its own now)
    assert.equal(90.1, p.heading)
    p.heading = 359.95
    assert.is_true(recorder.nudgePoint(p, 'heading', 0.1))
    assert.near(0.1, p.heading, 1e-9)
    -- moved the way it faces (east, as turned), then to its right (south)
    p.heading = 90
    local lat0, lon0 = p.lat, p.lon
    assert.is_true(recorder.nudgePoint(p, 'forward', 1))
    assert.near(1, geo.distance(lat0, lon0, p.lat, p.lon), 0.02)
    assert.near(90, geo.bearing(lat0, lon0, p.lat, p.lon), 0.5)
    local lat1, lon1 = p.lat, p.lon
    assert.is_true(recorder.nudgePoint(p, 'right', 1))
    assert.near(180, geo.bearing(lat1, lon1, p.lat, p.lon), 0.5)
    -- back: the other way; with no heading of its own, from the gate's
    local q = { lat = 43.97, lon = 7.39, heading = 0 }
    assert.is_true(recorder.nudgePoint(q, 'forward', -1, 30))
    assert.near(210, geo.bearing(43.97, 7.39, q.lat, q.lon), 0.5)
    -- the width kept within its limits
    p.width = recorder.MAX_WIDTH - 0.05
    assert.is_true(recorder.nudgePoint(p, 'width', 0.1))
    assert.equal(recorder.MAX_WIDTH, p.width)
    p.width = recorder.MIN_WIDTH
    assert.is_true(recorder.nudgePoint(p, 'width', -0.1))
    assert.equal(recorder.MIN_WIDTH, p.width)
    -- higher, but not without a height yet
    assert.is_true(recorder.nudgePoint(p, 'alt', 0.1))
    assert.equal(100.1, p.alt)
    p.alt, p.needsAlt = nil, true
    assert.is_nil((recorder.nudgePoint(p, 'alt', 0.1)))
    assert.is_nil((recorder.nudgePoint(p, 'sideways', 1)))
  end)

  it('tells when an edit\'s draft differs from its checkpoint', function()
    local g = { lat = 43.97, lon = 7.39, alt = 100, heading = 0, width = 8 }
    local p = { lat = g.lat, lon = g.lon, alt = g.alt, heading = g.heading, width = g.width }
    assert.is_false(recorder.pointDiffers(p, g, 90))
    -- turned and back: the same as the gate shows it (90 along the route)
    assert.is_true(recorder.nudgePoint(p, 'heading', 0.1, 90))
    assert.is_true(recorder.pointDiffers(p, g, 90))
    assert.is_true(recorder.nudgePoint(p, 'heading', -0.1, 90))
    assert.is_false(recorder.pointDiffers(p, g, 90))
    -- moved, wider, higher
    for _, step in ipairs({ { 'forward', 0.1 }, { 'width', 0.1 }, { 'alt', 0.1 } }) do
      local q = { lat = g.lat, lon = g.lon, alt = g.alt, heading = g.heading, width = g.width }
      assert.is_true(recorder.nudgePoint(q, step[1], step[2], 90))
      assert.is_true(recorder.pointDiffers(q, g, 90))
    end
  end)

  it('loads a saved route to edit, and builds it back the same', function()
    local route = { format = 1, id = 'abcd0001', name = 'Loop', type = 'circuit', createdAt = 'x',
      checkpoints = { { lat = 1, lon = 2, alt = 10, heading = 90, width = 8 },
                      { lat = 1.1, lon = 2, alt = 11, heading = 0, width = 12 },
                      { lat = 1.2, lon = 2.1, heading = 0, width = 8, needsAlt = true } } }
    local r = recorder.fromRoute(route)
    assert.equal('Loop', r.form.name); assert.is_true(r.form.circuit)
    assert.equal(3, #r.checkpoints); assert.equal(12, r.checkpoints[2].width)
    assert.is_true(r.checkpoints[3].fromGps)        -- no altitude yet: the test drive warning
    r.checkpoints[1].lat = 5                         -- a copy: the route itself is untouched
    assert.equal(1, route.checkpoints[1].lat)
    r.checkpoints[1].lat = 1
    assert.is_false(r:changesCourse(route, true))   -- as saved
    assert.is_true(r:changesCourse(route, false))   -- now a sprint
    r.checkpoints[2].alt = 99
    assert.is_false(r:changesCourse(route, true))   -- an altitude doesn't count
    r.checkpoints[2].width = 9
    assert.is_true(r:changesCourse(route, true))
    r.checkpoints[2].width = 12
    r:remove(3)
    assert.is_true(r:changesCourse(route, true))
    r.checkpoints[3] = recorder.fromRoute(route).checkpoints[3]
    local back = r:build({ name = 'Loop', circuit = true, id = route.id })
    assert.equal('circuit', back.type); assert.equal(90, back.checkpoints[1].heading)
    assert.is_true(back.checkpoints[3].needsAlt)
  end)

  it('puts a GPS point where it was moved to, still waiting for a new destination', function()
    local r = recorder.new()
    r:addFromCar({ lat = 1, lon = 2, alt = 0, heading = 90 })
    local gps = { lat = 1.1, lon = 2.2 }
    local g = r:addFromGps(gps, { lat = 1.1001, lon = 2.2 })   -- moved onto the road
    assert.equal(1.1001, g.lat)
    assert.is_true(r:hasGpsPoint(gps))                          -- the destination itself counts
    assert.is_nil(r:build({ name = 'x', id = 'abcd0001' }).checkpoints[2].src)   -- not saved
  end)

  it('removes any checkpoint, the later ones moving up; the start only last', function()
    local r = recorder.new()
    r:addFromCar({ lat = 1, lon = 2, alt = 0, heading = 90 })
    r:addFromGps({ lat = 1.1, lon = 2 })
    r:addFromGps({ lat = 1.2, lon = 2 })
    r:addFromGps({ lat = 1.3, lon = 2 })
    assert.is_nil((r:remove(1)))               -- the start, with others after it
    assert.equal(4, #r.checkpoints)
    assert.equal(1.1, r:remove(2).lat)
    assert.equal(3, #r.checkpoints)
    assert.equal(1.2, r.checkpoints[2].lat)    -- renumbered: was 3, now 2
    assert.equal(1.3, r.checkpoints[3].lat)
    assert.is_nil(r:remove(9))
    r:remove(3); r:remove(2)
    assert.equal(1, r:remove(1).lat)           -- now it's the only one
    assert.equal(0, #r.checkpoints)
  end)
end)

describe('differsFrom (Save disabled until something changes)', function()
  local route = { name = 'R', type = 'sprint', checkpoints = {
    { lat = 1, lon = 2, alt = 10, heading = 90, width = 8 },
    { lat = 1.1, lon = 2, heading = 0, width = 8, needsAlt = true } } }

  it('is false as loaded, true for any checkpoint change, an altitude or heading included', function()
    local r = recorder.fromRoute(route)
    assert.is_false(r:differsFrom(route))
    r.checkpoints[1].alt = 11
    assert.is_true(r:differsFrom(route))
    r = recorder.fromRoute(route); r.checkpoints[2].heading = 45
    assert.is_true(r:differsFrom(route))
    r = recorder.fromRoute(route); r.checkpoints[2].width = 9
    assert.is_true(r:differsFrom(route))
    r = recorder.fromRoute(route); r:remove(2)
    assert.is_true(r:differsFrom(route))
  end)
end)

describe('gates (cpType 2)', function()
  local routeStore = require('earthTimeTrial/routeStore')
  local GATES = routeStore.CP_GATES

  -- the start from the car facing east, then two GPS checkpoints: north, then east
  local function made()
    local r = recorder.new()
    r:addFromCar({ lat = 1, lon = 2, alt = 0, heading = 90 })
    r:addFromGps({ lat = 1.01, lon = 2 })
    r:addFromGps({ lat = 1.01, lon = 2.01 })
    return r
  end

  it('gives a GPS checkpoint the bearing from the checkpoint before it', function()
    local r = made()
    local route = r:build({ name = 'G', id = 'abcd0001', cpType = GATES })
    assert.equal(GATES, route.cpType)
    assert.equal(90, route.checkpoints[1].heading)                 -- the car's
    assert.near(0, route.checkpoints[2].heading % 360, 0.2)          -- north from the start
    assert.near(90, route.checkpoints[3].heading, 0.2)              -- east from checkpoint 1
  end)

  it('keeps a heading set by hand, and leaves Simple routes as they are', function()
    local r = made()
    r.checkpoints[2].heading, r.checkpoints[2].headingSet = 45, true
    local route = r:build({ name = 'G', id = 'abcd0001', cpType = GATES })
    assert.equal(45, route.checkpoints[2].heading)
    local simple = made():build({ name = 'S', id = 'abcd0002' })
    assert.equal(0, simple.checkpoints[2].heading)
  end)

  it('counts the kind of checkpoint, and with gates every heading, as a course change', function()
    local r = made()
    local saved = r:build({ name = 'G', id = 'abcd0001', cpType = GATES })
    local e = recorder.fromRoute(saved)
    assert.is_false(e:changesCourse(saved, false))
    assert.is_true(e:changesCourse(saved, false, 1))               -- back to Simple
    e.checkpoints[3].heading, e.checkpoints[3].headingSet = 10, true
    assert.is_true(e:changesCourse(saved, false))
  end)
end)

describe('making a circuit\'s checkpoint the start', function()
  -- start, then 1 north of it, 2 to the north-east, 3 east (placed from the GPS: no heading)
  local function circuit()
    return recorder.fromRoute({ type = 'circuit', checkpoints = {
      { lat = 43.0, lon = 7.0, alt = 10, heading = 90, width = 8 },
      { lat = 43.01, lon = 7.0, alt = 10, heading = 45, width = 8 },
      { lat = 43.01, lon = 7.01, alt = 10, heading = 0, width = 8 },
      { lat = 43.0, lon = 7.01, alt = 10, heading = 0, width = 8 },
    } })
  end
  local function order(r)
    local out = {}
    for i, g in ipairs(r.checkpoints) do out[i] = g.lat .. ',' .. g.lon end
    return table.concat(out, ' ')
  end

  it('turns the loop round so it comes first, the same way round', function()
    local r = circuit()
    assert.is_not_nil(r:makeStart(3))
    assert.equal('43.01,7.01 43,7.01 43,7 43.01,7', order(r))
  end)

  it('keeps a heading placed from the car', function()
    local r = circuit()
    r:makeStart(2)
    assert.equal(45, r.checkpoints[1].heading)
  end)

  it('points one without a heading towards the next checkpoint', function()
    local r = circuit()
    r:makeStart(3)   -- next: 3, due south of it
    assert.near(180, r.checkpoints[1].heading, 0.1)
    r = circuit()
    r:makeStart(4)   -- next: the old start, due west
    assert.near(270, r.checkpoints[1].heading, 0.1)
  end)

  it('changes the course, so saving clears the times and map', function()
    local route = { type = 'circuit', checkpoints = circuit().checkpoints }
    local r = circuit()
    r:makeStart(2)
    assert.is_true(r:changesCourse(route, true))
  end)

  it('does nothing for the start itself or one that isn\'t there', function()
    local r = circuit()
    local before = order(r)
    assert.is_nil(r:makeStart(1)); assert.is_nil(r:makeStart(9))
    assert.equal(before, order(r))
  end)

  it('gives new checkpoints the default width it was made with, keeping a route\'s own', function()
    local w = recorder.DEFAULT_WIDTH + 4
    local r = recorder.new({ defaultWidth = w })
    assert.equal(w, r:addFromCar({ lat = 1, lon = 2, alt = 0 }).width)
    local route = { name = 'x', type = 'sprint', checkpoints = { { lat = 1, lon = 2, alt = 0, width = 10 }, { lat = 1, lon = 3, alt = 0 } } }
    local e = recorder.fromRoute(route, { defaultWidth = w })
    assert.equal(10, e.checkpoints[1].width)
    assert.equal(recorder.DEFAULT_WIDTH, e.checkpoints[2].width)   -- (none saved: the app's default)
    assert.equal(w, e:addFromCar({ lat = 1, lon = 4, alt = 0 }).width)
  end)
end)

describe('inserting a checkpoint on the leg the car is on', function()
  -- three checkpoints 1 km apart along a line north
  local function three()
    local r = recorder.new()
    for k = 0, 2 do r:addFromCar({ lat = geo.destination(43, 7, 0, k * 1000), lon = 7, alt = 0, heading = 0 }) end
    for k = 0, 2 do r.checkpoints[k + 1].lon = 7 end
    return r
  end
  local function at(dist, east)
    local lat, lon = geo.destination(43, 7, 0, dist)
    if east then lat, lon = geo.destination(lat, lon, 90, east) end
    return lat, lon
  end

  it('finds the leg the car is on, along it or off to the side', function()
    local r = three()
    assert.equal(1, r:insertionLeg(at(300)))
    assert.equal(2, r:insertionLeg(at(1700, 100)))
  end)

  it('finds none too far off the leg, inside a checkpoint, or with one checkpoint', function()
    local r = three()
    assert.is_nil(r:insertionLeg(at(500, 2000)))
    assert.is_nil(r:insertionLeg(at(1000)))
    local one = recorder.new()
    one:addFromCar({ lat = 43, lon = 7, alt = 0 })
    assert.is_nil(one:insertionLeg(at(300)))
  end)

  it('finds none past a sprint\'s last checkpoint, and not the leg before just past one', function()
    local r = three()
    assert.is_nil(r:insertionLeg(at(2000 + recorder.INSERT_CLEAR * 2)))
    -- the road turns at checkpoint 2: just past it, off the line, the leg ahead
    local lat, lon = geo.destination(r.checkpoints[2].lat, 7, 60, recorder.INSERT_CLEAR * 3)
    assert.equal(2, r:insertionLeg(lat, lon))
  end)

  it('takes a circuit\'s last leg, back to the start, only for a circuit', function()
    -- start, 1 km north, then 1 km east: the closing leg runs back south-west
    local r = recorder.new()
    local nLat = geo.destination(43, 7, 0, 1000)
    local eLat, eLon = geo.destination(nLat, 7, 90, 1000)
    for _, p in ipairs({ { 43, 7 }, { nLat, 7 }, { eLat, eLon } }) do
      r:addFromCar({ lat = p[1], lon = p[2], alt = 0 })
    end
    local lat, lon = geo.destination(43, 7, 45, 707)   -- the closing leg's middle
    assert.equal(3, r:insertionLeg(lat, lon, true))
    assert.is_true(r:insertionLeg(lat, lon, false) ~= 3)
  end)

  it('just past a checkpoint, after inserting one at the car, keeps to the legs ahead', function()
    local r = three()
    local lat, lon = at(1050)   -- 50 m past checkpoint 2, on leg 2
    assert.equal(2, r:insertionLeg(lat, lon))
    r:insertFromCar(2, { lat = lat, lon = lon, alt = 0, heading = 0 })
    assert.is_nil(r:insertionLeg(lat, lon))          -- inside the new one, not back on leg 1
    assert.is_nil(r:insertionLeg(at(1050 + recorder.INSERT_CLEAR - 1)))   -- still too near it
    assert.equal(3, r:insertionLeg(at(1050 + recorder.INSERT_CLEAR + 1)))   -- on past it: the leg after it
  end)

  it('inserts at the car between the two, the later ones moving down', function()
    local r = three()
    local third = r.checkpoints[3]
    local lat, lon = at(1500)
    local g = r:insertFromCar(2, { lat = lat, lon = lon, alt = 0, heading = 0 })
    assert.equal(4, #r.checkpoints)
    assert.equal(g, r.checkpoints[3])
    assert.equal(third, r.checkpoints[4])
    assert.equal(r.defaultWidth, g.width)
  end)

  it('inserts after a circuit\'s last checkpoint only for a circuit, and not before the start', function()
    local r = three()
    local pose = { lat = 43, lon = 7.01, alt = 0 }
    assert.is_nil(r:insertFromCar(3, pose, false))
    assert.is_nil(r:insertFromCar(0, pose, true))
    assert.truthy(r:insertFromCar(3, pose, true))
    assert.equal(4, #r.checkpoints)
  end)
end)
