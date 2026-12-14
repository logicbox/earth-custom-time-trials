-- barriers: concrete arrow barriers across the roads a driver could run on
-- into at a sharp turn (experimental). At a checkpoint by a road junction,
-- the turn is measured on the roads themselves (the game's road graph): the
-- road the route arrives on and the one it leaves on. If it turns by TURN_MIN
-- degrees or more, the roads straight on and between it and the road taken
-- get a row of barriers across the mouth, facing the junction, its arrows
-- pointing the way the route turns. Roads off to the other side (more than
-- FAR_SIDE degrees from straight on) are left open: nobody runs on into them.
-- With no road straight on (the head of a T), a row stands straight ahead,
-- past the far side of the road turned onto.
--
-- The junction is found by shape, not by how the graph's nodes are linked
-- (BeamNG.Earth's streets don't always share a node where they meet): its
-- centre is a node with three or more links near the checkpoint if there is
-- one, else the checkpoint; the roads leaving it are where the graph's pieces
-- that come near the centre cross a circle round it, grouped by direction.
--
-- The barrier is the game's own /art/shapes/race/s_concrete_arrow_barrier.dae
-- (RESEARCH.md, Props): unturned its faces look along y, and from the -y side
-- its arrows point to +x; turned 180 degrees they point the other way.
--
-- Barriers are TSStatic objects, solid. A static made mid-game only collides
-- after be:reloadCollision(), which rebuilds the whole world's collision, so
-- changes are batched: one rebuild once nothing has changed for REBUILD_AFTER
-- seconds (a removed or moved barrier would otherwise leave its old collision
-- behind).
--
-- Where the turns are: with the route's map (the line its first clean run
-- drove), every turn of it sharper than TURN_MIN, at a checkpoint or between
-- two, where it met the roads; without one, each checkpoint, the turn worked
-- out from the checkpoints either side.
--
-- Only checkpoints within RANGE m of the car get barriers (less if the
-- level's visible distance is shorter); the road graph only holds the roads
-- BeamNG.Earth has streamed in, so a junction further off may have none yet.
-- The plan is worked out again every PLAN_EVERY seconds and at once after a
-- rebase (game coordinates move then), and the objects made, moved or removed
-- to match.
--
-- Pure planning at the top (plain {x, y, z} tables and a graph of
-- { nodes = { id = { pos, radius, links } } }); the game parts (the graph,
-- the objects, the rebuild) come in through setGame, so tests can fake them.

local M = {}

M.SHAPE = '/art/shapes/race/s_concrete_arrow_barrier.dae'
-- The planner's version: a plan a route keeps (its sets) made by an older one
-- is planned again. Raise it once per release, when preparing one whose
-- planner moves or adds barriers (a dev build's plans are tied to that
-- build, so testing doesn't need it raised).
M.PLANNER = 1
-- The kinds of row (a planned barrier's type, and a stored set's): why it's there
M.ROW_TYPES = {
  onward = true,       -- across a road at a junction that runs on straight ahead
  bendExit = true,     -- across a road off between straight on and the turn (the outside of a hairpin or sharp bend)
  tHead = true,        -- at the head of a T, nothing carrying on straight ahead
  bendSide = true,     -- across a side road off the outside of a bend running through a junction
  offTrack = true,     -- across the made road carrying on where the route turns onto a rougher one
  bigJunction = true,  -- the one long row across a big junction
  ringArm = true,      -- across a roundabout's road off, that the route passes
  ringPast = true,     -- across the ring past where the route leaves it
  ringBehind = true,   -- across the ring behind where the route joins it (a small roundabout)
  ringIsland = true,   -- on a roundabout's island, straight ahead where the route joins it
  bendOutside = true,  -- on the outside of a sharp bend, straight ahead of the way in, showing the way it turns
  sideExit = true,     -- across a road off the route anywhere along it (a junction the route runs through)
}
-- Rows only stood with their setting on (OPTIONAL_SHOWN: the type -> true);
-- planned and stored all the same, so they're ready when it's turned on
M.OPTIONAL = { bendOutside = true, sideExit = true }
M.OPTIONAL_SHOWN = { bendOutside = true, sideExit = false }
-- The model a row's barriers are (its type -> the shape; else SHAPE), and
-- their length (else LENGTH)
M.SHAPES = { sideExit = '/art/shapes/race/s_concrete_race_barrier.dae' }
M.LENGTHS = { sideExit = 3.07 }   -- (m: the race barrier's, as measured in the game: 3.07 x 0.75 x 1.21)
-- Exits (sideExit): at each junction the route's line runs through, every
-- other road off it...
M.EXIT_DRIVE = 0.3     -- ...made, anything but a track: drivability at least this (BeamNG.Earth: residential 0.8, living street 0.5, service 0.4, track 0.2)
M.EXIT_FEWER = 1       -- ...in a row of this many fewer barriers than one straight on across that road would have (at least one)...
M.EXIT_BACK_SIDE = 90  -- ...but not a road leaving within this many degrees of the one arrived on...
M.EXIT_ALONGSIDE = 35  -- ...that runs this near (degrees) its way further out, from...
M.EXIT_OUT_FROM = 10   -- ...this many m along past ARM_RADIUS...
M.EXIT_OUT_TO = 30     -- ...to this many
M.EXIT_MAX = 3         -- ...and this many at most
M.EXIT_LEAN = 5        -- ...left out where its road runs back this many degrees or more past square to the way the route arrives and the way it leaves, where its row stands (a road joining from behind: the row's arrows lean that far away from the route)
M.EXIT_COVERED = 4     -- ...left out where another row's barrier (not an optional one) stands this near one of its barriers, m
M.EXIT_RANGE = 300     -- m from the car: the junctions planned as it's driven
M.STORED_ROAD = 25     -- m: a stored plan's set stood once the road graph has a road this near it (its ground loaded)
M.TURN_MIN = 45        -- degrees: a turn at least this sharp gets barriers
M.BEND_MIN = 40        -- degrees: a turn of the route's map at least this sharp gets a row on its outside (bendOutside)...
M.BEND_GRADUAL = 0.85  -- ...unless gentle for its turn: m round (its length over its turn) over this times its degrees...
M.BEND_COUNT = 2       -- ...of this many barriers, straight ahead of the way in...
M.BEND_MAX = 3         -- ...or this many on a gentle bend (BEND_GENTLE m round or more, its turn over its length)...
M.BEND_GENTLE = 20     -- (m: the radius of a gentle bend, at least)
M.BEND_CURVE_MAX = 20  -- ...each barrier turned this many degrees from the next at most, round with the road...
M.BEND_ALONG = 0.4     -- ...from this share of the way round its bend (a long bend: further round)...
M.BEND_ALONG_LINE = 35 -- (degrees: a road piece running this near the line driven is the route's road, for that)
M.BEND_TURN = 1        -- ...turned this share of the way from facing the way in to along the road's edge...
M.BEND_BACK = 1        -- ...its face this many m back from the road's edge...
M.BEND_DEPTH = 0.6     -- (m, a barrier's depth, front to back, about)
M.BEND_DROP = 1.5      -- ...unless the ground drops this many m below the road's edge there: then at the edge
M.BEND_EDGE = 0.2      -- m from the road's edge to its face, at a drop
M.BEND_REACH = 40      -- m straight ahead at most to the road's edge (further: the road carries on, no row)
M.BEND_LATER = 6       -- m further along the line its row may stand at most (straight ahead from there), to keep clear of the road...
M.BEND_LATER_TURN = 60 -- (degrees: while the line still runs this near the way in)
M.BEND_SLIDE = 6       -- ...else m it may slide back away from the turn at most
M.FAR_SIDE = 40        -- degrees from straight on, away from the turn: roads further round get none
M.STRAIGHT_ON = 30     -- degrees: a road this near straight on is one; with none, a row goes at the head of the T
M.CORNER_JOIN = 40     -- m: bends of the route's map this close together, the same way, are one turn
M.CORNER_BEND = 5      -- degrees: a bend of the map's line smaller than this is the line's wobble, not a turn
M.CORNER_REACH = 30    -- m before and after a turn: the way the route arrives and leaves, for planning it
M.CORNER_AT = 15       -- m: a turn this near a checkpoint is called "at" it in the log
M.CORNER_PATH = 60     -- m: how much of the line round a turn is kept, to see which roads it takes
M.BEND_MARGIN = 20     -- m before a turn's first bend and after its last: the stretch its junctions are looked for on
M.OPPOSITE = 40        -- degrees: a road this near straight across from the road taken is the rest of that road
M.JUNCTION_TURN = 15   -- degrees: a junction along a turn counts only if the route turns this much through it
M.ROUGHER = 0.3        -- drivability: a road left by this much rougher than the one arrived on (a dirt track)...
M.SAME_ROAD = 0.1      -- ...and a road leaving this near as drivable as the one arrived on (it carrying on): that's blocked
M.BEND_THROUGH = 45    -- degrees: roads in and out of a junction this near straight on there: a bend round it, not a T
M.NEAR_DIR = 6         -- m from a junction's centre: where the way a road leaves it is taken (for BEND_THROUGH)
M.SIDE_MAX = 115       -- degrees from straight on at most: a side road off the outside of such a bend that's blocked
M.T_STEM = 60          -- degrees: at the head of a T the road arrived on meets the other roads at least this square
M.LINE_CLEAR = 2.5     -- m: a row of a turn of the route's map with a barrier end nearer the line driven is left out
M.OTHER_GAP = 150      -- m along the route's map before or after a turn: past this, its line is another part of the route
M.CROSS_NEAR = 25      -- m: a junction another part of the route passes this near is a crossing (no barriers)
M.OTHER_CLEAR = 4      -- m: a row with a barrier end this near another part of the route is left out
M.ROW_OVERLAP = 2      -- m: a row with a barrier this near one of another row's is left out (they overlap)
M.MAX_ROWS = 3         -- rows a turn may have at most (a big junction): those nearest the turn are kept
M.BIG_JUNCTION = 30    -- m: two or more junctions of a turn with rows this near each other are one big junction
M.MAX_LONG = 8         -- barriers in the one long row a big junction gets, at most
M.LONG_REACH = 40      -- m straight ahead of the turn at most, for the long row to be clear of the route
M.RING_MAX = 500       -- m round: a loop of one-way roads longer than this isn't a roundabout
M.RING_ROUND = 0.03    -- how round a loop must be to be a roundabout: its area over its length squared (a circle 0.08)
M.RING_NEAR = 4        -- m past a road's half width: the route's line this near a piece of a ring drives it
M.RING_SEARCH = 25     -- m from the route's line: nodes looked at for roundabouts
M.RING_STEP = 20       -- m between the points of the route's line looked round for roundabouts
M.RING_PAST = 8        -- m along the ring past where the route leaves it (and behind where it joins): rows across it
M.RING_CLEAR = 30      -- m along an arm at most, for its row to be clear of the ring
M.ARM_FOLLOW = 15      -- m out along a road off a ring the route's line must follow to drive it
M.RING_ISLAND_MIN = 4  -- m: a roundabout's island this wide in radius or more has a row on it, straight ahead
                       -- of where the route joins (smaller, one that can be driven over: across the ring behind)
M.ISLAND_GAP = 0.5     -- m in from the island's edge (the ring's road's edge): where its row's ends may reach
M.ISLAND_MAX = 3       -- barriers in the island's row at most
M.ISLAND_IN = 3        -- m in from the island's edge its row may stand, at most (fewer barriers further out)
M.ISLAND_REACH = 20    -- m from where the route joins the ring to the island's edge ahead, at most (else turned to the middle)
M.ISLAND_SPARE = 1     -- barriers fewer in the island's row than would span 85% of it across (a small one's not too wide)
M.ISLAND_BIG = 25      -- m: an island this wide in radius or more is a big roundabout's (its row just before the join, its row
                       -- past the exit always)
M.ISLAND_BEFORE = 2    -- m before where the route joins a big roundabout that its island's row ends
M.ISLAND_BACK = 0.5    -- m further in a medium roundabout's island row stands than where it first fits (off the road)
M.ISLAND_SMALL_MAX = 1 -- barriers in a small roundabout's island row at most (under ISLAND_MEDIUM)
M.ISLAND_MEDIUM = 10   -- m: an island this wide in radius or more (under ISLAND_BIG) is a medium roundabout's: its row at
                       -- the island's head, facing where the route joins (smaller: straight ahead of the way in)
M.RING_BEND = 60       -- degrees: a ring bends no sharper than this at any node (a city block's one-way loop turns 90)...
M.RING_KINKS = 2       -- ...but at this many (kinks where roads join a small one; a block has three or four corners)
M.RING_KINK = 100      -- degrees: those no sharper than this
M.RING_PARTS = 8       -- a ring cut into this many lengths...
M.RING_EVEN = 15       -- ...bends at least this many degrees in each (a circle 45; one-way streets round a block,
                       -- their corners rounded, bend only at the corners)
M.RING_SPREAD = 10     -- m either side of a ring's node at most: the length its bend is shared over
M.CENTRE_REACH = 15    -- m: a graph junction node this near the checkpoint is the junction's centre
M.ARM_RADIUS = 18      -- m from the centre: where the roads leaving the junction are found
M.ARM_NEAR = 12        -- m: a road counts only if it comes this near the centre (not a street alongside)
M.ON_ROAD = 3          -- m past a road's half width: the route's line this near it is on it (the map cuts corners)
M.ARM_JOIN = 25       -- degrees: road pieces leaving this close together are one road (a divided road's sides)
M.SCAN = 60            -- m round the centre: the road pieces looked at
M.MOUTH_GAP = 1.5      -- m past the widest road's edge at the junction: where a row stands
M.MOUTH_MIN = 6        -- m from the centre at least
M.GRID = 50            -- m: the road graph's search grid
M.LENGTH = 3.07        -- m, one barrier's length: the model's (s_concrete_arrow_barrier, measured in the game)
M.MAX_PER_ROAD = 6     -- barriers in one row at most
M.RANGE = 900          -- m from the car to a checkpoint (BeamNG.Earth drops road tiles past ~960 m)
M.SHOW_RANGE = nil      -- m from the car, the player's setting (barrierDistance): barriers stood within it, RANGE at most; nil: RANGE
M.RANGE_KEEP = 100     -- m more before a checkpoint's barriers go again
M.LOOK_AROUND = 300    -- m round a checkpoint looked at while making a route: barriers shown (the extension)
M.PLAN_EVERY = 1       -- s between plans
M.REBUILD_AFTER = 0.5  -- s with no change before the collision rebuild...
M.REBUILD_NEAR = 200   -- ...at once with a barrier made, moved or removed this near the car (m)...
M.REBUILD_FAR_EVERY = 5 -- ...else this many s at most since the last
M.MOVE_EPS = 0.05      -- m: a barrier moved less than this isn't set again
M.KEEP_MOVE = 2        -- m: a checkpoint moved further (edited) loses barriers its new plan doesn't have
M.GROUND_ABOVE = 3     -- m above a barrier's planned height: where the search down for the ground starts
M.GROUND_REACH = 5     -- m below it the ground may be (further: the measurement isn't trusted)
M.REGROUND_MOVE = 4    -- m: a barrier moved further (its plan changed) has its ground measured again
M.STALE_NEAR = 4.5     -- m: a new barrier this near where one stood before moving or going waits for the rebuild
M.NEAR_SLACK = 50      -- m: a newer plan made no further than this beyond a kept one replaces it
M.TILT_INSET = 0.4     -- m in from each end of a barrier: where the ground is measured for its tilt
M.TILT_MAX = 15        -- degrees: a slope along a barrier steeper than this isn't trusted (it stands level)
M.TILT_BEND = 0.15     -- m: the ground under its middle this far off the line between its ends: not a slope
M.SAVE_NEAR = 200      -- m: a turn is planned for keeping (a run's plan to store) only with the car this near
M.SETTLED = 100        -- m of the map driven past a turn, while it's still being driven, before it's planned so
M.SET_SAME = 1         -- m: two kept rows of a type, facing the same way, this near are the same row (kept once)
M.REC_MATCH = 20       -- m: a kept turn this near one of the finished map's is the same turn
M.DEBUG = true         -- log every checkpoint's outcome as it changes (beamng.log)
M.SHOW_DEBUG = false   -- and show it on screen (M.say), draw each barrier's arrow direction and its
                       -- checkpoint's label over it, and save the roads round each checkpoint
                       -- (DUMP_FILE): set by the extension (a dev setting)
M.FLIP = false         -- turn every barrier round (if the model's arrows turn out the other way)
M.DUMP_FILE = 'settings/earthTimeTrial/barriers_debug.json'
M.DUMP_RADIUS = 120    -- m round each checkpoint: the graph saved
M.DUMP_NEAR = 200      -- m: every checkpoint this near the car has the roads round it saved too (once)

-- ---------------------------------------------------------------------------
-- Pure planning
-- ---------------------------------------------------------------------------

local sqrt, atan2, deg = math.sqrt, math.atan2, math.deg

local function unit(x, y)
  local l = sqrt(x * x + y * y)
  if l < 1e-6 then return nil end
  return x / l, y / l
end

local function dist2d(a, b) return sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

-- Degrees from forward (fx, fy) to (x, y), -180..180, positive to the right.
function M.signedAngle(fx, fy, x, y)
  return deg(atan2(x * fy - y * fx, x * fx + y * fy))
end

-- The road graph's pieces, bucketed in GRID m squares for searching near a
-- point: { cells = { key = { {a, b, ra, rb, ia, ib}, ... } }, adj = { id =
-- { id = true } } }. Each piece is once in every cell it passes through:
-- BeamNG.Earth's streets can be single pieces hundreds of metres long,
-- crossing at no node. The graph lists each link at one end only (node 52
-- may link to 11 with 11 not listing 52), so adj holds both ways.
local function cellKey(cx, cy) return cx * 1048576 + cy end

function M.index(nodes)
  local cells, adj = {}, {}
  local g = M.GRID
  local floor = math.floor
  local function file(id, n, l, m)
    local p, q = n.pos, m.pos
    -- (how drivable the game says it is, where its link says, at either
    -- end: a dirt track low)
    local data = n.links[l]
    if type(data) ~= 'table' then data = m.links and m.links[id] end
    if type(data) ~= 'table' then data = nil end
    -- (and how wide the link itself is, where it says: a junction node is as
    -- wide as its widest road, a side road off it much narrower)
    local own = data and math.max(tonumber(data.inRadius) or 0, tonumber(data.outRadius) or 0)
    local e = { a = p, b = q, ra = n.radius or 3, rb = m.radius or 3, ia = id, ib = l,
                drive = data and tonumber(data.drivability) or nil,
                own = own and own > 0 and own or nil }
    local ka = cellKey(floor(p.x / g), floor(p.y / g))
    local c = cells[ka]
    if not c then c = {}; cells[ka] = c end
    c[#c + 1] = e
    -- along the piece, every half cell: each cell it passes through
    local steps = math.ceil(sqrt((q.x - p.x) ^ 2 + (q.y - p.y) ^ 2) / (g / 2))
    local last = ka
    for k = 1, steps do
      local t = k / steps
      local kb = cellKey(floor((p.x + t * (q.x - p.x)) / g), floor((p.y + t * (q.y - p.y)) / g))
      if kb ~= last then
        c = cells[kb]
        if not c then c = {}; cells[kb] = c end
        if c[#c] ~= e then c[#c + 1] = e end
        last = kb
      end
    end
  end
  for id, n in pairs(nodes) do
    for l in pairs(n.links or {}) do
      local m = nodes[l]
      if m and l ~= id and not (adj[id] and adj[id][l]) then   -- (each piece once, whichever end lists it)
        adj[id] = adj[id] or {}; adj[id][l] = true
        adj[l] = adj[l] or {}; adj[l][id] = true
        file(id, n, l, m)
      end
    end
  end
  return { cells = cells, adj = adj }
end

-- The pieces passing within about r of pos (the cells round it, one wider).
local function piecesNear(index, pos, r)
  local g = M.GRID
  local x0, x1 = math.floor((pos.x - r) / g) - 1, math.floor((pos.x + r) / g) + 1
  local y0, y1 = math.floor((pos.y - r) / g) - 1, math.floor((pos.y + r) / g) + 1
  local out, seen = {}, {}
  for cx = x0, x1 do
    for cy = y0, y1 do
      for _, e in ipairs(index.cells[cellKey(cx, cy)] or {}) do
        if not seen[e] then seen[e] = true; out[#out + 1] = e end
      end
    end
  end
  return out
end

-- Distance in the plane from point c to segment a-b.
function M.segDist(a, b, c)
  local ex, ey = b.x - a.x, b.y - a.y
  local l2 = ex * ex + ey * ey
  local t = l2 > 1e-9 and math.max(0, math.min(1, ((c.x - a.x) * ex + (c.y - a.y) * ey) / l2)) or 0
  return sqrt((a.x + t * ex - c.x) ^ 2 + (a.y + t * ey - c.y) ^ 2)
end

-- Where segment a-b crosses the circle of radius r round c: a list of
-- { x, y, z, t } (t along the segment, 0..1).
function M.crossings(a, b, c, r)
  local dx, dy = b.x - a.x, b.y - a.y
  local fx, fy = a.x - c.x, a.y - c.y
  local A = dx * dx + dy * dy
  if A < 1e-9 then return {} end
  local B = 2 * (fx * dx + fy * dy)
  local C = fx * fx + fy * fy - r * r
  local disc = B * B - 4 * A * C
  if disc < 0 then return {} end
  local out = {}
  local sq = sqrt(disc)
  for _, t in ipairs({ (-B - sq) / (2 * A), (-B + sq) / (2 * A) }) do
    if t >= 0 and t <= 1 then
      out[#out + 1] = { x = a.x + t * dx, y = a.y + t * dy, z = (a.z or 0) + t * ((b.z or 0) - (a.z or 0)), t = t }
    end
  end
  return out
end

-- Along the road from piece e inwards, as long as it stays inside the
-- circle of radius r round c (a road curving in to the junction can take
-- several pieces to get there): how near c it comes, and where it crosses
-- the circle of radius s (nil: don't look), as { x, y, z, dx, dy (unit, the
-- road's way out from c there) }, the first such crossing along it.
local function walkIn(nodes, adj, e, c, r, s)
  local best, mouth = M.segDist(e.a, e.b, c), nil
  local function look(a, b)
    if s and not mouth then
      local xs = M.crossings(a, b, c, s)
      if #xs > 0 then
        local q = xs[#xs]
        local dx, dy = unit(b.x - a.x, b.y - a.y)
        if dx then
          if dx * (q.x - c.x) + dy * (q.y - c.y) < 0 then dx, dy = -dx, -dy end
          mouth = { x = q.x, y = q.y, z = q.z, dx = dx, dy = dy }
        end
      end
    end
  end
  look(e.a, e.b)
  local queue, seen, head = {}, {}, 1
  for _, id in ipairs({ e.ia, e.ib }) do
    local n = nodes[id]
    if n and dist2d(n.pos, c) <= r then queue[#queue + 1] = id; seen[id] = true end
  end
  seen[e.ia], seen[e.ib] = true, true
  while head <= #queue and head <= 64 do
    local id = queue[head]
    head = head + 1
    local n = nodes[id]
    for l in pairs(n and adj[id] or {}) do
      local m = nodes[l]
      if m and not seen[l] then
        best = math.min(best, M.segDist(n.pos, m.pos, c))
        look(n.pos, m.pos)
        seen[l] = true
        if dist2d(m.pos, c) <= r then queue[#queue + 1] = l end
      end
    end
  end
  return best, mouth
end

-- The roads leaving a junction at centre c: where the pieces that come
-- within ARM_NEAR of it (themselves, or a piece joined to one of their
-- ends) cross the circle of radius r, grouped by direction (ARM_JOIN).
-- Returns a list of arms { x, y (unit direction), pts = { crossings },
-- radius (the widest piece's half width) }, most anticlockwise last.
local function arms(nodes, adj, pieces, c, r, path)
  local function approach(e)
    local best = walkIn(nodes, adj, e, c, r, nil)
    return best
  end
  -- with the line driven (path): only roads joined to the one it's on,
  -- near the centre (a divided road's other side, on a bend with no
  -- junction, isn't a road leaving it)
  local joined
  if path then
    local reach = r + M.ARM_NEAR
    local queue = {}
    joined = {}
    for i = 1, #path - 1 do
      local a, b = path[i], path[i + 1]
      local l = dist2d(a, b)
      for k = 0, math.ceil(l / 2) do
        local t = l > 0 and math.min(1, k * 2 / l) or 0
        local q = { x = a.x + t * (b.x - a.x), y = a.y + t * (b.y - a.y) }
        if dist2d(q, c) <= r then
          local best, bd = nil, nil
          for _, e in ipairs(pieces) do
            local d = M.segDist(e.a, e.b, q) - math.max(e.ra, e.rb)
            if not bd or d < bd then best, bd = e, d end
          end
          if best and bd <= M.ON_ROAD then
            for _, id in ipairs({ best.ia, best.ib }) do
              if not joined[id] then joined[id] = true; queue[#queue + 1] = id end
            end
          end
        end
      end
    end
    local head = 1
    while head <= #queue do
      local id = queue[head]
      head = head + 1
      for l in pairs(adj[id] or {}) do
        local m = nodes[l]
        if m and not joined[l] and dist2d(m.pos, c) <= reach then joined[l] = true; queue[#queue + 1] = l end
      end
    end
    if #queue == 0 then joined = nil end
  end
  local pts = {}
  for _, e in ipairs(pieces) do
    local xs = M.crossings(e.a, e.b, c, r)
    if #xs > 0 and (not joined or joined[e.ia] or joined[e.ib]) and approach(e) <= M.ARM_NEAR then
      for _, q in ipairs(xs) do
        q.radius = math.max(e.ra, e.rb)
        q.own = e.own and math.min(e.own, q.radius) or q.radius
        q.piece = e
        q.ang = deg(atan2(q.y - c.y, q.x - c.x))
        pts[#pts + 1] = q
      end
    end
  end
  table.sort(pts, function(p1, p2) return p1.ang < p2.ang end)
  local groups = {}
  for _, q in ipairs(pts) do
    local g = groups[#groups]
    if g and q.ang - g.last <= M.ARM_JOIN then
      g.pts[#g.pts + 1] = q; g.last = q.ang
    else
      groups[#groups + 1] = { pts = { q }, last = q.ang }
    end
  end
  -- (the circle wraps round: the last group may join the first)
  if #groups > 1 and groups[1].pts[1].ang + 360 - groups[#groups].last <= M.ARM_JOIN then
    for _, q in ipairs(groups[1].pts) do table.insert(groups[#groups].pts, q) end
    table.remove(groups, 1)
  end
  local out = {}
  for _, g in ipairs(groups) do
    local sx, sy, rad = 0, 0, 0
    for _, q in ipairs(g.pts) do
      local ux, uy = unit(q.x - c.x, q.y - c.y)
      sx, sy = sx + ux, sy + uy
      rad = math.max(rad, q.radius)
    end
    local ux, uy = unit(sx, sy)
    if ux then out[#out + 1] = { x = ux, y = uy, pts = g.pts, radius = rad } end
  end
  return out
end

-- The junction's centre: a graph node with three or more links within
-- CENTRE_REACH of the checkpoint (the nearest), else the checkpoint itself.
local function centreOf(nodes, adj, pieces, pos)
  local best, bd = nil, nil
  for _, e in ipairs(pieces) do
    for _, id in ipairs({ e.ia, e.ib }) do
      local n = nodes[id]
      if n then
        local d = dist2d(n.pos, pos)
        if d <= M.CENTRE_REACH and (not bd or d < bd) then
          local k = 0
          for _ in pairs(adj[id] or {}) do k = k + 1 end
          if k >= 3 then best, bd = n, d end
        end
      end
    end
  end
  if best then return { x = best.pos.x, y = best.pos.y, z = best.pos.z or pos.z or 0 }, 'node', bd end
  return { x = pos.x, y = pos.y, z = pos.z or 0 }, 'checkpoint', 0
end

local pathArms, keepRows, makeRow, longRow, bendRow
-- The ground's height under (x, y) near z, or nil (the game's: set with game, below)
local probeGround
-- The roads (of found, from arms) the line path comes in along and goes out
-- along: where it first and last crosses the circle of radius r round c.
-- Also the way the line goes where it comes in (fx, fy) and how far it
-- turns between the two (degrees, positive right: its bends added up, so a
-- hairpin is 180, not a toss-up). nil if it doesn't cross twice or both are
-- the same road.
pathArms = function(path, c, r, found)
  local first, last, fi, li = nil, nil, nil, nil
  for i = 1, #path - 1 do
    for _, q in ipairs(M.crossings(path[i], path[i + 1], c, r)) do
      if not first then first, fi = q, i end
      last, li = q, i
    end
  end
  if not first or first == last then return nil end
  local function nearest(q)
    local ux, uy = unit(q.x - c.x, q.y - c.y)
    local best, bd = nil, -2
    for _, a in ipairs(found) do
      local d = a.x * ux + a.y * uy
      if d > bd then best, bd = a, d end
    end
    return best
  end
  local a, b = nearest(first), nearest(last)
  if a == b then return nil end
  local fx, fy = unit(path[fi + 1].x - path[fi].x, path[fi + 1].y - path[fi].y)
  local inner = 0
  for i = fi + 1, li do
    local px, py = unit(path[i].x - path[i - 1].x, path[i].y - path[i - 1].y)
    local qx, qy = unit(path[i + 1].x - path[i].x, path[i + 1].y - path[i].y)
    if px and qx then inner = inner + M.signedAngle(px, py, qx, qy) end
  end
  return a, b, fx, fy, inner
end

-- The junctions along a stretch of the route's line (span): graph nodes
-- with three or more roads within CENTRE_REACH of it, in the order the line
-- passes them, those within ARM_RADIUS of one already taken left out (the
-- same junction: a big one has several nodes). A list of { c, where }.
local function centresAlong(nodes, adj, pieces, span)
  local seen, list = {}, {}
  -- how far along the span each point of it is
  local S = { 0 }
  for i = 2, #span do S[i] = S[i - 1] + dist2d(span[i - 1], span[i]) end
  for _, e in ipairs(pieces) do
    for _, id in ipairs({ e.ia, e.ib }) do
      local n = nodes[id]
      if n and not seen[id] then
        seen[id] = true
        local k = 0
        for _ in pairs(adj[id] or {}) do k = k + 1 end
        if k >= 3 then
          local bd, along = nil, 0
          for i = 1, #span - 1 do
            local d = M.segDist(span[i], span[i + 1], n.pos)
            if not bd or d < bd then bd, along = d, S[i] + dist2d(span[i], n.pos) end
          end
          if bd and bd <= M.CENTRE_REACH then
            list[#list + 1] = { c = { x = n.pos.x, y = n.pos.y, z = n.pos.z or 0 }, d = bd, along = along }
          end
        end
      end
    end
  end
  table.sort(list, function(p, q) if p.along ~= q.along then return p.along < q.along end return p.d < q.d end)
  local out = {}
  for _, j in ipairs(list) do
    local near = false
    for _, o in ipairs(out) do if dist2d(o.c, j.c) <= M.ARM_RADIUS then near = true end end
    if not near then
      out[#out + 1] = { c = j.c, where = string.format('junction node %.0f m off the line', j.d) }
    end
  end
  return out
end

-- The rows of barriers at one junction, added to out: centre c, its roads
-- found (arms), the road arrived on and the one left by, (fx, fy) straight
-- on, turn (degrees, positive right: which way the arrows point), inner
-- (how far round from straight on roads count as on the way to the road
-- taken, so blocked), len (one barrier's length), prefix (for the keys).
-- Returns how many roads were blocked and a note for the log.
-- opts (exits): { kind, keep (r -> whether to block road r), fewer, most }:
-- every road but those arrived on and left by that keep allows, a row of
-- kind across it, fewer barriers in it (at least one, most at most),
-- nothing else. Every row is as wide as the road it stands across, its own
-- link's (not the junction node's, as wide as its widest road).
local function junctionRows(out, c, found, arrive, leave, fx, fy, turn, inner, len, prefix, nodes, adj, opts)
  local widest = 0
  for _, r in ipairs(found) do widest = math.max(widest, r.radius) end
  local s = math.max(M.MOUTH_MIN, widest + M.MOUTH_GAP)
  local blocked = 0
  -- A row of barriers across direction (dx, dy) at dist m from the centre,
  -- as wide as pts (crossings of the road it stands across) spread; shift:
  -- m more sideways (to the right of (dx, dy)).
  local function row(name, dx, dy, dist, pts, shift, at, dry, way, kind)
    local ax, ay = dy, -dx   -- across the row's road
    local lo, hi, sz = math.huge, -math.huge, 0
    for _, q in ipairs(pts) do
      local o = (q.x - c.x) * ax + (q.y - c.y) * ay
      local qr = q.own or q.radius
      lo, hi = math.min(lo, o - qr), math.max(hi, o + qr)
      sz = sz + q.z
    end
    local mid = (lo + hi) / 2 + (shift or 0)
    local width = hi - lo
    local px, py = c.x + dx * dist + ax * mid, c.y + dy * dist + ay * mid
    local pz = sz / #pts
    if at then px, py, pz = at.x, at.y, at.z or pz end
    local count = math.max(1, math.min(M.MAX_PER_ROAD, math.ceil(width / len - 0.01)) - (opts and opts.fewer or 0))
    if opts and opts.most then count = math.min(count, opts.most) end
    -- facing back at the junction, its arrows pointing the way the route
    -- turns, as seen from the junction (chevrons on a bend): from the -y
    -- side they point to +x, so +y goes along (dx, dy) for a right turn,
    -- else against it. (Not towards the road left on: for a road square to
    -- that one, which side it's on is a toss-up.) way, given: the sign to
    -- use instead of the turn's.
    local yx, yy = dx, dy
    if (way or turn) < 0 then yx, yy = -dx, -dy end
    local yaw = deg(atan2(yx, yy))
    -- (the way its arrows point: the model's +x, to the right of its +y)
    local arx, ary = yy, -yx
    if M.FLIP then yaw, arx, ary = yaw + 180, -arx, -ary end
    local list = dry and {} or out
    for k = 1, count do
      local off = (k - (count + 1) / 2) * len
      list[#list + 1] = { key = string.format('%s%s:%d', prefix, name, k), x = px + ax * off, y = py + ay * off, z = pz,
                          yaw = yaw, arx = arx, ary = ary, first = k == 1, ax = ax, ay = ay, type = kind }
    end
    return list
  end
  -- Do barriers (from row, dry) keep clear of the roads the route takes
  -- (arrive and leave: from the centre out to where they cross
  -- ARM_RADIUS), by a road's half width and MOUTH_GAP? Both ends of each.
  local function clear(list)
    for _, b in ipairs(list) do
      for _, e in ipairs({ -len / 2, len / 2 }) do
        local q = { x = b.x + b.ax * e, y = b.y + b.ay * e }
        for _, r in ipairs({ arrive, leave }) do
          for _, pt in ipairs(r.pts) do
            if M.segDist(c, pt, q) < pt.radius + M.MOUTH_GAP then return false end
          end
        end
      end
    end
    return true
  end
  -- straight on (to STRAIGHT_ON either way), or between it and the road
  -- left on; not the side road across from the turn (beyond FAR_SIDE)
  local reach = math.max(math.abs(inner), M.STRAIGHT_ON)
  local straight, across = false, false
  -- a row across road r (a of found), a degrees from straight on: where
  -- the road itself is, s m from the centre, square to it there (not along
  -- its way at ARM_RADIUS: a road curving or meeting at a slant isn't
  -- there), and out along it until the whole row is clear of the roads the
  -- route takes (a road leaving at a shallow angle is still in the road
  -- arrived on or left by a few metres out)
  local blockedArm = {}
  -- (for a row across a road that can be anywhere round the junction: its
  -- arrows towards the road left on, seen looking out along it (dx, dy),
  -- not the way the whole turn goes: positive, to the right)
  local function way(dx, dy) return M.signedAngle(dx, dy, leave.x, leave.y) end
  local function block(r, a, toLeave, kind)
    if blockedArm[r] then return end
    -- (what kind of row: straight on, or a road off between straight on
    -- and the turn, the outside of a hairpin or sharp bend)
    kind = kind or (math.abs(a) <= M.STRAIGHT_ON and 'onward' or 'bendExit')
    blockedArm[r] = true
    blocked = blocked + 1
    local name = tostring(math.floor(a + 0.5))
    local function at(d)
      local mx, my, mz, ux, uy, k = 0, 0, 0, 0, 0, 0
      if nodes then
        for _, q in ipairs(r.pts) do
          local _, m = walkIn(nodes, adj, q.piece, c, M.ARM_RADIUS, d)
          if m then
            mx, my, mz, ux, uy, k = mx + m.x, my + m.y, mz + (m.z or 0), ux + m.dx, uy + m.dy, k + 1
          end
        end
      end
      local dx, dy = unit(ux, uy)
      if k > 0 and dx then return dx, dy, { x = mx / k, y = my / k, z = mz / k } end
      return r.x, r.y, nil
    end
    local d = s
    while d < M.ARM_RADIUS - 1 do
      local dx, dy, m = at(d)
      if clear(row(name, dx, dy, d, r.pts, nil, m, true, toLeave and way(dx, dy), kind)) then break end
      d = d + 1
    end
    local dx, dy, m = at(d)
    row(name, dx, dy, d, r.pts, nil, m, false, toLeave and way(dx, dy), kind)
  end
  -- which way a road leaves the centre, near it: from the centre to its
  -- last node at least NEAR_DIR m out, followed in along the road itself
  -- (not through a junction onto another); the way it crosses ARM_RADIUS,
  -- a road curving, can be well off
  local function nearDir(r)
    local sx, sy = 0, 0
    for _, q in ipairs(r.pts) do
      local e = q.piece
      local a, b = nodes and nodes[e.ia], nodes and nodes[e.ib]
      if a and b then
        -- (in: the end nearer the centre)
        local cur, prev = e.ia, e.ib
        if dist2d(b.pos, c) < dist2d(a.pos, c) then cur, prev = e.ib, e.ia end
        local pick = nodes[prev].pos
        for _ = 1, 64 do
          local n = nodes[cur]
          if dist2d(n.pos, c) < M.NEAR_DIR then break end
          pick = n.pos
          local nxt, k = nil, 0
          for l in pairs(adj[cur] or {}) do k = k + 1; if l ~= prev then nxt = l end end
          if k ~= 2 or not nodes[nxt] then break end
          prev, cur = cur, nxt
        end
        local ux, uy = unit(pick.x - c.x, pick.y - c.y)
        if ux then sx, sy = sx + ux, sy + uy end
      end
    end
    local dx, dy = unit(sx, sy)
    if dx then return dx, dy end
    return r.x, r.y
  end
  if opts then
    for _, r in ipairs(found) do
      if r ~= arrive and r ~= leave and opts.keep(r) then block(r, M.signedAngle(fx, fy, r.x, r.y), true, opts.kind) end
    end
    return blocked, ''
  end
  for _, r in ipairs(found) do
    local a = M.signedAngle(fx, fy, r.x, r.y)
    if r ~= arrive and r ~= leave then
      -- the rest of the road turned onto, which the road arrived on meets
      -- square enough to be the stem of a T (a side road joining the road
      -- arrived on at a shallow angle, on a bend, isn't)
      if r.x * -leave.x + r.y * -leave.y >= math.cos(math.rad(M.OPPOSITE))
          and r.x * arrive.x + r.y * arrive.y <= math.cos(math.rad(M.T_STEM))
          and leave.x * arrive.x + leave.y * arrive.y <= math.cos(math.rad(M.T_STEM)) then
        across = true
      end
      local outside = (turn > 0 and a < reach and a >= -M.FAR_SIDE) or (turn < 0 and a > -reach and a <= M.FAR_SIDE)
      if outside then
        if math.abs(a) <= M.STRAIGHT_ON then straight = true end
        block(r, a)
      end
    end
  end
  -- no road straight on, where the road taken carries on across from it
  -- too (the head of a T, not a side road on the inside of a bend): a row
  -- along the far side of the road turned onto, past its edge, where the
  -- road arrived on would carry on across it (a T met at a slant: the row
  -- follows the road, not the approach)
  -- (a T, as the route's map has it: but the roads arrived on and left
  -- by nearly straight on from each other at the junction itself are a
  -- bend the route runs round, the junction on it, the map cutting the
  -- corner: no head of a T, the side road off the outside of the bend
  -- blocked instead)
  local function bendThrough()
    local ix, iy = nearDir(arrive)
    local ox, oy = nearDir(leave)
    if math.abs(M.signedAngle(-ix, -iy, ox, oy)) >= M.BEND_THROUGH then return false end
    for _, r in ipairs(found) do
      if r ~= arrive and r ~= leave then
        local rx, ry = nearDir(r)
        local a = M.signedAngle(-ix, -iy, rx, ry)
        -- (near the junction and out where it crosses ARM_RADIUS: one
        -- bearing back the way the route came, joining at a shallow angle
        -- from behind, isn't one to run on into)
        local far = M.signedAngle(-ix, -iy, r.x, r.y)
        if a * turn < 0 and math.abs(a) <= M.SIDE_MAX and math.abs(far) <= M.SIDE_MAX then block(r, a, false, 'bendSide') end
      end
    end
    return true
  end
  -- leaving the road arrived on for a much rougher one (a dirt track off
  -- a made road): that road carrying on, whichever way it goes (even
  -- bending back sharply), is the way people go wrong
  local function drive(r)
    local best = nil
    for _, q in ipairs(r.pts) do
      if q.piece and q.piece.drive then best = math.max(best or 0, q.piece.drive) end
    end
    return best
  end
  local da, dl = drive(arrive), drive(leave)
  if da and dl and da - dl >= M.ROUGHER then
    for _, r in ipairs(found) do
      if r ~= arrive and r ~= leave and not blockedArm[r] then
        local dr = drive(r)
        local a = M.signedAngle(fx, fy, r.x, r.y)
        if dr and dr >= da - M.SAME_ROAD then block(r, a, true, 'offTrack') end
      end
    end
  end
  local head = ''
  if not straight and across and bendThrough() then
    head = ', a bend through it'
  elseif not straight and across then
    local nx, ny = leave.y, -leave.x   -- square to the road turned onto, ahead
    if nx * fx + ny * fy < 0 then nx, ny = -nx, -ny end
    local fn = math.max(0.5, nx * fx + ny * fy)
    local fa = fx * ny - fy * nx        -- (f . the row's own across: (ny, -nx))
    -- the road arrived on, carried on along f onto the line through the centre
    local pts = {}
    for _, q in ipairs(arrive.pts) do
      local t = -((q.x - c.x) * nx + (q.y - c.y) * ny) / fn
      pts[#pts + 1] = { x = q.x + fx * t, y = q.y + fy * t, z = q.z, radius = q.radius / fn }
    end
    row('T', nx, ny, s, pts, s * fa / fn, nil, false, nil, 'tHead')
    head = ', a row at the head of the T'
  end
  return blocked, head
end

-- One long row for a turn through a big junction: square to the way the
-- route arrives ((fx, fy)), straight ahead past the turn (cp.pos) on the
-- line it arrives along, as far out as it needs to be clear of the line
-- driven (cp.path) by LINE_CLEAR, as wide as the road surface there
-- (pieces) up to MAX_LONG barriers, its arrows the way the route turns.
longRow = function(cp, pieces, fx, fy, turn, len)
  local ax, ay = fy, -fx   -- along the row
  local function onRoad(q)
    for _, e in ipairs(pieces) do
      if M.segDist(e.a, e.b, q) <= math.max(e.ra, e.rb) then return true end
    end
    return false
  end
  local function nearLine(q)
    local best = math.huge
    for i = 1, #cp.path - 1 do best = math.min(best, M.segDist(cp.path[i], cp.path[i + 1], q)) end
    return best
  end
  -- the road's height there, from the nearest piece (the turn's own height
  -- is the route map's, converted at no altitude: not the ground's)
  local function heightAt(q)
    local best, z = nil, nil
    for _, e in ipairs(pieces) do
      local ex, ey = e.b.x - e.a.x, e.b.y - e.a.y
      local l2 = ex * ex + ey * ey
      local t = l2 > 1e-9 and math.max(0, math.min(1, ((q.x - e.a.x) * ex + (q.y - e.a.y) * ey) / l2)) or 0
      local d = sqrt((e.a.x + t * ex - q.x) ^ 2 + (e.a.y + t * ey - q.y) ^ 2)
      if not best or d < best then best, z = d, (e.a.z or 0) + t * ((e.b.z or 0) - (e.a.z or 0)) end
    end
    return z or q.z or 0
  end
  for d = M.MOUTH_MIN, M.LONG_REACH do
    local c = { x = cp.pos.x + fx * d, y = cp.pos.y + fy * d }
    c.z = heightAt(c)
    -- the road surface across, either side of the line arrived along
    local lo, hi = 0, 0
    if onRoad(c) then
      while lo > -M.MAX_LONG * len / 2 and onRoad({ x = c.x + ax * (lo - 1), y = c.y + ay * (lo - 1) }) do lo = lo - 1 end
      while hi < M.MAX_LONG * len / 2 and onRoad({ x = c.x + ax * (hi + 1), y = c.y + ay * (hi + 1) }) do hi = hi + 1 end
    else
      lo, hi = -len, len   -- (off the road: a short row, as at the head of a T)
    end
    local mid = (lo + hi) / 2
    local width = math.max(len, hi - lo)
    local list = {}
    makeRow(list, 'long', c.x + ax * mid, c.y + ay * mid, c.z, fx, fy, width, turn > 0, len, 'bigJunction')
    local clear = true
    for _, b in ipairs(list) do
      for _, e in ipairs({ -len / 2, 0, len / 2 }) do
        if nearLine({ x = b.x + b.ax * e, y = b.y + b.ay * e }) < M.LINE_CLEAR + 0.5 then clear = false end
      end
    end
    if clear then return list end
  end
  return {}
end

-- Of a turn's barriers (list, from junctionRows), the rows to keep: none
-- with a barrier end within LINE_CLEAR of the line driven (path), nor a
-- barrier within ROW_OVERLAP of one in a row already kept, and MAX_ROWS at
-- most, nearest the turn (at). Returns the barriers kept and how many rows
-- were left out.
keepRows = function(list, path, at, len, others)
  local rows, order = {}, {}
  for _, b in ipairs(list) do
    local name = b.key:match('^(.*):%d+$') or b.key
    if not rows[name] then rows[name] = {}; order[#order + 1] = name end
    table.insert(rows[name], b)
  end
  local function nearLine(q)
    local best = math.huge
    for i = 1, #path - 1 do best = math.min(best, M.segDist(path[i], path[i + 1], q)) end
    return best
  end
  local function nearOthers(q)
    for _, s in ipairs(others or {}) do
      if M.segDist(s[1], s[2], q) < M.OTHER_CLEAR then return true end
    end
    return false
  end
  local function onLine(row)
    for _, b in ipairs(row) do
      for _, e in ipairs({ -len / 2, 0, len / 2 }) do
        local q = { x = b.x + (b.ax or 0) * e, y = b.y + (b.ay or 0) * e }
        if nearLine(q) < M.LINE_CLEAR or nearOthers(q) then return true end
      end
    end
    return false
  end
  -- nearest the turn first
  local function dist(name)
    local d = math.huge
    for _, b in ipairs(rows[name]) do d = math.min(d, dist2d(b, at)) end
    return d
  end
  table.sort(order, function(a, b) return dist(a) < dist(b) end)
  local kept, keptRows, dropped = {}, 0, 0
  for _, name in ipairs(order) do
    local row = rows[name]
    local ok = keptRows < M.MAX_ROWS and not onLine(row)
    if ok then
      for _, b in ipairs(row) do
        for _, k in ipairs(kept) do
          if dist2d(b, k) < M.ROW_OVERLAP then ok = false end
        end
      end
    end
    if ok then
      for _, b in ipairs(row) do kept[#kept + 1] = b end
      keptRows = keptRows + 1
    else
      dropped = dropped + 1
    end
  end
  return kept, dropped
end

-- A row of n barriers bent round (a set's curve): its middle at (x, y, z),
-- its arrows (arx, ary) there, each barrier turned curve degrees from the
-- one before, clockwise along the way its arrows point, laid end to end
-- (k counting along its arrows, as fromSets lays a straight row).
local function curvedRow(x, y, z, arx, ary, n, len, curve)
  local h0 = atan2(arx, ary)   -- (radians clockwise from +y)
  local c = math.rad(curve or 0)
  local function head(k) return h0 + (k - (n + 1) / 2) * c end
  local pos = {}
  local mid = (n + 1) / 2
  local function lay(from, to, step)
    -- from the middle out: (x, y) the end the next barrier starts at
    local px, py = x, y
    if n % 2 == 1 then
      local h = head(mid)
      px, py = x + step * math.sin(h) * len / 2, y + step * math.cos(h) * len / 2
    end
    for k = from, to, step do
      local h = head(k)
      local sx, sy = math.sin(h) * len / 2, math.cos(h) * len / 2
      pos[k] = { px + step * sx, py + step * sy, h }
      px, py = px + step * 2 * sx, py + step * 2 * sy
    end
  end
  if n % 2 == 1 then pos[mid] = { x, y, head(mid) } end
  lay(math.floor(mid) + 1, n, 1)
  lay(math.ceil(mid) - 1, 1, -1)
  local out = {}
  for k = 1, n do
    local q = pos[k]
    local bx, by = math.sin(q[3]), math.cos(q[3])
    out[k] = { x = q[1], y = q[2], z = z, arx = bx, ary = by, ax = bx, ay = by, yaw = deg(atan2(-by, bx)) }
  end
  return out
end
M.curvedRow = curvedRow

-- A turn's row on the outside of its bend (bendOutside): straight ahead of
-- the way in (fx, fy) from where its first bend is (cp.start; else the
-- point of the line driven, cp.path, nearest the turn), where that runs off
-- the road (on a long rounded bend, part way round); BEND_BACK m back from the edge
-- (at the edge, BEND_EDGE, where the ground drops BEND_DROP below it within
-- that), along the road's edge, the arrows the way it turns; further round
-- (or back) where it'd reach the road. BEND_MAX barriers, fewer (then none)
-- where they'd reach a road, the line or another part of the route. Returns the list (maybe empty) and a note for the log.
bendRow = function(cp, pieces, fx, fy, turn, len)
  local function onRoad(q, gap)
    for _, e in ipairs(pieces) do
      if M.segDist(e.a, e.b, q) <= math.max(e.ra, e.rb) + (gap or 0) then return true end
    end
    return false
  end
  local function heightAt(q)
    local best, z = nil, nil
    for _, e in ipairs(pieces) do
      local ex, ey = e.b.x - e.a.x, e.b.y - e.a.y
      local l2 = ex * ex + ey * ey
      local t = l2 > 1e-9 and math.max(0, math.min(1, ((q.x - e.a.x) * ex + (q.y - e.a.y) * ey) / l2)) or 0
      local d = sqrt((e.a.x + t * ex - q.x) ^ 2 + (e.a.y + t * ey - q.y) ^ 2)
      if not best or d < best then best, z = d, (e.a.z or 0) + t * ((e.b.z or 0) - (e.a.z or 0)) end
    end
    return z or q.z or 0
  end
  local function nearLine(q)
    local best = math.huge
    for i = 1, #cp.path - 1 do best = math.min(best, M.segDist(cp.path[i], cp.path[i + 1], q)) end
    for _, sg in ipairs(cp.others or {}) do best = math.min(best, M.segDist(sg[1], sg[2], q) + M.LINE_CLEAR - M.OTHER_CLEAR) end
    return best
  end
  -- from the point of the line nearest the turn, on along the way in to the road's edge
  local start, sd = nil, nil
  for i = 1, #cp.path - 1 do
    local a, b = cp.path[i], cp.path[i + 1]
    local ex, ey = b.x - a.x, b.y - a.y
    local l2 = ex * ex + ey * ey
    local t = l2 > 1e-9 and math.max(0, math.min(1, ((cp.pos.x - a.x) * ex + (cp.pos.y - a.y) * ey) / l2)) or 0
    local q = { x = a.x + t * ex, y = a.y + t * ey }
    local d = dist2d(q, cp.pos)
    if not sd or d < sd then start, sd = q, d end
  end
  if cp.start and onRoad(cp.start) then start = { x = cp.start.x, y = cp.start.y } end
  if not start then return {}, 'no line round it' end
  if not onRoad(start) then return {}, 'the line is off the road there' end
  -- (the route's own road: pieces near the line driven and running along
  -- it (within BEND_ALONG_LINE degrees), not a road off it, even one that
  -- leaves from the line)
  local function ofRoute(e)
    local m = { x = (e.a.x + e.b.x) / 2, y = (e.a.y + e.b.y) / 2 }
    if nearLine(m) > math.max(e.ra, e.rb) + M.ON_ROAD then return false end
    local ux, uy = unit(e.b.x - e.a.x, e.b.y - e.a.y)
    if not ux then return false end
    local best, lx, ly = nil, nil, nil
    for i = 1, #cp.path - 1 do
      local d = M.segDist(cp.path[i], cp.path[i + 1], m)
      if not best or d < best then best, lx, ly = d, unit(cp.path[i + 1].x - cp.path[i].x, cp.path[i + 1].y - cp.path[i].y) end
    end
    return lx ~= nil and math.abs(ux * lx + uy * ly) >= math.cos(math.rad(M.BEND_ALONG_LINE))
  end
  -- Where a row stands, from the point p of the line: on along the way in
  -- to the road's edge; turned BEND_TURN of the way from square to the way
  -- in (facing the driver) to along the road's edge there (the road piece
  -- by the edge running most across the way in: at a sharp corner, the
  -- road out, not the road in); BEND_BACK m back from the edge (BEND_EDGE
  -- at a drop). Returns it, or nil and why not.
  local function site(p, vx, vy)
    vx, vy = vx or fx, vy or fy
    local step, run = 0.25, 0
    local edge = p
    while run < M.BEND_REACH do
      local q = { x = edge.x + vx * step, y = edge.y + vy * step }
      if not onRoad(q) then break end
      edge, run = q, run + step
    end
    if run >= M.BEND_REACH then return nil, string.format('the road carries on straight ahead (%d m)', M.BEND_REACH) end
    edge = { x = edge.x, y = edge.y, z = heightAt(edge) }
    local ax, ay = vy, -vx
    local tx, ty, across = nil, nil, nil
    for _, e in ipairs(pieces) do
      if ofRoute(e) and M.segDist(e.a, e.b, edge) <= math.max(e.ra, e.rb) + 0.5 then
        local ux, uy = unit(e.b.x - e.a.x, e.b.y - e.a.y)
        if ux then
          local c = math.abs(ux * vx + uy * vy)
          if not across or c < across then tx, ty, across = ux, uy, c end
        end
      end
    end
    if tx and tx * ax + ty * ay < 0 then tx, ty = -tx, -ty end
    if tx then
      local s = M.BEND_TURN
      local rx, ry = unit((1 - s) * ax + s * tx, (1 - s) * ay + s * ty)
      if rx then ax, ay = rx, ry end
    end
    local dx, dy = -ay, ax   -- (the way it faces, away from the road: as fx, fy once turned)
    -- a drop by the road: the ground (as the game has it) well below the
    -- road's edge, or none within its reach, between the edge and the row's back
    local back = M.BEND_BACK
    local hEdge = probeGround and probeGround(edge.x, edge.y, edge.z)
    local drop = false
    if hEdge then
      for d = 0.5, M.BEND_BACK + M.BEND_DEPTH, 0.5 do
        local h = probeGround(edge.x + dx * d, edge.y + dy * d, hEdge)
        if not h or h < hEdge - M.BEND_DROP then drop = true; break end
      end
    end
    if drop then back = M.BEND_EDGE end
    local dist = back + M.BEND_DEPTH / 2
    return { x = edge.x + dx * dist, y = edge.y + dy * dist, z = edge.z, ax = ax, ay = ay, dx = dx, dy = dy, drop = drop }
  end
  -- (the point of the line s m on from start, while it still runs within
  -- BEND_LATER_TURN degrees of the way in)
  local function later(s, from, limit)
    from = from or start
    local bi, bt, bd = nil, nil, nil
    for i = 1, #cp.path - 1 do
      local a, b = cp.path[i], cp.path[i + 1]
      local ex, ey = b.x - a.x, b.y - a.y
      local l2 = ex * ex + ey * ey
      local t = l2 > 1e-9 and math.max(0, math.min(1, ((from.x - a.x) * ex + (from.y - a.y) * ey) / l2)) or 0
      local d = dist2d({ x = a.x + t * ex, y = a.y + t * ey }, from)
      if not bd or d < bd then bi, bt, bd = i, t, d end
    end
    if not bi then return nil end
    local left = s
    for i = bi, #cp.path - 1 do
      local a, b = cp.path[i], cp.path[i + 1]
      local ux, uy = unit(b.x - a.x, b.y - a.y)
      local l = dist2d(a, b) * (i == bi and (1 - bt) or 1)
      if ux then
        if ux * fx + uy * fy < math.cos(math.rad(limit or M.BEND_LATER_TURN)) then return nil end
        if left <= l then
          local f = (i == bi and bt or 0) + left / dist2d(a, b)
          return { x = a.x + (b.x - a.x) * f, y = a.y + (b.y - a.y) * f }, ux, uy
        end
      end
      left = left - l
    end
    return nil
  end
  -- (a point of the line, where it's off the road (the route's map is
  -- coarse): the middle of the route's road beside it instead, its way
  -- the road's there)
  local function snap(q, ux, uy)
    if not q or onRoad(q) then return q, ux, uy end
    local best, bq, bx, by = nil, nil, nil, nil
    for _, e in ipairs(pieces) do
      if ofRoute(e) then
        local ex, ey = e.b.x - e.a.x, e.b.y - e.a.y
        local l2 = ex * ex + ey * ey
        if l2 > 1e-9 then
          local t = math.max(0, math.min(1, ((q.x - e.a.x) * ex + (q.y - e.a.y) * ey) / l2))
          local c = { x = e.a.x + t * ex, y = e.a.y + t * ey }
          local d = dist2d(c, q)
          if d <= M.ON_ROAD + math.max(e.ra, e.rb) + 6 and (not best or d < best) then
            local wx, wy = unit(ex, ey)
            if wx * ux + wy * uy < 0 then wx, wy = -wx, -wy end
            best, bq, bx, by = d, c, wx, wy
          end
        end
      end
    end
    return bq, bx, by
  end
  -- (on a long bend: from part way round it, BEND_ALONG of its length)
  local from, vx, vy = start, fx, fy
  if (cp.bendLength or 0) > 0 and (M.BEND_ALONG or 0) > 0 then
    local q, ux, uy = later(M.BEND_ALONG * cp.bendLength, start, 180)
    q = snap(q, ux, uy)
    if q then from = q end
  end
  local first, why = site(from, vx, vy)
  if not first then return {}, why end
  -- Bent round with the road: its way at the row's two ends (the route's
  -- road's pieces nearest them), the turn between shared out
  local gentle = (cp.bendLength or 0) / math.rad(math.abs(turn)) >= M.BEND_GENTLE
  -- (the way of the route's road beside q: a piece q is alongside, not
  -- past its end, near enough to be the road it stands by)
  local function roadWay(q)
    local best, bx, by = nil, nil, nil
    for _, e in ipairs(pieces) do
      if ofRoute(e) then
        local ex, ey = e.b.x - e.a.x, e.b.y - e.a.y
        local l2 = ex * ex + ey * ey
        local t = l2 > 1e-9 and ((q.x - e.a.x) * ex + (q.y - e.a.y) * ey) / l2 or -1
        local d = M.segDist(e.a, e.b, q)
        if t >= 0 and t <= 1 and d <= math.max(e.ra, e.rb) + M.BEND_BACK + M.BEND_DEPTH + 2 and (not best or d < best) then
          best, bx, by = d, unit(ex, ey)
        end
      end
    end
    return bx, by
  end
  local function curveOf(list)
    local n = #list
    if n < 2 then return 0 end
    local a, b = list[1], list[n]
    local ux, uy = roadWay({ x = a.x - a.arx * len / 2, y = a.y - a.ary * len / 2 })
    local vx, vy = roadWay({ x = b.x + b.arx * len / 2, y = b.y + b.ary * len / 2 })
    if not (ux and vx) then return 0 end
    -- (each along the row's arrows)
    if ux * a.arx + uy * a.ary < 0 then ux, uy = -ux, -uy end
    if vx * b.arx + vy * b.ary < 0 then vx, vy = -vx, -vy end
    local t = M.signedAngle(ux, uy, vx, vy)
    if t * turn < 0 then return 0 end   -- (only round the way it turns)
    local c = t / (n - 1)
    return math.max(-M.BEND_CURVE_MAX, math.min(M.BEND_CURVE_MAX, c))
  end
  local function clear(list)
    for _, b in ipairs(list) do
      for _, e in ipairs({ -len / 2, 0, len / 2 }) do
        local q = { x = b.x + b.ax * e, y = b.y + b.ay * e }
        -- (its face towards the road, half its depth in front of its middle, clear too)
        if onRoad(q, M.BEND_EDGE + M.BEND_DEPTH / 2) or nearLine(q) < M.LINE_CLEAR then return false end
      end
    end
    return true
  end
  local away = turn > 0 and -1 or 1   -- (along the row: its (ax, ay) is to the right of the way in)
  -- the row of n at site si, its middle sh m along it; nil if it isn't clear
  local function try(si, n, sh)
    local list = {}
    local mx, my = si.x + si.ax * sh, si.y + si.ay * sh
    makeRow(list, 'bend', mx, my, si.z, si.dx, si.dy, n * len, turn > 0, len, 'bendOutside')
    -- (bent round: laid again from its middle and arrows)
    local arx, ary = list[1].arx, list[1].ary   -- (its middle's)
    local curve = curveOf(list)
    if curve ~= 0 then
      list = curvedRow(mx, my, si.z, arx, ary, n, len, curve)
      for k, b in ipairs(list) do b.key, b.first, b.type = 'bend:' .. k, k == 1, 'bendOutside' end
    end
    -- (the set it's kept as: its middle, its middle's arrows, its curve)
    local row = { x = mx, y = my, z = si.z, arx = arx, ary = ary, curve = curve }
    for _, b in ipairs(list) do b.row = row end
    return clear(list) and list or nil
  end
  -- BEND_COUNT barriers (BEND_MAX on a gentle bend: BEND_GENTLE m round or
  -- more, its turn over its length). Where they'd reach the road or the
  -- line: further round the bend (straight ahead from up to BEND_LATER m
  -- further along the line), else slid back away from the turn (up to
  -- BEND_SLIDE m: a shallow bend's road out runs close by straight ahead);
  -- fewer where they still would.
  local counts = {}
  if gentle then counts[1] = M.BEND_MAX end
  for n = M.BEND_COUNT, 1, -1 do counts[#counts + 1] = n end
  for _, n in ipairs(counts) do
    -- (fewer than BEND_MAX: its end on the turn's side where BEND_MAX's
    -- is, the barriers left off the other end)
    local anchor = -away * (M.BEND_MAX - n) * len / 2
    local used, list = first, try(first, n, anchor)
    for s = 1, M.BEND_LATER do
      if list then break end
      local p, ux, uy = later(s, from)
      if not p then break end
      p = snap(p, ux, uy)
      if not p then break end
      local si = site(p)
      if si then used, list = si, try(si, n, anchor) end
    end
    for sl = 0.5, M.BEND_SLIDE, 0.5 do
      if list then break end
      used, list = first, try(first, n, anchor + away * sl)
    end
    if list then
      return list, string.format('a row on its outside, %d barrier(s)%s', n, used.drop and ' (at the edge: a drop)' or '')
    end
  end
  return {}, 'no room on its outside'
end

-- The barriers for one checkpoint: cp = {pos, width; and for a turn of the
-- route's map, path (its line round the turn) and turn (degrees, positive
-- right)}, prevPos / nextPos the
-- checkpoints before and after it. graph = { nodes, index (M.index; made if
-- missing) }. length: one barrier's length (m).
-- Returns a list of { key, x, y, z, yaw } (yaw: degrees clockwise from the
-- game's +y that the model's +y is turned to), {} when there's nothing to
-- block, or nil when the roads there aren't known (no road graph near it).
-- Second result: why, for the log.
function M.planCheckpoint(cp, prevPos, nextPos, graph, length)
  local nodes = graph and graph.nodes
  if not nodes then return nil, 'no road graph' end
  graph.index = graph.index or M.index(nodes)
  -- (a long bend's junctions can be further off than SCAN)
  local reach = M.SCAN
  for _, q in ipairs(cp.span or {}) do reach = math.max(reach, dist2d(q, cp.pos) + M.ARM_RADIUS + M.ARM_NEAR) end
  local pieces = piecesNear(graph.index, cp.pos, reach)
  if #pieces == 0 then return nil, 'no road near it in the graph' end
  local adj = graph.index.adj
  local inx, iny = unit(cp.pos.x - prevPos.x, cp.pos.y - prevPos.y)
  local outx, outy = unit(nextPos.x - cp.pos.x, nextPos.y - cp.pos.y)
  if not (inx and outx) then return {}, 'checkpoints on top of each other' end
  local len = length or M.LENGTH
  local out = {}

  -- a turn of the route's map: every junction along its bend, each with
  -- straight on and the roads in and out from the line (on a hairpin the
  -- roads in and out leave the junction side by side, and their angle says
  -- little), the arrows the way the whole turn goes
  if cp.path and cp.turn and cp.span then
    local turn = cp.turn
    local dir = turn > 0 and 'right' or 'left'
    -- (its outside's row: only with no rows of the default set, a bendExit
    -- row or a junction's, which show the way already)
    local function withBend(list)
      if math.abs(turn) < M.BEND_MIN then return list, '' end
      if #list > 0 then return list, '; no row on its outside (the default set\'s rows show the way)' end
      local a = math.abs(turn)
      local radius = (cp.bendLength or 0) / math.rad(a)
      if radius > M.BEND_GRADUAL * a then
        return list, string.format('; no row on its outside (a gentle bend, %d m round)', math.floor(radius + 0.5))
      end
      local bend, note = bendRow(cp, pieces, inx, iny, turn, len)
      for _, b in ipairs(bend) do list[#list + 1] = b end
      return list, '; ' .. note
    end
    if math.abs(turn) < M.TURN_MIN then
      local list, note = withBend({})
      return list, string.format('turn %d deg, under %d%s', math.floor(turn + 0.5), M.TURN_MIN, note)
    end
    local centres = centresAlong(nodes, adj, pieces, cp.span)
    if #centres == 0 then
      -- no junction node along it: round the point of the line nearest the
      -- turn's corner (where its lines meet can be well off the road, on a
      -- rounded bend)
      local best, bd = cp.pos, nil
      for i = 1, #cp.path - 1 do
        local a, b = cp.path[i], cp.path[i + 1]
        local ex, ey = b.x - a.x, b.y - a.y
        local l2 = ex * ex + ey * ey
        local t = l2 > 1e-9 and math.max(0, math.min(1, ((cp.pos.x - a.x) * ex + (cp.pos.y - a.y) * ey) / l2)) or 0
        local q = { x = a.x + t * ex, y = a.y + t * ey, z = (a.z or 0) + t * ((b.z or 0) - (a.z or 0)) }
        local d = dist2d(q, cp.pos)
        if not bd or d < bd then best, bd = q, d end
      end
      local c, how, cd = centreOf(nodes, adj, pieces, best)
      centres = { { c = c, where = how == 'node' and string.format('junction node %.0f m off', cd)
                                    or 'no junction node: round the turn' } }
    end
    local notes = {}
    local withRows = {}   -- the centres that gave rows
    for n, ce in ipairs(centres) do
      local prefix = #centres > 1 and ('j' .. n .. '/') or ''
      local found = arms(nodes, adj, pieces, ce.c, M.ARM_RADIUS, cp.path)
      local before = #out
      local note
      -- another part of the route through it too (a figure of eight's
      -- crossing): which roads are free to block is a guess, so none are
      local crossed = false
      for _, s in ipairs(cp.others or {}) do
        if M.segDist(s[1], s[2], ce.c) <= M.CROSS_NEAR then crossed = true; break end
      end
      if crossed then
        note = string.format('the route crosses itself here (%s)', ce.where)
      elseif #found < 3 then
        note = string.format('%d road(s) leave within %d m (%s), not a junction', #found, M.ARM_RADIUS, ce.where)
      else
        local arrive, leave, fx, fy, inner = pathArms(cp.path, ce.c, M.ARM_RADIUS, found)
        if not arrive then
          note = string.format('the route passes it by (%d roads, %s)', #found, ce.where)
        elseif inner * turn <= 0 or math.abs(inner) < M.JUNCTION_TURN then
          -- (before or after the bend: nobody runs on from here)
          note = string.format('the route runs straight through it (%d deg; %d roads, %s)', math.floor(inner + 0.5), #found,
            ce.where)
        else
          local blocked, head = junctionRows(out, ce.c, found, arrive, leave, fx, fy, turn, inner, len, prefix, nodes, adj)
          note = string.format('%d road(s) blocked%s, %d roads, %s', blocked, head, #found, ce.where)
        end
      end
      if #out > before then withRows[#withRows + 1] = ce.c end
      notes[#notes + 1] = (#centres > 1 and ('junction ' .. n .. ': ') or '') .. note
    end
    -- two or more of its junctions with rows close together: one big
    -- junction (its parts taken for junctions of their own give rows that
    -- make little sense), given one long row instead
    local big = false
    for i = 1, #withRows do
      for j = i + 1, #withRows do
        if dist2d(withRows[i], withRows[j]) <= M.BIG_JUNCTION then big = true end
      end
    end
    if big then
      local long = longRow(cp, pieces, inx, iny, turn, len)
      return long, string.format('turn %d deg (%s), a big junction (%s): one long row straight ahead, %d barrier(s)',
        math.floor(turn + 0.5), dir, table.concat(notes, '; '), #long)
    end
    -- (a big junction, its parts taken for junctions of their own, can
    -- give rows on the route, rows over each other and too many: those
    -- are left out)
    local kept, dropped = keepRows(out, cp.path, cp.pos, len, cp.others)
    local left = dropped > 0 and string.format(', %d row(s) left out (on the route, over another or too many)', dropped) or ''
    local bendNote
    kept, bendNote = withBend(kept)
    return kept, string.format('turn %d deg (%s), %s, %d barrier(s)%s%s', math.floor(turn + 0.5), dir,
      table.concat(notes, '; '), #kept, left, bendNote)
  end

  -- a checkpoint: the junction at it; the road arrived on points back the
  -- way the route came, the one left on the way it goes
  local c, how, cd = centreOf(nodes, adj, pieces, cp.pos)
  local found = arms(nodes, adj, pieces, c, M.ARM_RADIUS)
  local where = how == 'node' and string.format('junction node %.0f m off', cd) or 'no junction node: round the checkpoint'
  if #found < 3 then
    return {}, string.format('%d road(s) leave within %d m (%s), not a junction', #found, M.ARM_RADIUS, where)
  end
  local arrive, leave, bestA, bestL = nil, nil, -2, -2
  for _, r in ipairs(found) do
    local a = -(r.x * inx + r.y * iny)
    if a > bestA then arrive, bestA = r, a end
  end
  for _, r in ipairs(found) do
    local l = r.x * outx + r.y * outy
    if r ~= arrive and l > bestL then leave, bestL = r, l end
  end
  if not (arrive and leave) then return {}, 'no road to arrive on or leave by' end
  local fx, fy = -arrive.x, -arrive.y
  local turn = M.signedAngle(fx, fy, leave.x, leave.y)
  if math.abs(turn) < M.TURN_MIN then
    return {}, string.format('turn %d deg, under %d (%d roads, %s)', math.floor(turn + 0.5), M.TURN_MIN, #found, where)
  end
  local blocked, head = junctionRows(out, c, found, arrive, leave, fx, fy, turn, turn, len, '', nodes, adj)
  return out, string.format('turn %d deg (%s), %d road(s) blocked%s, %d barrier(s), %d roads, %s', math.floor(turn + 0.5),
    turn > 0 and 'right' or 'left', blocked, head, #out, #found, where)
end

-- A plan (a list of barriers, as planCheckpoint gives) as sets: one per
-- row, { cp, type, x, y, z (its middle), arx, ary (the way its arrows
-- point, unit: its barriers stand in a line that way), count }. cp: the
-- checkpoint (index) they're for.
function M.toSets(list, cp)
  local rows, order = {}, {}
  for _, b in ipairs(list or {}) do
    local name = b.key:match('^(.*):%d+$') or b.key
    if not rows[name] then rows[name] = {}; order[#order + 1] = name end
    table.insert(rows[name], b)
  end
  local out = {}
  for _, name in ipairs(order) do
    local row = rows[name]
    local x, y, z = 0, 0, 0
    for _, b in ipairs(row) do x, y, z = x + b.x, y + b.y, z + (b.z or 0) end
    local n = #row
    local arx, ary = unit(row[1].arx or 1, row[1].ary or 0)
    local set = { cp = cp, type = row[1].type, x = x / n, y = y / n, z = z / n, arx = arx, ary = ary, count = n }
    -- (a row bent round: its middle, its middle's arrows and its curve)
    local r = row[1].row
    if r and r.curve and r.curve ~= 0 then
      set.x, set.y, set.z, set.curve = r.x, r.y, r.z or set.z, r.curve
      set.arx, set.ary = unit(r.arx, r.ary)
    end
    out[#out + 1] = set
  end
  return out
end

-- Sets (as toSets gives) as barriers to stand: each set's count, len m
-- apart along the way its arrows point, either side of its middle; keys
-- prefix .. the set's number .. ':' .. the barrier's.
function M.fromSets(sets, len, prefix)
  len = len or M.LENGTH
  local out = {}
  for i, st in ipairs(sets or {}) do
    local arx, ary = unit(st.arx or 1, st.ary or 0)
    local n = math.max(1, math.floor(st.count or 1))
    local len = M.LENGTHS[st.type] or len
    if arx and st.curve and st.curve ~= 0 and n > 1 then
      -- bent round
      for k, b in ipairs(curvedRow(st.x, st.y, st.z or 0, arx, ary, n, len, st.curve)) do
        b.key, b.first, b.type, b.cp = string.format('%s%d:%d', prefix or 'set', i, k), k == 1, st.type, st.cp
        out[#out + 1] = b
      end
    elseif arx then
      -- (the model's +x is the way its arrows point: see junctionRows' row)
      local yaw = deg(atan2(-ary, arx))
      for k = 1, n do
        local off = (k - (n + 1) / 2) * len
        out[#out + 1] = { key = string.format('%s%d:%d', prefix or 'set', i, k), x = st.x + arx * off, y = st.y + ary * off,
                          z = st.z or 0, yaw = yaw, arx = arx, ary = ary, ax = arx, ay = ary, first = k == 1,
                          type = st.type, cp = st.cp }
      end
    end
  end
  return out
end

-- The checkpoints to plan for: cps (a list of {pos, width}, or false where a
-- position isn't known), circuit, the car's position. A sprint's start and
-- finish have no turn; a circuit's checkpoints wrap round. Within range m of
-- the car, or keep m more for one that had barriers (had[i]). Returns a list
-- of { i, cp, prev, next }.
function M.candidates(cps, circuit, carPos, range, keep, had)
  local n = #cps
  local list = {}
  if n < 3 then return list end
  for i = 1, n do
    local cp = cps[i]
    local pi, ni = i - 1, i + 1
    if circuit then pi, ni = (i - 2) % n + 1, i % n + 1
    elseif i == 1 or i == n then cp = nil end
    local prev, nxt = cps[pi], cps[ni]
    if cp and prev and nxt then
      local d = carPos and dist2d(cp.pos, carPos) or 0
      if d <= range or (had and had[i] and d <= range + keep) then
        list[#list + 1] = { i = i, cp = cp, prev = prev.pos, next = nxt.pos }
      end
    end
  end
  return list
end

-- The turns of the route's map (closed: a circuit's, read as a loop): line, its points in game coordinates
-- ({x, y, z}, simplified: the corners of the line kept). A turn is a run of
-- bends the same way, each CORNER_BEND or more, no more than CORNER_JOIN m
-- apart (a corner driven round in two or three bends), adding up to TURN_MIN
-- or more. Returns a list of { pos (where the lines before and after it
-- meet), inx, iny, outx, outy (unit: the line's way before and after), turn
-- (degrees, positive right) }.
function M.corners(line, closed)
  local P = {}
  for _, p in ipairs(line or {}) do
    local q = P[#P]
    if not q or dist2d(p, q) > 0.5 then P[#P + 1] = p end
  end
  local out = {}
  if #P < 3 then return out end
  -- a circuit's map ends where it starts: read it as a loop, from the
  -- middle of its longest stretch, so a turn at the start line is one turn
  -- like any other (not cut in two at the line's ends)
  if closed and dist2d(P[1], P[#P]) <= M.CORNER_JOIN then
    local n = #P
    local best, bi = -1, 1
    for i = 1, n do
      local d = dist2d(P[i], P[i % n + 1])
      if d > best then best, bi = d, i end
    end
    local a, b = P[bi], P[bi % n + 1]
    local mid = { x = (a.x + b.x) / 2, y = (a.y + b.y) / 2, z = ((a.z or 0) + (b.z or 0)) / 2 }
    local L = { mid }
    for k = 1, n do L[#L + 1] = P[(bi + k - 1) % n + 1] end
    L[#L + 1] = mid
    P = {}
    for _, p in ipairs(L) do
      local q = P[#P]
      if not q or dist2d(p, q) > 0.5 then P[#P + 1] = p end
    end
  end
  local S = { 0 }   -- how far along the line each point is
  for i = 2, #P do S[i] = S[i - 1] + dist2d(P[i - 1], P[i]) end
  -- the line from d0 to d1 m along it
  local function cut(L, d0, d1)
    d0, d1 = math.max(0, d0), math.min(S[#L], d1)
    local function at(d)
      for i = 2, #L do
        if S[i] >= d then
          local t = (d - S[i - 1]) / math.max(1e-9, S[i] - S[i - 1])
          return { x = L[i - 1].x + t * (L[i].x - L[i - 1].x), y = L[i - 1].y + t * (L[i].y - L[i - 1].y),
                   z = (L[i - 1].z or 0) + t * ((L[i].z or 0) - (L[i - 1].z or 0)) }
        end
      end
      return L[#L]
    end
    local r = { at(d0) }
    for i = 1, #L do if S[i] > d0 and S[i] < d1 then r[#r + 1] = L[i] end end
    r[#r + 1] = at(d1)
    return r
  end
  local seg = {}
  for i = 1, #P - 1 do
    local ux, uy = unit(P[i + 1].x - P[i].x, P[i + 1].y - P[i].y)
    seg[i] = { x = ux, y = uy }
  end
  local groups = {}
  for i = 2, #P - 1 do
    local b = M.signedAngle(seg[i - 1].x, seg[i - 1].y, seg[i].x, seg[i].y)
    if math.abs(b) >= M.CORNER_BEND then
      local g = groups[#groups]
      if g and (b > 0) == (g.sum > 0) and dist2d(P[g.last], P[i]) <= M.CORNER_JOIN then
        g.sum, g.last = g.sum + b, i
        if math.abs(b) > g.most then g.most, g.at = math.abs(b), i end
      else
        groups[#groups + 1] = { sum = b, first = i, last = i, most = math.abs(b), at = i }
      end
    end
  end
  for _, g in ipairs(groups) do
    if math.abs(g.sum) >= math.min(M.TURN_MIN, M.BEND_MIN) then
      local a, b = seg[g.first - 1], seg[g.last]
      local pa, pb = P[g.first], P[g.last]
      -- where the line before (pa along a) meets the line after (pb along b)
      local pos = P[g.at]
      local den = a.x * b.y - a.y * b.x
      if math.abs(den) > 1e-6 then
        local t = ((pb.x - pa.x) * b.y - (pb.y - pa.y) * b.x) / den
        local q = { x = pa.x + a.x * t, y = pa.y + a.y * t, z = P[g.at].z or 0 }
        if dist2d(q, P[g.at]) <= M.CORNER_JOIN then pos = q end
      end
      -- the line round it, out to CORNER_PATH m from it either way
      local i0, i1 = g.first - 1, g.last + 1
      while i0 > 1 and dist2d(P[i0], pos) < M.CORNER_PATH do i0 = i0 - 1 end
      while i1 < #P and dist2d(P[i1], pos) < M.CORNER_PATH do i1 = i1 + 1 end
      local path = {}
      for i = i0, i1 do path[#path + 1] = P[i] end
      -- the bend itself, BEND_MARGIN m either side: where its junctions are
      local span = cut(P, S[g.first] - M.BEND_MARGIN, S[g.last] + M.BEND_MARGIN)
      -- the rest of the route, OTHER_GAP m along it from the bend either
      -- way (round a circuit's ends too): where it might cross this turn
      local total = S[#P]
      local function apart(s)
        local d = math.max(S[g.first] - s, s - S[g.last], 0)
        if closed and s < S[g.first] then d = math.min(d, total - S[g.last] + s) end
        if closed and s > S[g.last] then d = math.min(d, total - s + S[g.first]) end
        return d
      end
      local others = {}
      for i = 1, #P - 1 do
        if apart(S[i]) > M.OTHER_GAP and apart(S[i + 1]) > M.OTHER_GAP then others[#others + 1] = { P[i], P[i + 1] } end
      end
      out[#out + 1] = { pos = { x = pos.x, y = pos.y, z = pos.z or 0 }, inx = a.x, iny = a.y, outx = b.x, outy = b.y,
                        start = { x = pa.x, y = pa.y, z = pa.z or 0 },   -- (where its first bend is)
                        bendLength = S[g.last] - S[g.first],             -- (m from its first bend to its last)
                        turn = g.sum, path = path, span = span, others = others,
                        along = S[g.last], total = total }
    end
  end
  return out
end

-- The turns to plan for, from corners (M.corners), as M.candidates gives
-- checkpoints: { i (a key: 'turn1', ...), cp, prev, next, label }. Each is
-- named after the checkpoint nearest it (cps, as M.candidates takes them).
function M.cornerCandidates(corners, cps, circuit, carPos, range, keep, had)
  local list = {}
  for k, c in ipairs(corners) do
    local key = 'turn' .. k
    local d = carPos and dist2d(c.pos, carPos) or 0
    if d <= range or (had and had[key] and d <= range + keep) then
      local near, nd = nil, nil
      for i = 1, #cps do
        if cps[i] then
          local e = dist2d(cps[i].pos, c.pos)
          if not nd or e < nd then near, nd = i, e end
        end
      end
      local label = 'turn'
      if near then
        local name = M.label(near, #cps, circuit)
        label = nd <= M.CORNER_AT and ('turn at ' .. name) or string.format('turn %d m from %s', math.floor(nd + 0.5), name)
      end
      local r = M.CORNER_REACH
      list[#list + 1] = { i = key, label = label, near = near, corner = c,
                          cp = { pos = c.pos, width = near and cps[near].width or nil,
                                                         path = c.path, turn = c.turn, span = c.span,
                                                         others = c.others, start = c.start,
                                                         bendLength = c.bendLength },
                          prev = { x = c.pos.x - c.inx * r, y = c.pos.y - c.iny * r },
                          next = { x = c.pos.x + c.outx * r, y = c.pos.y + c.outy * r } }
    end
  end
  return list
end

-- ---------------------------------------------------------------------------
-- Roundabouts
-- ---------------------------------------------------------------------------
-- A roundabout is a closed, roundish loop of one-way roads (the game's links
-- carry oneWay, inNode and outNode). Where the route's line drives part of
-- it, from where it joins to where it leaves (the way it went round, legal
-- or not): rows across every other road leaving that part, across the ring
-- past where the route leaves it, and across it behind where the route
-- joins, the arrows the way the route goes round.

-- Does the game's link between nodes a and b only run a -> b (true), only
-- b -> a (false), or either way (nil)?
local function oneWayTo(nodes, a, b)
  local na, nb = nodes[a], nodes[b]
  if not (na and nb) then return nil end
  local v = (na.links or {})[b]
  if type(v) ~= 'table' then v = (nb.links or {})[a] end
  if type(v) ~= 'table' or not v.oneWay then return nil end
  if v.inNode == a or v.outNode == b then return true end
  if v.inNode == b or v.outNode == a then return false end
  return nil
end

-- The shortest loop of one-way roads back to node s (by length, not by
-- how many nodes: a longer way round can have fewer), as a list of node ids
-- in the way it runs, or nil (none within RING_MAX m).
local function loopThrough(nodes, adj, s)
  local function succ(u)
    local out = {}
    for l in pairs(adj[u] or {}) do if oneWayTo(nodes, u, l) == true then out[#out + 1] = l end end
    return out
  end
  local far, parent, done, open = { [s] = 0 }, {}, {}, { s }
  local best, bestEnd = nil, nil
  local visits = 0
  while #open > 0 and visits < 300 do
    -- the nearest open node (few enough for a plain search)
    local bi = 1
    for i = 2, #open do if far[open[i]] < far[open[bi]] then bi = i end end
    local u = table.remove(open, bi)
    if not done[u] then
      done[u] = true
      visits = visits + 1
      if best and far[u] >= best then break end
      for _, v in ipairs(succ(u)) do
        local d = far[u] + dist2d(nodes[u].pos, nodes[v].pos)
        if v == s then
          if d <= M.RING_MAX and (not best or d < best) then best, bestEnd = d, u end
        elseif d <= M.RING_MAX and (not far[v] or d < far[v]) and not done[v] then
          far[v], parent[v] = d, u
          open[#open + 1] = v
        end
      end
    end
  end
  if not bestEnd then return nil end
  local loop, k = {}, bestEnd
  while k ~= s do table.insert(loop, 1, k); k = parent[k] end
  table.insert(loop, 1, s)
  return loop
end

-- Does a loop (its points, in order) bend all the way round: cut into
-- RING_PARTS equal lengths, each bending RING_EVEN degrees or more? Each
-- point's bend is shared evenly over the loop either side of it, half way
-- to its neighbours but no more than RING_SPREAD m (so a few points far
-- apart round a small ring still share theirs, but a block's corners don't
-- reach along its sides).
function M.bendsEvenly(pts)
  local n = #pts
  local seg, total = {}, 0
  for i = 1, n do seg[i] = dist2d(pts[i], pts[i % n + 1]); total = total + seg[i] end
  if total <= 0 then return false end
  local bends, sum = {}, 0
  local at = 0   -- how far along the loop point i is
  for i = 1, n do
    local a, b, c = pts[(i - 2) % n + 1], pts[i], pts[i % n + 1]
    local ux, uy = unit(b.x - a.x, b.y - a.y)
    local vx, vy = unit(c.x - b.x, c.y - b.y)
    local t = (ux and vx) and M.signedAngle(ux, uy, vx, vy) or 0
    local before = math.min(seg[(i - 2) % n + 1] / 2, M.RING_SPREAD)
    local after = math.min(seg[i] / 2, M.RING_SPREAD)
    bends[i] = { from = at - before, to = at + after, t = t }
    sum = sum + t
    at = at + seg[i]
  end
  local way = sum >= 0 and 1 or -1
  local part = total / M.RING_PARTS
  for k = 0, M.RING_PARTS - 1 do
    local lo, hi, got = k * part, (k + 1) * part, 0
    for _, bd in ipairs(bends) do
      local w = bd.to - bd.from
      if w > 0 then
        -- (the loop wraps: a share before 0 is at its end)
        for _, shift in ipairs({ -total, 0, total }) do
          local o = math.min(hi, bd.to + shift) - math.max(lo, bd.from + shift)
          if o > 0 then got = got + bd.t * way * o / w end
        end
      end
    end
    if got < M.RING_EVEN then return false end
  end
  return true
end

-- Is a loop (node ids) a roundabout: six or more nodes, under RING_MAX m
-- round, round enough, bending gradually (no sharper than RING_BEND at a
-- node: one-way streets round a city block make a loop with square
-- corners) and all the way round (bendsEvenly: a block's corners can be
-- rounded)? Its length, signed area (positive anticlockwise) and centre too.
local function ringShape(nodes, loop)
  local n, len, area, cx, cy = #loop, 0, 0, 0, 0
  if n < 6 then return false end
  -- (a small ring's roads can kink where the roads off it meet it: a
  -- couple of sharp bends, a city block's three or four corners)
  local sharp = 0
  for i = 1, n do
    local a, b, c = nodes[loop[(i - 2) % n + 1]].pos, nodes[loop[i]].pos, nodes[loop[i % n + 1]].pos
    local ux, uy = unit(b.x - a.x, b.y - a.y)
    local vx, vy = unit(c.x - b.x, c.y - b.y)
    local bend = ux and vx and math.abs(M.signedAngle(ux, uy, vx, vy)) or 0
    if bend > M.RING_KINK then return false end
    if bend > M.RING_BEND then sharp = sharp + 1 end
  end
  if sharp > M.RING_KINKS then return false end
  for i = 1, n do
    local a, b = nodes[loop[i]].pos, nodes[loop[i % n + 1]].pos
    len = len + dist2d(a, b)
    area = area + (a.x * b.y - b.x * a.y) / 2
    cx, cy = cx + a.x, cy + a.y
  end
  local ok = len <= M.RING_MAX and len > 0 and math.abs(area) / (len * len) >= M.RING_ROUND
  if ok then
    local pts = {}
    for i = 1, n do pts[i] = nodes[loop[i]].pos end
    ok = M.bendsEvenly(pts)
  end
  return ok, len, area, { x = cx / n, y = cy / n }
end

-- How far along a line (a list of points) the point of it nearest q is, and
-- how far q is from it.
local function alongLine(line, q)
  local best, at, run = nil, 0, 0
  for i = 1, #line - 1 do
    local a, b = line[i], line[i + 1]
    local ex, ey = b.x - a.x, b.y - a.y
    local l2 = ex * ex + ey * ey
    local t = l2 > 1e-9 and math.max(0, math.min(1, ((q.x - a.x) * ex + (q.y - a.y) * ey) / l2)) or 0
    local d = sqrt((a.x + t * ex - q.x) ^ 2 + (a.y + t * ey - q.y) ^ 2)
    if not best or d < best then best, at = d, run + t * sqrt(l2) end
    run = run + sqrt(l2)
  end
  return at, best or math.huge
end

-- The point d m along a line, and the line's way there (unit).
local function pointAlong(line, d)
  local run = 0
  for i = 1, #line - 1 do
    local a, b = line[i], line[i + 1]
    local l = dist2d(a, b)
    if run + l >= d or i == #line - 1 then
      local t = l > 1e-9 and math.max(0, math.min(1, (d - run) / l)) or 0
      local ux, uy = unit(b.x - a.x, b.y - a.y)
      return { x = a.x + t * (b.x - a.x), y = a.y + t * (b.y - a.y), z = (a.z or 0) + t * ((b.z or 0) - (a.z or 0)) }, ux or 0, uy or 1
    end
    run = run + l
  end
  return line[#line], 0, 1
end

-- Does the route's line drive the road off a ring from ring node k through
-- l: out along it, not only past its mouth (a coarse line cutting across
-- the ring can pass a road's mouth it doesn't take, and cut the corner
-- onto the one it does)? A point ARM_FOLLOW m out along it within the
-- road's half width and RING_NEAR of the line; a road known for less than
-- that, its first piece's middle or its end; a road ending sooner (nothing
-- on past it), no.
local function armDriven(nodes, adj, ring, line, k, l)
  local a, b = nodes[k], nodes[l]
  local rad = math.max(a.radius or 3, b.radius or 3)
  local pts, prev, cur = { a.pos, b.pos }, k, l
  local run = dist2d(a.pos, b.pos)
  local deadEnd = false
  while run < M.ARM_FOLLOW do
    local nxt, cnt = nil, 0
    for m in pairs(adj[cur] or {}) do
      if m ~= prev then nxt = m; cnt = cnt + 1 end
    end
    deadEnd = cnt == 0
    if cnt ~= 1 or not nodes[nxt] or ring[nxt] then break end
    run = run + dist2d(nodes[cur].pos, nodes[nxt].pos)
    pts[#pts + 1] = nodes[nxt].pos
    prev, cur = cur, nxt
  end
  -- (a road that ends soon, nothing past it: not one the route leaves by)
  if deadEnd then return false end
  if run >= M.ARM_FOLLOW then
    local _, dq = alongLine(line, pointAlong(pts, M.ARM_FOLLOW))
    return dq <= rad + M.RING_NEAR
  end
  local _, dm = alongLine(line, { x = (a.pos.x + b.pos.x) / 2, y = (a.pos.y + b.pos.y) / 2 })
  local _, de = alongLine(line, pts[#pts])
  return math.min(dm, de) <= rad + M.RING_NEAR
end

-- The roundabouts the route's line (game coordinates) drives, near it within
-- range m of the car (or all, without carPos). graph = { nodes, index }.
-- A list of { key, nodes (the ring, the way it runs), along (m along the
-- line where the route joins it), centre, radius }.
function M.roundabouts(graph, line, carPos, range)
  local nodes = graph and graph.nodes
  if not (nodes and line and #line >= 2) then return {} end
  graph.index = graph.index or M.index(nodes)
  local index, adj = graph.index, graph.index.adj
  -- (what each node led to, kept with the search grid: the graph changes with it)
  index.rings = index.rings or { tried = {}, found = {} }
  local cache = index.rings
  local out, seen = {}, {}
  local L = 0
  for i = 1, #line - 1 do L = L + dist2d(line[i], line[i + 1]) end
  local d = 0
  while d <= L do
    local q = pointAlong(line, d)
    d = d + M.RING_STEP
    if not carPos or dist2d(q, carPos) <= range + M.RING_SEARCH then
      for _, e in ipairs(piecesNear(index, q, M.RING_SEARCH)) do
        for _, id in ipairs({ e.ia, e.ib }) do
          local n = nodes[id]
          if n and not cache.tried[id] and dist2d(n.pos, q) <= M.RING_SEARCH then
            cache.tried[id] = true
            local loop = loopThrough(nodes, adj, id)
            if loop then
              local ok, len, area, centre = ringShape(nodes, loop)
              if ok then
                local ids = {}
                for _, k in ipairs(loop) do ids[#ids + 1] = tostring(k) end
                table.sort(ids)
                local key = 'ring:' .. ids[1]
                do
                  local set = {}
                  for _, k in ipairs(loop) do set[k] = true end
                  -- (loops sharing roads: the shorter is the roundabout,
                  -- the longer runs out along an arm and back)
                  local keep = true
                  for other, r in pairs(cache.found) do
                    local shared = 0
                    for _, k in ipairs(r.nodes) do if set[k] then shared = shared + 1 end end
                    if shared >= 2 then
                      if r.len <= len + 0.01 then keep = false else cache.found[other] = nil end
                    end
                  end
                  if keep then cache.found[key] = { nodes = loop, len = len, area = area, centre = centre } end
                end
              end
            end
          end
        end
      end
    end
  end
  for key, r in pairs(cache.found) do
    if not seen[key] then
      seen[key] = true
      -- where the route drives it: the pieces near the line
      local n = #r.nodes
      local used, any = {}, false
      for i = 1, n do
        local a, b = nodes[r.nodes[i]], nodes[r.nodes[i % n + 1]]
        if a and b then
          -- (by its middle: the pieces either side of where the route joins
          -- and leaves share an end with the ones it drives)
          local mid = { x = (a.pos.x + b.pos.x) / 2, y = (a.pos.y + b.pos.y) / 2 }
          local _, near = alongLine(line, mid)
          if near <= math.max(a.radius or 3, b.radius or 3) + M.RING_NEAR then used[i], any = true, true end
        end
      end
      if any then
        -- the longest run of driven pieces, round the loop
        local bestStart, bestLen = nil, 0
        for i = 1, n do
          if used[i] and not used[(i - 2) % n + 1] then
            local k = 0
            while k < n and used[(i + k - 1) % n + 1] do k = k + 1 end
            if k > bestLen then bestStart, bestLen = i, k end
          end
        end
        if bestStart and bestLen < n then
          local first = r.nodes[bestStart]
          -- (piece i runs from node i to node i + 1: the run ends at the node after its last piece)
          local last = r.nodes[(bestStart + bestLen - 1) % n + 1]
          local aFirst = alongLine(line, nodes[first].pos)
          local aLast = alongLine(line, nodes[last].pos)
          local forward = aFirst <= aLast
          -- the ring the way the route goes round it, from where it joins to
          -- where it leaves: trimmed to the nodes whose roads off it the
          -- line drives (a piece beside the road it leaves by can look driven)
          local ring = {}
          for _, k in ipairs(r.nodes) do ring[k] = true end
          local way = {}
          for k = 0, bestLen do way[#way + 1] = r.nodes[(bestStart + k - 1) % n + 1] end
          if not forward then
            local rev = {}
            for i = #way, 1, -1 do rev[#rev + 1] = way[i] end
            way = rev
          end
          local function driven(k)
            for l in pairs(adj[k] or {}) do
              if not ring[l] and nodes[l] and armDriven(nodes, adj, ring, line, k, l) then return true end
            end
            return false
          end
          local i0, i1 = 1, #way
          while i0 < i1 and not driven(way[i0]) do i0 = i0 + 1 end
          while i1 > i0 and not driven(way[i1]) do i1 = i1 - 1 end
          if i1 > i0 then
            local t = {}
            for i = i0, i1 do t[#t + 1] = way[i] end
            way = t
          end
          out[#out + 1] = { key = key, nodes = r.nodes, len = r.len, area = r.area, centre = r.centre,
                            radius = r.len / (2 * math.pi), way = way, forward = forward,
                            along = alongLine(line, nodes[way[1]].pos) }
        end
      end
    end
  end
  return out
end

-- ---------------------------------------------------------------------------
-- Exits (sideExit rows): every road off the route at each junction it runs
-- through, not only where it turns.
-- ---------------------------------------------------------------------------

-- The junctions the route's line runs through within range m of carPos (nil:
-- all): graph nodes with three or more roads, the line within the node's
-- half width and ON_ROAD of it, those within ARM_RADIUS of one nearer the
-- line left out (a big junction's several nodes are one), none within
-- avoid's { q, radius } (a roundabout's: 2 radius and ARM_RADIUS). A list of
-- { c, along (m along the line), key } in the order the line passes them.
function M.exitJunctions(graph, line, carPos, range, avoid)
  local nodes = graph and graph.nodes
  if not nodes or not line or #line < 2 then return {} end
  graph.index = graph.index or M.index(nodes)
  local adj = graph.index.adj
  local list = {}
  for id, n in pairs(nodes) do
    if not carPos or not range or dist2d(n.pos, carPos) <= range then
      local k = 0
      for _ in pairs(adj[id] or {}) do k = k + 1 end
      if k >= 3 then
        local along, d = alongLine(line, n.pos)
        if d <= (n.radius or 3) + M.ON_ROAD then
          local far = true
          for _, a in ipairs(avoid or {}) do
            if dist2d(a.q, n.pos) <= 2 * a.radius + M.ARM_RADIUS then far = false; break end
          end
          if far then list[#list + 1] = { c = { x = n.pos.x, y = n.pos.y, z = n.pos.z or 0 }, along = along, d = d } end
        end
      end
    end
  end
  table.sort(list, function(a, b) return a.d < b.d end)
  local out = {}
  for _, j in ipairs(list) do
    local near = false
    for _, o in ipairs(out) do if dist2d(o.c, j.c) <= M.ARM_RADIUS then near = true; break end end
    if not near then out[#out + 1] = j end
  end
  table.sort(out, function(a, b) return a.along < b.along end)
  for _, j in ipairs(out) do j.key = 'exit' .. math.floor(j.along / 10 + 0.5) end
  return out
end

-- The part of a line within reach m along it either side of d m along it.
local function lineAround(line, d, reach)
  local out, run = {}, 0
  for i = 1, #line do
    if i > 1 then run = run + dist2d(line[i - 1], line[i]) end
    -- (from the point before the window to the one after it: a long
    -- straight piece of the line can span the whole of it)
    if run >= d - reach then
      if #out == 0 and i > 1 then out[1] = line[i - 1] end
      out[#out + 1] = line[i]
      if run > d + reach then break end
    end
  end
  return out
end

-- Does another part of the line pass within CROSS_NEAR of c (along m
-- along it): more than 3 CROSS_NEAR along from there.
function M.crossedAt(line, c, along)
  local run = 0
  for i = 1, #line - 1 do
    local l = dist2d(line[i], line[i + 1])
    if (run + l < along - 3 * M.CROSS_NEAR or run > along + 3 * M.CROSS_NEAR)
        and M.segDist(line[i], line[i + 1], c) <= M.CROSS_NEAR then
      return true
    end
    run = run + l
  end
  return false
end

-- A junction's exit rows (j from exitJunctions): across every road off it
-- but the two the route's line takes, made (EXIT_DRIVE or more drivable;
-- one way in or not), EXIT_FEWER fewer barriers than straight on (EXIT_MAX
-- at most), the arrows (the race barrier's lines) the way the route
-- goes on. Returns the list and a note for the log.
function M.planExits(j, graph, line, length)
  local nodes = graph and graph.nodes
  if not nodes then return nil, 'no road graph' end
  graph.index = graph.index or M.index(nodes)
  local adj = graph.index.adj
  local c = j.c
  -- (another part of the route through it, or near: a crossing, as for a
  -- turn's rows, none; the line more than 3 CROSS_NEAR along from here)
  if M.crossedAt(line, c, j.along) then return {}, 'another part of the route passes it' end
  local pieces = piecesNear(graph.index, c, M.SCAN)
  if #pieces == 0 then return nil, 'no road near it in the graph' end
  local path = lineAround(line, j.along, M.SCAN)
  local found = arms(nodes, adj, pieces, c, M.ARM_RADIUS, path)
  local arrive, leave, fx, fy = pathArms(path, c, M.ARM_RADIUS, found)
  if not arrive then return {}, 'the line doesn\'t run through it' end
  -- (a road joining the one the route arrives or leaves on at a shallow
  -- angle, a slip road, is in the same arm: where it crosses the circle
  -- the line doesn't, by its own half width and ON_ROAD, a road of its own)
  local function split(r)
    local own, other = {}, {}
    for _, q in ipairs(r.pts) do
      local near = false
      for i = 1, #path - 1 do
        if M.segDist(path[i], path[i + 1], q) <= q.own + M.ON_ROAD then near = true; break end
      end
      if near then own[#own + 1] = q else other[#other + 1] = q end
    end
    if #own == 0 or #other == 0 then return r end
    for _, q in ipairs(other) do
      local ux, uy = unit(q.x - c.x, q.y - c.y)
      found[#found + 1] = { x = ux, y = uy, pts = { q }, radius = q.radius }
    end
    local rad = 0
    for _, q in ipairs(own) do rad = math.max(rad, q.radius) end
    local kept = { x = r.x, y = r.y, pts = own, radius = rad }
    for i, f in ipairs(found) do if f == r then found[i] = kept end end
    return kept
  end
  arrive, leave = split(arrive), split(leave)
  -- (one way or not: a time trial needn't keep to the rules of the road;
  -- but a road joining from behind, an on-ramp, would take turning nearly
  -- all the way back: left open, by its row's lean, below)
  -- (the way a road runs further out, EXIT_OUT_FROM to EXIT_OUT_TO m along
  -- it past where it crosses the circle: followed out from there, at each
  -- node the way on nearest straight on; nil where it ends before that)
  local function runsOut(r)
    local q = r.pts[1]
    local e = q.piece
    local prev, cur = e.ia, e.ib
    if dist2d(e.a, c) > dist2d(e.b, c) then prev, cur = e.ib, e.ia end
    local at, run = q, 0
    local from, to
    for _ = 1, 64 do
      local n = nodes[cur]
      if not n then break end
      local l = dist2d(at, n.pos)
      local function point(d) local t = l > 0 and (d - run) / l or 0
        return { x = at.x + (n.pos.x - at.x) * t, y = at.y + (n.pos.y - at.y) * t } end
      if not from and run + l >= M.EXIT_OUT_FROM then from = point(M.EXIT_OUT_FROM) end
      if run + l >= M.EXIT_OUT_TO then to = point(M.EXIT_OUT_TO); break end
      run = run + l
      local ux, uy = unit(n.pos.x - at.x, n.pos.y - at.y)
      local best, bd = nil, nil
      for k in pairs(adj[cur] or {}) do
        local m = nodes[k]
        if k ~= prev and m and ux then
          local vx, vy = unit(m.pos.x - n.pos.x, m.pos.y - n.pos.y)
          local d = vx and (ux * vx + uy * vy) or -2
          if not bd or d > bd then best, bd = k, d end
        end
      end
      if not best then break end
      at, prev, cur = n.pos, cur, best
    end
    if not (from and to) then return nil end
    return unit(to.x - from.x, to.y - from.y)
  end
  local backX, backY = runsOut(arrive)
  local function keep(r)
    -- (one leaving on the side arrived from, within EXIT_BACK_SIDE of
    -- it, that further out runs back alongside it: a slip road joining
    -- from behind, curving in to meet it)
    if r.x * arrive.x + r.y * arrive.y >= math.cos(math.rad(M.EXIT_BACK_SIDE)) then
      local ox, oy = runsOut(r)
      if ox and backX and ox * backX + oy * backY >= math.cos(math.rad(M.EXIT_ALONGSIDE)) then return false end
    end
    local drive
    for _, q in ipairs(r.pts) do
      if q.piece.drive then drive = math.max(drive or 0, q.piece.drive) end
    end
    return drive == nil or drive >= M.EXIT_DRIVE
  end
  local out = {}
  local len = length or M.LENGTHS.sideExit or M.LENGTH
  local n = junctionRows(out, c, found, arrive, leave, fx, fy, 0, 0, len, j.key .. ':', nodes, adj,
    { kind = 'sideExit', keep = keep, fewer = M.EXIT_FEWER, most = M.EXIT_MAX })
  -- (a row with a barrier end within LINE_CLEAR of the line, as a turn's:
  -- left out. Where the line runs off its road's middle, the road it's on
  -- can be taken for another: the row'd stand across the route)
  local onLine = {}
  -- (and one whose road, where its row stands, runs back EXIT_LEAN or
  -- more past square to the way the route arrives and to the way it
  -- leaves: a road joining from behind, or curving round to; its arrows,
  -- square to it, lean that far away from the route. By the road, not the
  -- arrows: for a road nearly straight back, which way they point is a
  -- toss-up. Both: at a turn, a road on the far side of it is square to
  -- the one, well behind the other)
  local leans = {}
  local function back(b, wx, wy)
    -- (the road's way out from the junction there: square to the row)
    local ux, uy = -b.ay, b.ax
    if ux * (b.x - c.x) + uy * (b.y - c.y) < 0 then ux, uy = -ux, -uy end
    return deg(math.acos(math.max(-1, math.min(1, ux * wx + uy * wy)))) - 90
  end
  for _, b in ipairs(out) do
    if math.min(back(b, -arrive.x, -arrive.y), back(b, leave.x, leave.y)) >= M.EXIT_LEAN then
      leans[b.key:match('^(.*):%d+$')] = true
    end
  end
  for _, b in ipairs(out) do
    for _, e in ipairs({ -len / 2, 0, len / 2 }) do
      local q = { x = b.x + b.ax * e, y = b.y + b.ay * e }
      for i = 1, #path - 1 do
        if M.segDist(path[i], path[i + 1], q) < M.LINE_CLEAR then onLine[b.key:match('^(.*):%d+$')] = true end
      end
    end
  end
  local kept = {}
  for _, b in ipairs(out) do
    local k = b.key:match('^(.*):%d+$')
    if not onLine[k] and not leans[k] then kept[#kept + 1] = b end
  end
  local lined, leaned = 0, 0
  for k in pairs(onLine) do lined = lined + 1 end
  for k in pairs(leans) do if not onLine[k] then leaned = leaned + 1 end end
  local open = {}
  if lined > 0 then open[#open + 1] = string.format('%d with a row on the route\'s line', lined) end
  if leaned > 0 then open[#open + 1] = string.format('%d joining from behind', leaned) end
  return kept, string.format('%d road(s) off of %d blocked%s', n - lined - leaned, #found - 2,
    #open > 0 and ' (left open: ' .. table.concat(open, ', ') .. ')' or '')
end

-- Exit barriers (sideExit) left out where another row's barrier, not an
-- optional row's, stands within EXIT_COVERED m (a turn's rows block that
-- road already). list: barriers or sets, each { x, y, type }.
function M.dropCovered(list)
  local others = {}
  for _, b in ipairs(list) do
    if b.type ~= 'sideExit' and not M.OPTIONAL[b.type] then others[#others + 1] = b end
  end
  if #others == 0 then return list end
  local out = {}
  for _, b in ipairs(list) do
    local covered = false
    if b.type == 'sideExit' then
      for _, o in ipairs(others) do
        if dist2d(o, b) <= M.EXIT_COVERED then covered = true; break end
      end
    end
    if not covered then out[#out + 1] = b end
  end
  return out
end


-- A row of barriers centred at (px, py, pz) across direction (dx, dy) (the
-- road's way, unit), width m wide; right: its arrows to the right of
-- someone looking along (dx, dy), else to the left. Added to list.
makeRow = function(list, key, px, py, pz, dx, dy, width, right, len, kind)
  local ax, ay = dy, -dx
  local count = math.max(1, math.min(M.MAX_PER_ROAD, math.ceil(width / len - 0.01)))
  local yx, yy = dx, dy
  if not right then yx, yy = -dx, -dy end
  local yaw = deg(atan2(yx, yy))
  local arx, ary = yy, -yx
  if M.FLIP then yaw, arx, ary = yaw + 180, -arx, -ary end
  for k = 1, count do
    local off = (k - (count + 1) / 2) * len
    list[#list + 1] = { key = string.format('%s:%d', key, k), x = px + ax * off, y = py + ay * off, z = pz,
                        yaw = yaw, arx = arx, ary = ary, first = k == 1, ax = ax, ay = ay, type = kind }
  end
end

-- The barriers for a roundabout (from M.roundabouts) the route's line
-- drives: a list of { key, x, y, z, yaw, ... }, and why (for the log).
function M.planRoundabout(r, graph, line, length)
  local nodes = graph and graph.nodes
  if not nodes then return nil, 'no road graph' end
  local adj = graph.index.adj
  local len = length or M.LENGTH
  local n, ring = #r.nodes, {}
  for _, k in ipairs(r.nodes) do ring[k] = true end
  for _, k in ipairs(r.nodes) do if not nodes[k] then return nil, 'roundabout: its roads not known' end end
  -- the ring the way the route goes round it, from where it joins to where
  -- it leaves (M.roundabouts)
  local way = r.way
  local function step(i, d) return r.nodes[(i - 1 + d) % n + 1] end
  local idx = {}
  for i, k in ipairs(r.nodes) do idx[k] = i end
  local dir = r.forward and 1 or -1
  -- going round clockwise (seen from above): the arrows point right looking out from the ring
  local clockwise = (r.area < 0) == r.forward
  local out = {}
  -- (are both ends of each barrier clear of the ring's road?)
  local function clearOfRing(list)
    for _, b in ipairs(list) do
      for _, e in ipairs({ -len / 2, len / 2 }) do
        local q = { x = b.x + b.ax * e, y = b.y + b.ay * e }
        for i = 1, n do
          local a, c = nodes[r.nodes[i]], nodes[r.nodes[i % n + 1]]
          if M.segDist(a.pos, c.pos, q) < math.max(a.radius or 3, c.radius or 3) + M.MOUTH_GAP then return false end
        end
      end
    end
    return true
  end
  -- a road off the ring: from ring node k through l, on along nodes with
  -- two roads, as a line of points
  local function armLine(k, l)
    local pts, prev, cur = { nodes[k].pos, nodes[l].pos }, k, l
    local run = dist2d(nodes[k].pos, nodes[l].pos)
    while run < M.RING_CLEAR + 10 do
      local nxt, cnt = nil, 0
      for m in pairs(adj[cur] or {}) do
        if m ~= prev then nxt = m; cnt = cnt + 1 end
      end
      if cnt ~= 1 or not nodes[nxt] or ring[nxt] then break end
      run = run + dist2d(nodes[cur].pos, nodes[nxt].pos)
      pts[#pts + 1] = nodes[nxt].pos
      prev, cur = cur, nxt
    end
    return pts
  end
  local c = r.centre
  -- the island: the ring's road's inner edge, its radius the nearest it
  -- comes to the centre
  local island = math.huge
  for i = 1, n do
    local a, b = nodes[r.nodes[i]], nodes[r.nodes[i % n + 1]]
    island = math.min(island, M.segDist(a.pos, b.pos, c) - math.max(a.radius or 3, b.radius or 3))
  end
  island = island - M.ISLAND_GAP
  local blocked = 0
  for _, k in ipairs(way) do
    for l in pairs(adj[k] or {}) do
      if not ring[l] and nodes[l] then
        -- (not the roads the route joins and leaves by: its line drives them;
        -- nor, from a medium roundabout up, a one-way road in, such as a
        -- split road's lane in: only against its traffic is it a way off)
        local a, b = nodes[k], nodes[l]
        local inOnly = island >= M.ISLAND_MEDIUM and oneWayTo(nodes, l, k) == true
        if not armDriven(nodes, adj, ring, line, k, l) and not inOnly then
          local pts = armLine(k, l)
          local width = 2 * (b.radius or 3)
          local d, list = (a.radius or 3) + M.MOUTH_GAP + 1, nil
          repeat
            local p, ux, uy = pointAlong(pts, d)
            list = {}
            makeRow(list, 'arm' .. tostring(l), p.x, p.y, p.z, ux, uy, width, clockwise, len, 'ringArm')
            d = d + 1
          until clearOfRing(list) or d > M.RING_CLEAR
          for _, e in ipairs(list) do out[#out + 1] = e end
          blocked = blocked + 1
        end
      end
    end
  end
  -- across the ring past where the route leaves it (arrows out, to the exit)
  -- and behind where it joins (arrows in)
  local function ringLine(from, d1)
    local pts, k = { nodes[from].pos }, from
    local run = 0
    for _ = 1, n do
      local nxt = step(idx[k], d1)
      run = run + dist2d(nodes[k].pos, nodes[nxt].pos)
      pts[#pts + 1] = nodes[nxt].pos
      k = nxt
      if run >= M.RING_CLEAR + 5 then break end
    end
    return pts
  end
  -- (are both ends of each barrier clear of the route's own road: its line,
  -- by a road's half width and MOUTH_GAP?)
  local function clearOfLine(list, rad)
    for _, b in ipairs(list) do
      for _, e in ipairs({ -len / 2, len / 2 }) do
        local _, dq = alongLine(line, { x = b.x + b.ax * e, y = b.y + b.ay * e })
        if dq < rad + M.MOUTH_GAP then return false end
      end
    end
    return true
  end
  local count = island >= M.RING_ISLAND_MIN and math.min(M.ISLAND_MAX, math.floor(2 * island * 0.85 / len) - M.ISLAND_SPARE) or 0
  -- (a small roundabout's: one, any more too wide for it)
  if island < M.ISLAND_MEDIUM then count = math.min(count, M.ISLAND_SMALL_MAX) end
  -- across the ring past where the route leaves it; on a small roundabout
  -- (its island under ISLAND_MEDIUM) only where it leaves by the first road
  -- off it (one further round can be seen across it from the entry, as if
  -- it were the way)
  local rows = {}
  if island >= M.ISLAND_MEDIUM or blocked == 0 then rows[1] = { way[#way], dir, 1, 'past' } end
  -- (is a point on the island, clear of the ring's road by ISLAND_GAP?)
  local function onIsland(q)
    for i = 1, n do
      local a, b = nodes[r.nodes[i]], nodes[r.nodes[i % n + 1]]
      if M.segDist(a.pos, b.pos, q) < math.max(a.radius or 3, b.radius or 3) + M.ISLAND_GAP then return false end
    end
    -- (inside the ring: the ring winds round it)
    local wind = 0
    for i = 1, n do
      local a, b = nodes[r.nodes[i]].pos, nodes[r.nodes[i % n + 1]].pos
      if (a.y > q.y) ~= (b.y > q.y) and q.x < a.x + (q.y - a.y) / (b.y - a.y) * (b.x - a.x) then wind = wind + 1 end
    end
    return wind % 2 == 1
  end
  -- the ring as a distance round it (r.nodes in order), and the point any
  -- distance round
  local cum, total = { 0 }, 0
  for i = 1, n do
    total = total + dist2d(nodes[r.nodes[i]].pos, nodes[r.nodes[i % n + 1]].pos)
    cum[i + 1] = total
  end
  local function ringAt(sd)
    sd = sd % total
    for i = 1, n do
      if sd <= cum[i + 1] then
        local pa, pb = nodes[r.nodes[i]].pos, nodes[r.nodes[i % n + 1]].pos
        local u = cum[i + 1] > cum[i] and (sd - cum[i]) / (cum[i + 1] - cum[i]) or 0
        return { x = pa.x + (pb.x - pa.x) * u, y = pa.y + (pb.y - pa.y) * u }
      end
    end
    return nodes[r.nodes[1]].pos
  end
  local placed = false
  if count >= 1 and total > 0 and island >= M.ISLAND_BIG then
    -- a big roundabout's (its road joined near enough along it, straight
    -- ahead only reaching the island far round): along the island's edge
    -- just before where the route joins, so it's ahead while still coming
    -- in, ending ISLAND_BEFORE short of it; its arrows the way round; in by
    -- up to ISLAND_IN, or fewer, until both its ends are on the island
    local j = nodes[way[1]].pos
    local sj = cum[idx[way[1]]]
    for k = count, 1, -1 do
      local half = k * len / 2
      local sc = sj - dir * (M.ISLAND_BEFORE + half)
      local c0 = ringAt(sc)
      local pa, pb = ringAt(sc - dir * math.max(half, 3)), ringAt(sc + dir * math.max(half, 3))
      local tx, ty = unit(pb.x - pa.x, pb.y - pa.y)
      if tx then
        -- in, towards the island: its edge the first of it that way
        local e, nx, ny = nil, nil, nil
        for _, sgn in ipairs({ 1, -1 }) do
          local gx, gy = ty * sgn, -tx * sgn
          local t = 0
          while not e and t <= 30 do
            local q = { x = c0.x + gx * t, y = c0.y + gy * t }
            if onIsland(q) then e, nx, ny = q, gx, gy end
            t = t + 0.25
          end
          if e then break end
        end
        if e then
          local s = 0
          while s <= M.ISLAND_IN and not placed do
            local q = { x = e.x + nx * s, y = e.y + ny * s }
            local ends = { { x = q.x + tx * half, y = q.y + ty * half }, { x = q.x - tx * half, y = q.y - ty * half } }
            if onIsland(q) and onIsland(ends[1]) and onIsland(ends[2]) then
              -- looking in, (nx, ny), right is (ny, -nx): its arrows (tx, ty)
              local right = tx * ny + ty * -nx > 0
              local list = {}
              makeRow(list, 'island', q.x, q.y, j.z, nx, ny, k * len - 0.01, right, len, 'ringIsland')
              for _, e2 in ipairs(list) do out[#out + 1] = e2 end
              placed = true
            end
            s = s + 0.25
          end
        end
      end
      if placed then break end
    end
  elseif count >= 1 and total > 0 and island >= M.ISLAND_MEDIUM then
    -- a medium roundabout's: at the head of the island, its edge's nearest
    -- point to where the route joins, facing back at it (the middle of the
    -- road coming in), its arrows the way round; in by up to ISLAND_IN, or
    -- fewer, until both its ends are on the island, then ISLAND_BACK further
    -- (clear of the road)
    local j = nodes[way[1]].pos
    local e, et = nil, nil
    for a = 0, 359, 2 do
      local gx, gy = math.sin(math.rad(a)), math.cos(math.rad(a))
      local t = 0
      while t <= (et or 30) do
        local q = { x = j.x + gx * t, y = j.y + gy * t }
        if onIsland(q) then
          if not et or t < et then e, et = q, t end
          break
        end
        t = t + 0.25
      end
    end
    local nx, ny
    if e then nx, ny = unit(e.x - j.x, e.y - j.y) end
    if nx then
      -- the way round there: the ring's road nearest the head
      local si, sd = 1, math.huge
      for i = 1, n do
        local d = M.segDist(nodes[r.nodes[i]].pos, nodes[r.nodes[i % n + 1]].pos, e)
        if d < sd then si, sd = i, d end
      end
      local pa, pb = nodes[r.nodes[si]].pos, nodes[r.nodes[si % n + 1]].pos
      local rx, ry = unit((pb.x - pa.x) * dir, (pb.y - pa.y) * dir)
      local tx, ty = ny, -nx
      if rx and tx * rx + ty * ry < 0 then tx, ty = -tx, -ty end
      for k = count, 1, -1 do
        local half = k * len / 2
        local function fits(s)
          local q = { x = e.x + nx * s, y = e.y + ny * s }
          local ends = { { x = q.x + tx * half, y = q.y + ty * half }, { x = q.x - tx * half, y = q.y - ty * half } }
          return onIsland(q) and onIsland(ends[1]) and onIsland(ends[2]), q
        end
        local s = 0
        while s <= M.ISLAND_IN and not placed do
          -- (set back from where it first fits)
          local ok, q = fits(s)
          if ok then ok, q = fits(s + M.ISLAND_BACK) end
          if ok then
            -- looking in, (nx, ny), right is (ny, -nx)
            local right = tx * ny + ty * -nx > 0
            local list = {}
            makeRow(list, 'island', q.x, q.y, j.z, nx, ny, k * len - 0.01, right, len, 'ringIsland')
            for _, e2 in ipairs(list) do out[#out + 1] = e2 end
            placed = true
          end
          s = s + 0.25
        end
        if placed then break end
      end
    end
  elseif count >= 1 then
    -- a small roundabout's: a row on the island straight ahead of where the
    -- route joins: on its edge where the way it arrives, carried on, first
    -- comes clear of the ring's road, square to that way (facing it), its
    -- arrows the way round; on in by up to ISLAND_IN, or fewer, until both
    -- its ends are on the island (not further across it, out of sight)
    local j = nodes[way[1]].pos
    -- the ways tried: along the road the route arrives by (off the ring,
    -- the one its line drives), the line's own way (it cuts corners), and
    -- straight at the middle
    local dirs = {}
    local bestArm, bestD = nil, nil
    for l in pairs(adj[way[1]] or {}) do
      if not ring[l] and nodes[l] then
        local m = { x = (nodes[l].pos.x + j.x) / 2, y = (nodes[l].pos.y + j.y) / 2 }
        local _, dm = alongLine(line, m)
        if not bestD or dm < bestD then bestArm, bestD = l, dm end
      end
    end
    if bestArm then
      local ax, ay = unit(j.x - nodes[bestArm].pos.x, j.y - nodes[bestArm].pos.y)
      if ax then dirs[#dirs + 1] = { ax, ay } end
    end
    local at = alongLine(line, j)
    local q0 = pointAlong(line, math.max(0, at - 15))
    local lx, ly = unit(j.x - q0.x, j.y - q0.y)
    if lx then dirs[#dirs + 1] = { lx, ly } end
    local cx, cy = unit(c.x - j.x, c.y - j.y)
    if cx then dirs[#dirs + 1] = { cx, cy } end
    local far = 2 * r.radius + 20
    -- (the island's edge faced along a way: the first of it, and how far)
    local function edgeAlong(fx, fy)
      local t = 0
      while t <= far do
        local q = { x = j.x + fx * t, y = j.y + fy * t }
        if onIsland(q) then return q, t end
        t = t + 0.25
      end
    end
    for _, f in ipairs(dirs) do
      local fx, fy = f[1], f[2]
      -- (one that runs along the ring, not into it, is no good)
      if not cx or fx * cx + fy * cy >= 0.3 then
        -- the island's edge faced: the first of it along the way; where
        -- that's past ISLAND_REACH (a way in near enough along the ring, as
        -- onto a big roundabout, comes clear of its road only far round),
        -- the way turned towards the middle until it's that near
        local e, t = edgeAlong(fx, fy)
        if cx and (not e or t > M.ISLAND_REACH) then
          e = nil
          local turn = M.signedAngle(fx, fy, cx, cy)
          local steps = math.ceil(math.abs(turn) / 10)
          for k = 1, steps do
            local a = math.rad(-turn * k / steps)   -- (signedAngle turns clockwise)
            local gx, gy = fx * math.cos(a) - fy * math.sin(a), fx * math.sin(a) + fy * math.cos(a)
            local q, tq = edgeAlong(gx, gy)
            if q and tq <= M.ISLAND_REACH then e, fx, fy = q, gx, gy; break end
          end
        end
        if e then
          -- the ring's road nearest there, as a distance round it
          -- (by a corner of the ring, as near the road either side of it:
          -- the way between)
          local near = {}
          for i = 1, n do
            local pa, pb = nodes[r.nodes[i]].pos, nodes[r.nodes[i % n + 1]].pos
            local sx, sy = pb.x - pa.x, pb.y - pa.y
            local l2 = sx * sx + sy * sy
            local u = l2 > 0 and math.max(0, math.min(1, ((e.x - pa.x) * sx + (e.y - pa.y) * sy) / l2)) or 0
            near[i] = { d = M.segDist(pa, pb, e), s = cum[i] + u * (cum[i + 1] - cum[i]) }
          end
          table.sort(near, function(x, y) return x.d < y.d end)
          local s0, sum, cnt = near[1].s, 0, 0
          for _, h in ipairs(near) do
            if h.d > near[1].d + 0.5 then break end
            local off = (h.s - s0 + total / 2) % total - total / 2
            sum, cnt = sum + off, cnt + 1
          end
          s0 = s0 + sum / cnt
          do
            for k = count, 1, -1 do
              local half = k * len / 2
              -- the way round there (to point the arrows): from as far
              -- round the ring before it to as far after (across a corner of
              -- the ring, the way between)
              local span = math.max(half, 3)
              local pa, pb = ringAt(s0 - dir * span), ringAt(s0 + dir * span)
              local rx, ry = unit(pb.x - pa.x, pb.y - pa.y)
              -- the row square to the way in, facing it (a slantwise edge,
              -- as where a big roundabout's road joins it near enough along
              -- it, would have it end on), its arrows the way round
              local nx, ny = fx, fy
              local tx, ty = fy, -fx
              if rx and tx * rx + ty * ry < 0 then tx, ty = -tx, -ty end
              -- (slid along itself, the way in still meeting it, where the
              -- edge curves away across one end)
              local s = 0
              while s <= M.ISLAND_IN and not placed do
                local u = 0
                while u <= half and not placed do
                  for _, sgn in ipairs(u > 0 and { 1, -1 } or { 1 }) do
                    if not placed then
                      local q = { x = e.x + nx * s + tx * u * sgn, y = e.y + ny * s + ty * u * sgn }
                      local ends = { { x = q.x + tx * half, y = q.y + ty * half }, { x = q.x - tx * half, y = q.y - ty * half } }
                      if onIsland(q) and onIsland(ends[1]) and onIsland(ends[2]) then
                        -- looking in, (nx, ny), right is (ny, -nx)
                        local right = tx * ny + ty * -nx > 0
                        local list = {}
                        makeRow(list, 'island', q.x, q.y, j.z, nx, ny, k * len - 0.01, right, len, 'ringIsland')
                        for _, e2 in ipairs(list) do out[#out + 1] = e2 end
                        placed = true
                      end
                    end
                  end
                  u = u + 0.25
                end
                s = s + 0.25
              end
              if placed then break end
            end
          end
        end
      end
      if placed then break end
    end
  end
  if not placed then
    rows[#rows + 1] = { way[1], -dir, -1, 'behind' }
  end
  for _, it in ipairs(rows) do
    local from, d1, outward, name = it[1], it[2], it[3], it[4]
    local pts = ringLine(from, d1)
    local w = 2 * (nodes[from].radius or 3)
    -- on round the ring until clear of the road the route joins or leaves by
    local d, list = M.RING_PAST, nil
    repeat
      local p, ux, uy = pointAlong(pts, d)
      local ox, oy = unit(p.x - c.x, p.y - c.y)
      ox, oy = (ox or 0) * outward, (oy or 0) * outward
      local right = ox * uy - oy * ux > 0   -- ((ox, oy) . (uy, -ux))
      list = {}
      makeRow(list, name, p.x, p.y, p.z, ux, uy, w, right, len, it[4] == 'past' and 'ringPast' or 'ringBehind')
      d = d + 1
    until clearOfLine(list, nodes[from].radius or 3) or d > M.RING_CLEAR
    for _, e in ipairs(list) do out[#out + 1] = e end
  end
  return out, string.format('roundabout, %.0f m round, gone round %s, %d road(s) off it blocked, %s, %d barrier(s)', r.len,
    clockwise and 'clockwise' or 'anticlockwise', blocked,
    placed and string.format('a row on its island (at least %.0f m across)', 2 * island) or 'its island too small for a row', #out)
end

-- A yaw (degrees clockwise from +y) as the quaternion the game's setPosRot
-- takes: { x, y, z, w }. The game's quatFromDir is used when it's there (as
-- for the camera); this is the fallback. (The engine turns the other way to
-- a textbook quaternion: { 0, 0, -sin, cos } turned the barriers
-- anticlockwise, seen in game: rows on diagonal roads stood askew and those
-- on east-west roads back to front.)
function M.yawQuat(yaw)
  local h = math.rad(yaw) / 2
  return { 0, 0, math.sin(h), math.cos(h) }
end

-- tilt: degrees its length (the model's x) rises towards +x, following
-- the ground along it; its facing (the model's y) stays level.
local function gameRot(yaw, tilt)
  local qfd, v3 = rawget(_G, 'quatFromDir'), rawget(_G, 'vec3')
  if qfd and v3 then
    local r = math.rad(yaw)
    local fx, fy = math.sin(r), math.cos(r)   -- its facing, level
    local ux, uy, uz = 0, 0, 1
    if tilt and tilt ~= 0 then
      -- its length, sloped: X; up is X x Y (Y its facing, level)
      local t = math.rad(tilt)
      local xx, xy, xz = math.cos(r) * math.cos(t), -math.sin(r) * math.cos(t), math.sin(t)
      ux, uy, uz = -xz * fy, xz * fx, xx * fy - xy * fx
    end
    local ok, q = pcall(qfd, v3(fx, fy, 0), v3(ux, uy, uz))
    if ok and q then return { q.x, q.y, q.z, q.w } end
  end
  return M.yawQuat(yaw)
end

-- ---------------------------------------------------------------------------
-- The game side: objects and collision
-- ---------------------------------------------------------------------------

-- The graph, its search grid kept until the origin moves (gameEpoch, set by
-- update), or the graph is rebuilt (buildSerial) and INDEX_EVERY s have gone
-- by: making it walks the whole graph (1-3 ms for BeamNG.Earth's ~1,100
-- nodes round the car in LA; about 60 ms for 50,000), and
-- BeamNG.Earth rebuilds the graph as roads stream in.
M.INDEX_EVERY = 3
local cached, gameEpoch, clock = nil, nil, 0
local function gameGraph()
  local map_ = rawget(_G, 'map')
  if not (map_ and map_.getMap) then return nil end
  local okM, m = pcall(map_.getMap)
  if not okM or type(m) ~= 'table' or type(m.nodes) ~= 'table' or next(m.nodes) == nil then return nil end
  local stale = not cached or cached.epoch ~= gameEpoch
    or ((cached.nodes ~= m.nodes or cached.serial ~= m.buildSerial) and clock - cached.made >= M.INDEX_EVERY)
  if stale then
    cached = { nodes = m.nodes, serial = m.buildSerial, epoch = gameEpoch, made = clock }
    local t0 = os.clock()
    cached.index = M.index(m.nodes)
    cached.ms = (os.clock() - t0) * 1000
  end
  return cached
end

-- (an added model's size, the first one made: logged with SHOW_DEBUG, to
-- check LENGTHS against; not SHAPE, the arrow barrier)
local measured = {}

local function gameMake(b)
  local o = createObject('TSStatic')
  local shape = M.SHAPES[b.type] or M.SHAPE
  o:setField('shapeName', 0, shape)
  o:setField('collisionType', 0, 'Collision Mesh')
  o:setField('decalType', 0, 'None')
  o.canSave = false
  o:setPosRot(b.x, b.y, b.z, 0, 0, 0, 1)
  o:registerObject('')
  scenetree.MissionGroup:addObject(o)
  if M.SHOW_DEBUG and shape ~= M.SHAPE and not measured[shape] then
    measured[shape] = true
    local okB, ext = pcall(function() return o:getWorldBox():getExtents() end)
    local lg = rawget(_G, 'log')
    if okB and ext and lg then
      lg('I', 'earthTimeTrial', string.format('barriers: %s is %.2f x %.2f x %.2f m (unturned)', shape, ext.x, ext.y, ext.z))
    end
  end
  local q = gameRot(b.yaw, b.tilt)
  o:setPosRot(b.x, b.y, b.z, q[1], q[2], q[3], q[4])
  return o
end

local function gameMove(o, b)
  local q = gameRot(b.yaw, b.tilt)
  o:setPosRot(b.x, b.y, b.z, q[1], q[2], q[3], q[4])
end

local function gameRemove(o) o:delete() end

local function gameRebuild() be:reloadCollision() end

-- The ground's height under (x, y), searching down from GROUND_ABOVE m over
-- z, or nil (nothing there, or too far from z to trust). (It finds any
-- solid surface, a barrier too once its collision is built: hence measured
-- once, when a barrier is made; see sync.)
local function gameGround(x, y, z)
  local be_, v3 = rawget(_G, 'be'), rawget(_G, 'vec3')
  if not (be_ and v3) then return nil end
  local h = be_:getSurfaceHeightBelow(v3(x, y, z + M.GROUND_ABOVE))
  if type(h) ~= 'number' or h < z - M.GROUND_REACH or h > z + M.GROUND_ABOVE then return nil end
  return h
end

local function gameRange()
  local r = M.RANGE
  pcall(function()
    local li = scenetree.findObject('theLevelInfo')
    local v = li and tonumber(li.visibleDistance)
    if v and v > 100 then r = math.min(r, v) end
  end)
  return r
end

local game = {
  graph = gameGraph, make = gameMake, move = gameMove, remove = gameRemove,
  rebuild = gameRebuild, range = gameRange, ground = gameGround,
}
local defaults = game

-- Stand-ins for the game (tests): any of graph, make, move, remove, rebuild,
-- range, ground; nil puts the game's own back.
function M.setGame(g)
  game = {}
  for k, f in pairs(defaults) do game[k] = (g and g[k]) or f end
end

probeGround = function(x, y, z)
  local ok, h = pcall(game.ground, x, y, z)
  if ok and type(h) == 'number' then return h end
  return nil
end

local objs = {}       -- key -> { obj, b = {x, y, z, yaw} (as planned), dz (m to the ground), epoch }
local plans = {}      -- checkpoint index -> its list (planCheckpoint), this frame's origin
local planEpoch = nil
local planLeft = 0
local dirty, quiet = false, 0
-- (the collision's rebuilt, once quiet, at once for a change within
-- REBUILD_NEAR of the car; for ones only further off, REBUILD_FAR_EVERY at
-- most: each rebuild's a hitch, and a barrier far off needs none yet)
local nearChange, sinceRebuild, carAt = false, 0, nil
local function changedAt(b)
  dirty, quiet = true, 0
  if not carAt or not b or dist2d(b, carAt) <= M.REBUILD_NEAR then nearChange = true end
end
local failed = false

local function warn(what, err)
  if failed then return end
  failed = true
  local log = rawget(_G, 'log')
  if log then pcall(log, 'W', 'earthTimeTrial', 'Barriers: ' .. what .. ': ' .. tostring(err)) end
end

local function info(msg)
  local log = rawget(_G, 'log')
  if log then pcall(log, 'I', 'earthTimeTrial', 'Barriers: ' .. msg) end
end

-- On screen (debugging): set by the extension (BeamNG.Earth's notification).
M.say = nil
local function debug(msg, onScreen)
  if not M.DEBUG then return end
  info(msg)
  if onScreen and M.SHOW_DEBUG and M.say then pcall(M.say, 'Barriers: ' .. msg) end
end

local status = {}     -- checkpoint index -> its last reason, so each change is logged once
local planPos = {}    -- checkpoint index -> where it was when its plan was made ({x, y, z}, in the frame of
                      -- epoch), and d: the car's distance then
local active = false  -- a route was given last frame
local noneSaid = false -- 'no checkpoint in range' logged (until one is)
local counts = { made = 0, moved = 0, removed = 0 }

-- Where barriers stood before moving or going, since the collision was last
-- rebuilt: their collision is still there, and the ground measured for a
-- new barrier near one would be its top.
local stale = {}

local function removeKey(key)
  local e = objs[key]
  objs[key] = nil
  if e and e.b then stale[#stale + 1] = { x = e.b.x, y = e.b.y } end
  if e and e.obj then
    local ok, err = pcall(game.remove, e.obj)
    if not ok then warn('removing one', err) end
  end
  counts.removed = counts.removed + 1
  changedAt(e and e.b)
end

local function changed(a, b)
  return math.abs(a.x - b.x) > M.MOVE_EPS or math.abs(a.y - b.y) > M.MOVE_EPS
      or math.abs(a.z - b.z) > M.MOVE_EPS or math.abs(a.yaw - b.yaw) > 0.5
end

-- How far below (negative) or above a barrier's planned height the ground
-- is, or 0 when it can't be measured.
local function groundAt(x, y, z)
  local ok, h = pcall(game.ground, x, y, z)
  if ok and type(h) == 'number' then return h end
  return nil
end

-- How far below (negative) or above b's planned height the ground is (0
-- when it can't be measured), and its tilt (degrees its length rises
-- towards the model's +x, from the ground under its two ends, TILT_INSET in:
-- 0 on a slope too steep, uneven or unmeasured); and whether the ground
-- under it was found (for the log).
local function ground(b)
  local hc = groundAt(b.x, b.y, b.z)
  local dz, tilt = hc and (hc - b.z) or 0, 0
  if b.ax then
    local half = (M.LENGTHS[b.type] or M.LENGTH) / 2 - M.TILT_INSET
    local h1 = groundAt(b.x - b.ax * half, b.y - b.ay * half, b.z)
    local h2 = groundAt(b.x + b.ax * half, b.y + b.ay * half, b.z)
    if h1 and h2 and half > 0.2 then
      local t = deg(atan2(h2 - h1, 2 * half))
      local even = not hc or math.abs(hc - (h1 + h2) / 2) <= M.TILT_BEND
      if math.abs(t) <= M.TILT_MAX and even then
        dz = (h1 + h2) / 2 - b.z
        -- (the model's +x: along (ax, ay) or against it, as it's turned)
        local r = math.rad(b.yaw or 0)
        local side = math.cos(r) * b.ax - math.sin(r) * b.ay
        tilt = side >= 0 and t or -t
      else
        -- level, on the lowest of the three (part on a bank or kerb: sunk
        -- into it, not standing on it over the road)
        dz = math.min(hc or math.huge, h1, h2) - b.z
      end
    end
  end
  return dz, tilt, hc ~= nil
end

-- b, as made or moved: at its planned height plus dz, tilted.
local function onGround(b, dz, tilt)
  if (not dz or dz == 0) and (not tilt or tilt == 0) then return b end
  local c = {}
  for k, v in pairs(b) do c[k] = v end
  c.z = b.z + (dz or 0)
  c.tilt = tilt
  return c
end

-- Make, move or remove objects to match the plans.
local function sync()
  local want = {}
  for i, list in pairs(plans) do
    for _, b in ipairs(list) do
      if not (M.OPTIONAL[b.type] and not M.OPTIONAL_SHOWN[b.type]) then want[i .. ':' .. b.key] = b end
    end
  end
  -- (an exit's row where a turn's already blocks that road: left out)
  local all, keyOf = {}, {}
  for key, b in pairs(want) do all[#all + 1] = b; keyOf[b] = key end
  local kept = {}
  for _, b in ipairs(M.dropCovered(all)) do kept[keyOf[b]] = true end
  for key in pairs(want) do if not kept[key] then want[key] = nil end end
  for key in pairs(objs) do
    if not want[key] then removeKey(key) end
  end
  -- moves first (where they stood is then known: see stale)
  for key, b in pairs(want) do
    local e = objs[key]
    if e and changed(e.b, b) then
      stale[#stale + 1] = { x = e.b.x, y = e.b.y }
      -- the same ground as when made (measuring again would find the barrier
      -- itself), unless its plan moved it well away in the same frame
      if e.epoch == planEpoch and dist2d(e.b, b) > M.REGROUND_MOVE then e.dz, e.tilt = ground(b) end
      e.epoch = planEpoch
      local ok, err = pcall(game.move, e.obj, onGround(b, e.dz, e.tilt))
      if not ok then warn('moving one', err) end
      e.b = b
      counts.moved = counts.moved + 1
      changedAt(b)
    end
  end
  for key, b in pairs(want) do
    local e = objs[key]
    -- (not yet near where one stood till the collision's rebuilt: a later sync makes it)
    local wait = false
    for _, q in ipairs(stale) do
      if dist2d(q, b) < M.STALE_NEAR then wait = true; break end
    end
    if not e and not wait then
      -- stood on the ground (the road graph's heights are the road's, not
      -- always the ground's where a barrier stands)
      local dz, tilt, found = ground(b)
      if not found then counts.noGround = (counts.noGround or 0) + 1 end
      counts.dzLo = math.min(counts.dzLo or dz, dz)
      counts.dzHi = math.max(counts.dzHi or dz, dz)
      counts.tiltMax = math.max(counts.tiltMax or 0, math.abs(tilt))
      local ok, o = pcall(game.make, onGround(b, dz, tilt))
      if ok and o then
        objs[key] = { obj = o, b = b, dz = dz, tilt = tilt, epoch = planEpoch }
        counts.made = counts.made + 1
        counts.by = counts.by or {}
        local who = b.label or '?'
        counts.by[who] = (counts.by[who] or 0) + 1
        changedAt(b)
      elseif not ok then warn('making one', o) end
    end
  end
  if counts.made + counts.moved + counts.removed > 0 then
    local onto = counts.dzLo and string.format(' (new ones stood %+.2f to %+.2f m from the road graph\'s height, onto the ground, tilted up to %.0f deg%s)',
      counts.dzLo, counts.dzHi, counts.tiltMax or 0,
      counts.noGround and string.format('; %d with no ground found under them', counts.noGround) or '') or ''
    -- (which turns the new ones are for)
    local by = {}
    for who, k in pairs(counts.by or {}) do by[#by + 1] = string.format('%d for %s', k, who) end
    table.sort(by)
    local forWhom = #by > 0 and (' [' .. table.concat(by, ', ') .. ']') or ''
    debug(string.format('made %d, moved %d, removed %d: %d now%s%s', counts.made, counts.moved, counts.removed, M.count(), onto,
      forWhom), counts.made + counts.removed > 0)
    counts.made, counts.moved, counts.removed = 0, 0, 0
    counts.dzLo, counts.dzHi, counts.tiltMax, counts.by, counts.noGround = nil, nil, nil, nil, nil
  end
end

-- A checkpoint's number as its label shows it in a run: 'start', '2/9'
-- (the first after the start is 1), 'finish'.
function M.label(i, n, circuit)
  if i == 1 then return 'start' end
  if not circuit and i == n then return 'finish' end
  return string.format('%d/%d', i - 1, circuit and n or n - 1)
end

M.version = nil   -- the mod's version, for the log (set by the extension)

local dump = {}   -- label -> what was saved for it (DUMP_FILE)
local dumpRoute = nil  -- the route it's for (M.resetDump)
local dumpMerged = false -- what DUMP_FILE had for it (the game restarted) taken in
local cpDumped = {} -- checkpoint index -> its roads saved (DUMP_NEAR)
local rings = {}    -- roundabout key -> { along (m along the route's line), radius, ring (M.roundabouts) }

local function r1(v) return math.floor((v or 0) * 10 + 0.5) / 10 end

-- The road graph round a checkpoint, relative to it (the game's frame moves),
-- for working the planning through away from the game.
-- sets: a stored plan's sets there (game coordinates), saved relative too.
local function dumpCheckpoint(label, c, graph, why, sets)
  local e = { reason = why, cp = { x = 0, y = 0, z = 0, width = c.cp.width },
              prev = { x = r1(c.prev.x - c.cp.pos.x), y = r1(c.prev.y - c.cp.pos.y) },
              next = { x = r1(c.next.x - c.cp.pos.x), y = r1(c.next.y - c.cp.pos.y) }, nodes = {} }
  if graph and graph.nodes then
    graph.index = graph.index or M.index(graph.nodes)
    local short, n = {}, 0
    local function sid(id)
      if not short[id] then n = n + 1; short[id] = n end
      return short[id]
    end
    local keep = {}
    for _, p in ipairs(piecesNear(graph.index, c.cp.pos, M.DUMP_RADIUS)) do
      if M.segDist(p.a, p.b, c.cp.pos) <= M.DUMP_RADIUS then keep[p.ia] = true; keep[p.ib] = true end
    end
    for id in pairs(keep) do
      local nd = graph.nodes[id]
      -- (the game can drop a node from the graph before the search grid is
      -- made again)
      if not nd then goto continue end
      local links = {}
      for l in pairs(graph.index.adj[id] or {}) do links[#links + 1] = keep[l] and sid(l) or ('out:' .. sid(l)) end
      local entry = { id = sid(id), x = r1(nd.pos.x - c.cp.pos.x), y = r1(nd.pos.y - c.cp.pos.y),
                      z = r1((nd.pos.z or 0) - (c.cp.pos.z or 0)), r = r1(nd.radius), links = links }
      -- what else the game gives: the node's other plain fields, and each
      -- link it lists that's a table (one-way and so on), as { to, ... }
      for k, v in pairs(nd) do
        local t = type(v)
        if k ~= 'pos' and k ~= 'radius' and k ~= 'links' and (t == 'number' or t == 'string' or t == 'boolean') then
          entry.extra = entry.extra or {}
          entry.extra[tostring(k)] = v
        end
      end
      for l, v in pairs(nd.links or {}) do
        if type(v) == 'table' then
          local d = { to = keep[l] and sid(l) or ('out:' .. sid(l)) }
          for k, w in pairs(v) do
            local t = type(w)
            if t == 'number' or t == 'string' or t == 'boolean' then d[tostring(k)] = w end
          end
          entry.data = entry.data or {}
          entry.data[#entry.data + 1] = d
        end
      end
      e.nodes[#e.nodes + 1] = entry
      ::continue::
    end
  end
  if sets then
    e.sets = {}
    for _, st in ipairs(sets) do
      e.sets[#e.sets + 1] = { type = st.type, count = st.count, x = r1(st.x - c.cp.pos.x), y = r1(st.y - c.cp.pos.y),
                              z = r1((st.z or 0) - (c.cp.pos.z or 0)), arx = r1(st.arx * 100) / 100, ary = r1(st.ary * 100) / 100,
                              curve = st.curve and r1(st.curve) or nil }
    end
  end
  -- (a later one with fewer roads, planned from further off or the car
  -- gone, doesn't replace one with more)
  if not dump[label] or #e.nodes >= #dump[label].nodes then dump[label] = e end
end

local function writeDump()
  local w = rawget(_G, 'jsonWriteFile')
  if not w then return end
  -- (the first time for this route: what the file already has for it,
  -- from this build, kept, where not saved again since)
  if not dumpMerged then
    dumpMerged = true
    local r = rawget(_G, 'jsonReadFile')
    local okR, old = pcall(function() return r and r(M.DUMP_FILE) end)
    if okR and type(old) == 'table' and dumpRoute and old.route == dumpRoute and old.version == M.version
       and type(old.checkpoints) == 'table' then
      for label, e in pairs(old.checkpoints) do
        if type(e) == 'table' and not dump[label] then dump[label] = e end
      end
    end
  end
  local ok, err = pcall(w, M.DUMP_FILE, { version = M.version, route = dumpRoute, checkpoints = dump }, true)
  if not ok then warn('saving ' .. M.DUMP_FILE, err) end
end

-- Over each barrier: a line the way its arrows should point, and over the
-- first of a row its checkpoint's label and its row's type (debugging, each
-- frame).
local function drawDebug()
  local dd = rawget(_G, 'debugDrawer')
  if not (M.SHOW_DEBUG and dd and next(objs)) then return end
  pcall(function()
    for _, e in pairs(objs) do
      local b = e.b
      if b.arx then
        local z = b.z + 2
        dd:drawLine(vec3(b.x, b.y, z), vec3(b.x + b.arx * 2.5, b.y + b.ary * 2.5, z), ColorF(1, 0.9, 0, 1))
        dd:drawLine(vec3(b.x + b.arx * 2.5, b.y + b.ary * 2.5, z), vec3(b.x + b.arx * 1.8 + b.ary * 0.5, b.y + b.ary * 1.8 - b.arx * 0.5, z), ColorF(1, 0.9, 0, 1))
        dd:drawLine(vec3(b.x + b.arx * 2.5, b.y + b.ary * 2.5, z), vec3(b.x + b.arx * 1.8 - b.ary * 0.5, b.y + b.ary * 1.8 + b.arx * 0.5, z), ColorF(1, 0.9, 0, 1))
        if b.first and b.label then
          dd:drawTextAdvanced(vec3(b.x, b.y, z + 1), String('barriers ' .. b.label .. (b.type and (' (' .. b.type .. ')') or '')), ColorF(1, 1, 1, 1), true, false, ColorI(0, 0, 0, 160))
        end
      end
    end
  end)
end

-- Each frame. cps: the route's checkpoints in game coordinates (a list of
-- {pos, width}, false where unknown), or nil for none (barriers go);
-- circuit; carPos; dt (real s); epoch: the origin's (geo.originEpoch), so a
-- rebase plans again at once; rebasing: hold everything while the world
-- moves; line: a function giving the route's map in game coordinates (a list
-- of {x, y, z}), or nil when there's none, called when planning; stored: a
-- function giving the route's stored plan as sets in game coordinates
-- (toSets'), or nil: with one, those are stood instead of planning.
local labels = {}     -- plan key -> its name in the log
local source = nil    -- what the turns came from last ('map', 'checkpoints' or 'stored')
local storedSaid = nil -- how many stored sets were in range, last logged
function M.update(cps, circuit, carPos, dt, epoch, rebasing, line, stored)
  if rebasing then return end
  carAt = carPos
  clock = clock + (dt or 0)
  drawDebug()
  if not cps then
    if active then
      debug('off (no run or route being made)')
      -- (the debugging file keeps what's saved till another route's opened:
      -- resetDump; barriers go off after each run)
      active, status, noneSaid, source, cpDumped, rings = false, {}, false, nil, {}, {}
    end
    if next(plans) or next(objs) then
      plans, planPos = {}, {}
      sync()
    end
  else
    planLeft = planLeft - (dt or 0)
    if epoch ~= planEpoch or planLeft <= 0 then
      if epoch ~= planEpoch then
        -- (the plans are kept, moved into the new frame as each is planned
        -- again: see planPos's epoch)
        if planEpoch then debug('the origin moved: planning again') end
      end
      planEpoch, planLeft = epoch, M.PLAN_EVERY
      gameEpoch = epoch
      local graph = game.graph()
      if graph and graph.ms and not graph.said then
        graph.said = true
        local nodes = 0
        for _ in pairs(graph.nodes) do nodes = nodes + 1 end
        debug(string.format('road graph searched: %d nodes in %.0f ms', nodes, graph.ms))
      end
      local range = game.range()
      if M.SHOW_RANGE then range = math.min(range, M.SHOW_RANGE) end
      if not active then
        local nodes = 0
        if graph then for _ in pairs(graph.nodes) do nodes = nodes + 1 end end
        debug(string.format('on (mod %s): %d checkpoint(s), %s, range %d m, road graph %s', tostring(M.version), #cps,
          circuit and 'circuit' or 'sprint', math.floor(range), graph and (nodes .. ' nodes') or 'not available'), true)
        active, status = true, {}
      end
      local had = {}
      for i, list in pairs(plans) do if #list > 0 then had[i] = true end end
      -- a stored plan: its sets in range stood as they are, nothing planned
      local sets = nil
      if stored then
        local okS, ss = pcall(stored)
        if okS and type(ss) == 'table' then sets = ss elseif not okS then warn('reading the stored plan', ss) end
      end
      if sets then
        if source ~= 'stored' then
          source = 'stored'
          debug(string.format('the route\'s stored plan: %d set(s) of barriers', #sets), true)
        end
        local fresh, near = {}, 0
        -- (a set's roads loaded: the road graph has a road within STORED_ROAD
        -- of it. Where they haven't, nor has the ground's collision, to
        -- stand it on; planning waits for them the same way)
        if graph and graph.nodes and not graph.index then graph.index = M.index(graph.nodes) end
        local function loaded(st)
          if not (graph and graph.index) then return false end
          for _, e in ipairs(piecesNear(graph.index, st, M.STORED_ROAD)) do
            if M.segDist(e.a, e.b, st) <= M.STORED_ROAD then return true end
          end
          return false
        end
        for n, st in ipairs(sets) do
          local d = carPos and dist2d(st, carPos) or 0
          local key = 'cp' .. tostring(st.cp or 0)
          local standing = objs[key .. ':set' .. n .. ':1'] ~= nil
          if (d <= range or (had[key] and d <= range + M.RANGE_KEEP)) and (standing or loaded(st)) then
            near = near + 1
            fresh[key] = fresh[key] or {}
            local label = st.cp and ('checkpoint ' .. M.label(st.cp, #cps, circuit)) or 'stored'
            for _, b in ipairs(M.fromSets({ st }, M.LENGTH)) do
              b.key = 'set' .. n .. b.key:match(':%d+$')   -- (its number among all the sets)
              b.label = label
              table.insert(fresh[key], b)
            end
          end
        end
        if near ~= storedSaid then
          storedSaid = near
          debug(string.format('%d stored set(s) within range', near))
        end
        plans = fresh
        -- (debugging) the roads round each checkpoint near the car, and the
        -- stored sets there, once each
        if M.SHOW_DEBUG and graph and carPos then
          local dumped = false
          for i = 1, #cps do
            local cp = cps[i]
            if cp and not cpDumped[i] and dist2d(cp.pos, carPos) <= M.DUMP_NEAR then
              local mine = {}
              for _, st in ipairs(sets) do if st.cp == i then mine[#mine + 1] = st end end
              local okD, errD = pcall(dumpCheckpoint, 'checkpoint ' .. M.label(i, #cps, circuit),
                { cp = cp, prev = (cps[i - 1] or cp).pos, next = (cps[i + 1] or cp).pos }, graph,
                'the roads round the checkpoint (a stored plan)', mine)
              if okD then cpDumped[i], dumped = true, true else warn('saving the roads', errD) end
            end
          end
          if dumped then writeDump() end
        end
        sync()
      else
        local fresh, seen, dumped = {}, {}, false
        local pts = nil
        if line then
          local okL, l = pcall(line)
          if okL and type(l) == 'table' and #l >= 2 then pts = l elseif not okL then warn('reading the route map', l) end
        end
        local cands
        if pts then
          local corners = M.corners(pts, circuit)
          -- roundabouts the line drives (kept by where along it they are,
          -- so they stay planned when their roads stream out)
          if graph then
            local okR, found = pcall(M.roundabouts, graph, pts, carPos, range + M.RANGE_KEEP)
            if okR then
              for _, r in ipairs(found) do
                local known = rings[r.key]
                if not known then
                  debug(string.format('a roundabout %.0f m round on the route', r.len))
                  -- (the same one found again, its nodes renamed: the graph rebuilt after a rebase)
                  for other, k in pairs(rings) do
                    if math.abs(k.along - r.along) < 2 * r.radius then rings[other] = nil end
                  end
                end
                rings[r.key] = { along = r.along, radius = r.radius, ring = r }
              end
            else warn('finding roundabouts', found) end
          end
          -- (a turn at a roundabout is the roundabout's)
          local keepCorners = {}
          for _, c in ipairs(corners) do
            local near = false
            for _, k in pairs(rings) do
              local q = pointAlong(pts, k.along)
              if dist2d(q, c.pos) <= 2 * k.radius + M.ARM_RADIUS then near = true end
            end
            if not near then keepCorners[#keepCorners + 1] = c end
          end
          cands = M.cornerCandidates(keepCorners, cps, circuit, carPos, range, M.RANGE_KEEP, had)
          for key, k in pairs(rings) do
            local q, ux, uy = pointAlong(pts, k.along)
            local dc = carPos and dist2d(q, carPos) or 0
            if dc <= range or (had[key] and dc <= range + M.RANGE_KEEP) then
              local nearC, nd = nil, nil
              for i = 1, #cps do
                if cps[i] then
                  local e = dist2d(cps[i].pos, q)
                  if not nd or e < nd then nearC, nd = i, e end
                end
              end
              local label = 'roundabout'
              if nearC then
                local cname = M.label(nearC, #cps, circuit)
                label = nd <= M.CORNER_AT + k.radius and ('roundabout at ' .. cname)
                  or string.format('roundabout %d m from %s', math.floor(nd + 0.5), cname)
              end
              local ring = k.ring
              cands[#cands + 1] = { i = key, label = label, cp = { pos = q, width = nearC and cps[nearC].width or nil },
                                    prev = { x = q.x - ux * M.CORNER_REACH, y = q.y - uy * M.CORNER_REACH },
                                    next = { x = q.x + ux * M.CORNER_REACH, y = q.y + uy * M.CORNER_REACH },
                                    plan = function(_, _, _, g, l) return M.planRoundabout(ring, g, pts, l) end }
            end
          end
          -- exits: the junctions the line runs through near the car
          local ringsAt = {}
          for _, k in pairs(rings) do ringsAt[#ringsAt + 1] = { q = pointAlong(pts, k.along), radius = k.radius } end
          local okJ, js = pcall(M.exitJunctions, graph, pts, carPos, M.EXIT_RANGE, ringsAt)
          if not okJ then warn('finding junctions', js); js = {} end
          for _, j in ipairs(js) do
            local nearC, nd = nil, nil
            for i = 1, #cps do
              if cps[i] then
                local e = dist2d(cps[i].pos, j.c)
                if not nd or e < nd then nearC, nd = i, e end
              end
            end
            local label = 'exits'
            if nearC then
              local cname = M.label(nearC, #cps, circuit)
              label = nd <= M.CORNER_AT and ('exits at ' .. cname) or string.format('exits %d m from %s', math.floor(nd + 0.5), cname)
            end
            local q, ux, uy = pointAlong(pts, j.along)
            cands[#cands + 1] = { i = j.key, label = label, cp = { pos = j.c, width = nearC and cps[nearC].width or nil },
                                  prev = { x = q.x - ux * M.CORNER_REACH, y = q.y - uy * M.CORNER_REACH },
                                  next = { x = q.x + ux * M.CORNER_REACH, y = q.y + uy * M.CORNER_REACH },
                                  plan = function(_, _, _, g) return M.planExits(j, g, pts) end }
          end
          if source ~= 'map' then
            source = 'map'
            debug(string.format('turns from the route map: %d turn(s) of %d deg or more', #corners, M.TURN_MIN), true)
          end
        else
          cands = M.candidates(cps, circuit, carPos, range, M.RANGE_KEEP, had)
          if source ~= 'checkpoints' then
            source = 'checkpoints'
            debug('turns from the checkpoints (no route map)', true)
          end
        end
        for _, c in ipairs(cands) do
          local ok, list, why = pcall(c.plan or M.planCheckpoint, c.cp, c.prev, c.next, graph, M.LENGTH)
          if not ok then warn('planning', list); why = 'error: ' .. tostring(list); list = nil end
          -- roads not known there (yet), or none to block now where it had
          -- some: keep what it had (the graph streams in and out round the
          -- car), unless the checkpoint itself moved (edited)
          -- or a plan made with the car nearer: the roads round the car are
          -- the most complete, and further off some can be missing (a
          -- crossroads seen as a T)
          local old, pp = plans[c.i], planPos[c.i]
          if pp and pp.epoch ~= epoch then
            -- planned before the origin moved: the plan, moved with the
            -- checkpoint into the new frame (it keeps how near the car was)
            local dx, dy, dz = c.cp.pos.x - pp.x, c.cp.pos.y - pp.y, (c.cp.pos.z or 0) - (pp.z or 0)
            if old then
              local moved = {}
              for k, b in ipairs(old) do
                local nb = {}
                for f, v in pairs(b) do nb[f] = v end
                nb.x, nb.y, nb.z = b.x + dx, b.y + dy, b.z + dz
                moved[k] = nb
              end
              old = moved
            end
            pp = { x = c.cp.pos.x, y = c.cp.pos.y, z = c.cp.pos.z or 0, d = pp.d, epoch = epoch }
            planPos[c.i] = pp
          end
          local same = pp and dist2d(pp, c.cp.pos) <= M.KEEP_MOVE
          local d = carPos and dist2d(c.cp.pos, carPos) or 0
          local base = why   -- (what's logged as a change: not whether an older plan was kept)
          if old and (list == nil or (#list == 0 and #old > 0 and same)) then
            list = old
            why = why .. ' (keeping its ' .. #list .. ')'
          elseif old and same and list ~= nil and d > (pp.d or math.huge) + M.NEAR_SLACK then
            list = old
            why = why .. string.format(' (keeping its %d, planned %.0f m away)', #list, pp.d)
          end
          local label = c.label or ('checkpoint ' .. M.label(c.i, #cps, circuit))
          labels[c.i] = label
          if list then
            for _, b in ipairs(list) do b.label = label end
            fresh[c.i] = list
            if list ~= old or not planPos[c.i] then
              planPos[c.i] = { x = c.cp.pos.x, y = c.cp.pos.y, z = c.cp.pos.z or 0, d = d, epoch = epoch }
            end
          end
          seen[c.i] = true
          if status[c.i] ~= base then
            status[c.i] = base
            debug(string.format('%s (%.0f m away): %s', label,
              carPos and dist2d(c.cp.pos, carPos) or 0, tostring(why)), true)
            if M.SHOW_DEBUG then
              local okD, errD = pcall(dumpCheckpoint, label, c, graph, why)
              if okD then dumped = true else warn('saving the roads', errD) end
            end
          end
        end
        for i in pairs(status) do
          if not seen[i] then status[i] = nil; debug(string.format('%s: out of range', labels[i] or tostring(i))) end
        end
        if #cands == 0 and not noneSaid then
          noneSaid = true
          local nearest = nil
          for i = 1, #cps do
            if cps[i] and carPos then
              local d = dist2d(cps[i].pos, carPos)
              if not nearest or d < nearest then nearest = d end
            end
          end
          debug(string.format('no checkpoint that can have barriers within %d m (nearest checkpoint %s)', math.floor(range),
            nearest and string.format('%.0f m', nearest) or 'unknown'), true)
        elseif #cands > 0 then noneSaid = false end
        plans = fresh
        for i in pairs(planPos) do if not fresh[i] then planPos[i] = nil end end
        -- (debugging) the roads round each checkpoint near the car, turn or
        -- not, once each
        if M.SHOW_DEBUG and graph and carPos then
          for i = 1, #cps do
            local cp = cps[i]
            if cp and not cpDumped[i] and dist2d(cp.pos, carPos) <= M.DUMP_NEAR then
              local prev = (cps[i - 1] or cp).pos
              local nxt = (cps[i + 1] or cp).pos
              local okD, errD = pcall(dumpCheckpoint, 'checkpoint ' .. M.label(i, #cps, circuit),
                { cp = cp, prev = prev, next = nxt }, graph, 'the roads round the checkpoint')
              if okD then cpDumped[i], dumped = true, true else warn('saving the roads', errD) end
            end
          end
        end
        if dumped then writeDump() end
        sync()
      end
    end
  end
  sinceRebuild = sinceRebuild + (dt or 0)
  if dirty then
    quiet = quiet + (dt or 0)
    if quiet >= M.REBUILD_AFTER and (nearChange or sinceRebuild >= M.REBUILD_FAR_EVERY) then
      dirty, nearChange, sinceRebuild = false, false, 0
      local ok, err = pcall(game.rebuild)
      if not ok then warn('rebuilding the collision', err)
      else
        stale = {}
        debug(string.format('collision rebuilt (%d barrier(s))', M.count()))
      end
    end
  end
end

-- ---------------------------------------------------------------------------
-- Keeping a plan: on a run, each turn planned once, with the car near it (its
-- roads all there), to be stored with the route and stood from then on
-- (update's stored) instead of planning each time.
-- ---------------------------------------------------------------------------

local rec = nil   -- { entries = { { cp, rel (from that checkpoint), sets (rel), kind, radius } }, left }

-- Start keeping a plan (a run begins); stop (nil: none kept).
-- A route opened (for a run, or to make or edit): the debugging file starts
-- again, so another route's roads aren't in it; not for the same route
-- again (route: a key for it, its checkpoints as they are; nil: start
-- again whatever).
function M.resetDump(route)
  if route == nil or route ~= dumpRoute then dump, cpDumped, dumpMerged = {}, {}, false end
  dumpRoute = route
end

function M.recordStart() rec = { entries = {}, left = 0 } end
function M.recordStop() rec = nil end
function M.recording() return rec ~= nil end

-- (checkpoint near: the one nearest pos)
local function nearestCp(cps, pos)
  local best, bd = nil, nil
  for i = 1, #cps do
    if cps[i] then
      local d = dist2d(cps[i].pos, pos)
      if not bd or d < bd then best, bd = i, d end
    end
  end
  return best
end

-- One pass: the turns and roundabouts of the line pts (game coordinates)
-- near the car not yet kept, planned and kept. Kept relative to their
-- checkpoint, so a rebase (the checkpoints given in the new frame) moves
-- them with it. final: pts is the whole map (else the map so far, its end
-- still being driven: only turns SETTLED m back from its end).
local function recordPass(cps, circuit, carPos, pts, final)
  local graph = game.graph()
  if not (graph and carPos and pts and #pts >= 2) then return end
  graph.index = graph.index or M.index(graph.nodes)
  local len = M.LENGTH
  local total = 0
  for i = 2, #pts do total = total + dist2d(pts[i - 1], pts[i]) end
  local function at(e)
    local c = cps[e.cp]
    return c and { x = c.pos.x + e.rel.x, y = c.pos.y + e.rel.y } or nil
  end
  -- the entry kept for a turn or roundabout at pos, if there's one (exit:
  -- a junction's exits, matched only with exits, nearer)
  local function known(pos, exit)
    for _, e in ipairs(rec.entries) do
      local q = at(e)
      if q and (e.kind == 'exit') == (exit == true) then
        -- (a junction's exits: those within ARM_RADIUS, as exitJunctions
        -- makes a big junction's nodes one; the node it's centred on can
        -- change as its roads load)
        local reach = exit and M.ARM_RADIUS or (M.REC_MATCH + (e.radius or 0))
        if dist2d(q, pos) <= reach then return e end
      end
    end
  end
  -- a plan kept (or, made again, in place of the one kept: the roads round
  -- it may still have been loading, as after the car's set down at the
  -- start, when it was first planned)
  local function keep(near, pos, list, kind, radius, old)
    local c = cps[near]
    if not c then return end
    local sets = M.toSets(list, near)
    for _, st in ipairs(sets) do st.x, st.y, st.z = st.x - c.pos.x, st.y - c.pos.y, st.z - (c.pos.z or 0) end
    -- (partial: planned from the map so far, the route's later parts not
    -- in it to leave crossings out)
    local e = { cp = near, rel = { x = pos.x - c.pos.x, y = pos.y - c.pos.y }, sets = sets, kind = kind, radius = radius,
                partial = not final }
    if old then
      for k, x in pairs(e) do old[k] = x end
      old.radius = radius
    else rec.entries[#rec.entries + 1] = e end
  end
  -- roundabouts (planned whole, once the route's left them)
  local ringsNear = {}
  -- (looked for as far off as when planning as it's driven, so a turn by
  -- one is left to it the same way, though only planned near)
  local okR, found = pcall(M.roundabouts, graph, pts, carPos, M.RANGE + M.RANGE_KEEP)
  if okR then
    for _, rg in ipairs(found) do
      local q = pointAlong(pts, rg.along)
      ringsNear[#ringsNear + 1] = { q = q, radius = rg.radius }
      -- (planned again each time while the car's near: the newest plan kept)
      if (final or total - rg.along >= rg.len + M.SETTLED) and dist2d(q, carPos) <= M.SAVE_NEAR then
        local near = nearestCp(cps, q)
        -- (kept with none too: looked at, so the turn's counted as planned)
        if near then keep(near, q, M.planRoundabout(rg, graph, pts, len) or {}, 'ring', rg.radius, known(q)) end
      end
    end
  else warn('finding roundabouts to keep', found) end
  for _, c in ipairs(M.corners(pts, final and circuit)) do
    local atRing = false
    for _, k in ipairs(ringsNear) do
      if dist2d(k.q, c.pos) <= 2 * k.radius + M.ARM_RADIUS then atRing = true end
    end
    if not atRing and (final or c.along + M.SETTLED <= total) and dist2d(c.pos, carPos) <= M.SAVE_NEAR then
      local old = known(c.pos)
      local cand = M.cornerCandidates({ c }, cps, final and circuit, nil, 1e9, 0)[1]
      if cand and cand.near then
        local ok, list = pcall(M.planCheckpoint, cand.cp, cand.prev, cand.next, graph, len)
        if not ok then warn('planning a turn to keep', list)
        else keep(cand.near, c.pos, list or {}, 'turn', nil, old) end   -- (none too: it's been looked at)
      else
        local near = nearestCp(cps, c.pos)
        if near then keep(near, c.pos, {}, 'turn', nil, old) end
      end
    end
  end
  -- exits: each junction the line runs through, near the car and settled
  local okJ, js = pcall(M.exitJunctions, graph, pts, carPos, M.SAVE_NEAR, ringsNear)
  if not okJ then warn('finding junctions to keep', js); return end
  for _, j in ipairs(js) do
    if final or j.along + M.SETTLED <= total then
      local near = nearestCp(cps, j.c)
      if near then
        local ok, list = pcall(M.planExits, j, graph, pts)
        if not ok then warn('planning exits to keep', list)
        else keep(near, j.c, list or {}, 'exit', nil, known(j.c, true)) end
      end
    end
  end
end

-- Each frame while keeping a plan: line, a function giving the map so far
-- (or the whole map: final) in game coordinates; epoch, the origin's (as
-- update's: kept with barriers off in the settings too, none standing).
function M.record(cps, circuit, carPos, dt, line, final, epoch)
  if not rec or not cps then return end
  if epoch ~= nil then gameEpoch = epoch end
  rec.left = rec.left - (dt or 0)
  if rec.left > 0 then return end
  rec.left = M.PLAN_EVERY
  local ok, pts = pcall(line)
  if not ok then warn('reading the map to keep a plan', pts); return end
  local ok2, err = pcall(recordPass, cps, circuit, carPos, pts, final)
  if not ok2 then warn('keeping a plan', err) end
end

-- The run's end (clean): the turns left planned with the whole map (line),
-- rows where another part of the route crosses a turn left out, and the
-- plan kept as sets (toSets', in game coordinates now); also whether every
-- turn of the map was planned (complete), and how many weren't. Stops
-- keeping.
function M.recordFinish(cps, circuit, carPos, line, epoch)
  if not rec then return nil, false, 0 end
  if epoch ~= nil then gameEpoch = epoch end
  local ok, pts = pcall(line)
  if not ok or type(pts) ~= 'table' or #pts < 2 then rec = nil; return nil, false, 0 end
  local okP, err = pcall(recordPass, cps, circuit, carPos, pts, true)
  if not okP then warn('keeping a plan', err) end
  local entries = rec.entries
  rec = nil
  local function at(e)
    local c = cps[e.cp]
    return c and { x = c.pos.x + e.rel.x, y = c.pos.y + e.rel.y } or nil
  end
  -- each of the whole map's turns: kept? and where another part of the
  -- route passes it
  local missing = 0
  local others = {}   -- entry -> the other parts of the route round its turn
  for _, c in ipairs(M.corners(pts, circuit)) do
    local best, bd = nil, nil
    for _, e in ipairs(entries) do
      local q = at(e)
      if q then
        local d = dist2d(q, c.pos) - (e.radius and (2 * e.radius + M.ARM_RADIUS) or 0)
        if d <= M.REC_MATCH and (not bd or d < bd) then best, bd = e, d end
      end
    end
    if not best then missing = missing + 1
    elseif best.kind == 'turn' then others[best] = c.others end
  end
  -- (planned from the map so far: where another part of the route passes,
  -- as planning with the whole map leaves out: a turn's junction rows with
  -- it through the turn (CROSS_NEAR), any row with a barrier end within
  -- OTHER_CLEAR of it; a junction's exits with it through the junction)
  local function leftOut(e, q, pos)
    if not e.partial then return false end
    if e.kind == 'exit' then
      local along = alongLine(pts, pos)
      return along and M.crossedAt(pts, pos, along)
    end
    local segs = others[e] or {}
    if q.type ~= 'bendOutside' then
      for _, sg in ipairs(segs) do
        if M.segDist(sg[1], sg[2], pos) <= M.CROSS_NEAR then return true end
      end
    end
    for _, b in ipairs(M.fromSets({ q }, M.LENGTH)) do
      local half = (M.LENGTHS[b.type] or M.LENGTH) / 2
      for _, f in ipairs({ -half, 0, half }) do
        local p = { x = b.x + b.ax * f, y = b.y + b.ay * f }
        for _, sg in ipairs(segs) do
          if M.segDist(sg[1], sg[2], p) < M.OTHER_CLEAR then return true end
        end
      end
    end
    return false
  end
  local out = {}
  for _, e in ipairs(entries) do
    local c = cps[e.cp]
    if c then
      local pos = { x = c.pos.x + e.rel.x, y = c.pos.y + e.rel.y }
      for _, st in ipairs(e.sets) do
        local q = { cp = st.cp, type = st.type, x = c.pos.x + st.x, y = c.pos.y + st.y, z = (c.pos.z or 0) + st.z,
                    arx = st.arx, ary = st.ary, count = st.count, curve = st.curve }
        -- (the same row twice, kept by two entries: once)
        local twice = false
        for _, o in ipairs(out) do
          if o.type == q.type and dist2d(o, q) <= M.SET_SAME and o.arx * q.arx + o.ary * q.ary > 0.9 then twice = true; break end
        end
        if not twice and not leftOut(e, q, pos) then out[#out + 1] = q end
      end
    else missing = missing + 1 end
  end
  return M.dropCovered(out), missing == 0, missing
end

-- Remove every barrier. rebuild: also rebuild the collision now (not when
-- the level is ending: its objects go with it).
function M.clear(rebuild)
  plans, planPos = {}, {}
  for key in pairs(objs) do removeKey(key) end
  counts.made, counts.moved, counts.removed = 0, 0, 0
  counts.dzLo, counts.dzHi, counts.tiltMax, counts.by = nil, nil, nil, nil
  status, active, noneSaid = {}, false, false
  labels, source, storedSaid = {}, nil, nil
  cpDumped, dump, rings, stale = {}, {}, {}, {}
  dumpMerged = false
  rec = nil
  dirty, nearChange, sinceRebuild = false, false, 0
  planEpoch, planLeft = nil, 0
  if rebuild then pcall(game.rebuild) end
end

-- How many barriers there are now (tests).
function M.count()
  local n = 0
  for _ in pairs(objs) do n = n + 1 end
  return n
end

-- The barriers now, as { key = {x, y, z, yaw} } (tests).
function M.placed()
  local t = {}
  for key, e in pairs(objs) do t[key] = e.b end
  return t
end

-- Forget a failure to make one (tests).
function M.reset() failed = false end

return M
