local orient = require('earthTimeTrial/orient')

local function p(x, y) return { x = x, y = y, z = 0 } end

-- A fake road graph: nodes {id = {x, y}}, edges {{a, b}, ...}, road half width 3 m.
local function fakeGraph(nodes, edges)
  local adj = {}
  for id in pairs(nodes) do adj[id] = {} end
  for _, e in ipairs(edges) do
    table.insert(adj[e[1]], e[2]); table.insert(adj[e[2]], e[1])
  end
  local function segDist(q, a, b)
    local dx, dy = b.x - a.x, b.y - a.y
    local t = ((q.x - a.x) * dx + (q.y - a.y) * dy) / (dx * dx + dy * dy)
    t = math.max(0, math.min(1, t))
    local cx, cy = a.x + dx * t - q.x, a.y + dy * t - q.y
    return math.sqrt(cx * cx + cy * cy)
  end
  return {
    closestRoad = function(q, r)
      local best, ba, bb
      for _, e in ipairs(edges) do
        local d = segDist(q, p(nodes[e[1]][1], nodes[e[1]][2]), p(nodes[e[2]][1], nodes[e[2]][2]))
        if d <= r and (not best or d < best) then best, ba, bb = d, e[1], e[2] end
      end
      return ba, bb, best
    end,
    node = function(id)
      local n = nodes[id]
      return n and { pos = p(n[1], n[2]), radius = 3 }
    end,
    linkCount = function(id) return #(adj[id] or {}) end,
    path = function(from, to)   -- breadth first
      local prev, queue, seen = {}, { from }, { [from] = true }
      while #queue > 0 do
        local cur = table.remove(queue, 1)
        if cur == to then
          local ids = { to }
          while prev[ids[1]] do table.insert(ids, 1, prev[ids[1]]) end
          return ids
        end
        for _, nb in ipairs(adj[cur]) do
          if not seen[nb] then seen[nb], prev[nb] = true, cur; queue[#queue + 1] = nb end
        end
      end
      return {}
    end,
  }
end

local function heading(dir) return (math.deg(math.atan2(dir.x, dir.y)) + 360) % 360 end

describe('choose', function()
  -- a straight road north-south through the start
  local straight = fakeGraph(
    { s = { 0, -200 }, a = { 0, -50 }, b = { 0, 50 }, n = { 0, 200 } },
    { { 's', 'a' }, { 'a', 'b' }, { 'b', 'n' } })

  it('faces along the road towards checkpoint 1', function()
    local dir, why = orient.choose(straight, p(0.5, 0), p(0, 0), p(0, 180))
    assert.equal('road', why)
    assert.near(0, heading(dir), 1e-6)
    local dir2 = orient.choose(straight, p(0.5, 0), p(0, 0), p(0, -180))
    assert.near(180, heading(dir2), 1e-6)
  end)

  it('follows the road even when it first leads away from checkpoint 1', function()
    -- a dead end to the south; the only way to checkpoint 1 (south-west) is
    -- north, then west, then back south
    local g = fakeGraph(
      { dead = { 0, -20 }, b = { 0, 50 }, c = { -60, 50 }, d = { -60, -40 } },
      { { 'dead', 'b' }, { 'b', 'c' }, { 'c', 'd' } })
    local dir, why = orient.choose(g, p(0, 5), p(0, 5), p(-60, -40))
    assert.equal('road', why)
    assert.near(0, heading(dir), 1e-6)   -- north, though checkpoint 1 is south-west
  end)

  it('takes the way nearer start -> checkpoint 1 when checkpoint 1 is off the map', function()
    -- checkpoint 1 far to the north-north-east, beyond any road in the graph
    local dir, why = orient.choose(straight, p(0.5, 0), p(0, 0), p(300, 2000))
    assert.equal('road', why)
    assert.near(0, heading(dir), 1e-6)
  end)

  it('faces start -> checkpoint 1 when not on a road', function()
    -- 10 m from the centre line of a road 3 m either side
    local dir, why = orient.choose(straight, p(10, 0), p(10, 0), p(110, 100))
    assert.equal('offRoad', why)
    assert.near(45, heading(dir), 1e-6)
  end)

  it('faces start -> checkpoint 1 at a junction', function()
    local g = fakeGraph(
      { s = { 0, -100 }, j = { 0, 10 }, n = { 0, 100 }, e = { 100, 10 } },
      { { 's', 'j' }, { 'j', 'n' }, { 'j', 'e' } })
    local dir, why = orient.choose(g, p(0, 0), p(0, 0), p(100, 100))
    assert.equal('junction', why)
    assert.near(45, heading(dir), 1e-6)
  end)

  it('faces start -> checkpoint 1 with no road at all', function()
    local empty = fakeGraph({}, {})
    local dir, why = orient.choose(empty, p(0, 0), p(0, 0), p(-100, 0))
    assert.equal('offRoad', why)
    assert.near(270, heading(dir), 1e-6)
  end)
end)

describe('step', function()
  it('waits for the graph to be rebuilt for the new place', function()
    local job = orient.newJob(7)
    assert.is_nil(orient.step(job, 0.5, 7))
    assert.equal('rebuilt', orient.step(job, 0.5, 8))
  end)

  it('gives up after the timeout', function()
    local job = orient.newJob(7)
    -- 0.25 s steps add up exactly: 59 of them are 14.75 s, the 60th reaches 15
    for _ = 1, 59 do assert.is_nil(orient.step(job, 0.25, 7)) end
    assert.equal('timeout', orient.step(job, 0.25, 7))
  end)
end)
