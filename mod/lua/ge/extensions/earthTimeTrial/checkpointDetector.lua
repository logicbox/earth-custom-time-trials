-- checkpointDetector: checkpoint tests. Pure Lua, no game APIs.
--
-- A checkpoint is an upright cylinder: { pos = {x,y,z} (centre of its base),
-- width = diameter in m, heightTol = m (optional) } in game coordinates.
--
-- Passing one (crossing): any part of the car's footprint, a rectangle the
-- car's length and width, gets at least PENETRATION (10 cm) inside the circle,
-- from any direction, with the car no more than the tolerance below the base
-- and no more than HEIGHT_ABOVE above it (in the air over it counts).
-- Clipping a checkpoint counts. Being at the start (inside): the car's own
-- position must be inside the circle, as before.
--
-- A gate (a route of Gates, cpType 2) is a line instead: { pos, width,
-- heightTol, gate = {x, y} } with gate the unit direction of its heading.
-- The line runs through pos, square to the heading, width long. Passing it:
-- any part of the footprint gets PENETRATION over the line, within the
-- gate's width (overlapping its ends by PENETRATION), from either side.
-- Being at a gate start: the car's own position within the width, from
-- START_BEHIND m behind the line to START_AHEAD m past it.

local M = {}

-- Diameter, m: a little over two 12 ft US lanes.
M.DEFAULT_WIDTH = 8
M.MIN_WIDTH, M.MAX_WIDTH = 3, 60   -- the widths a checkpoint can be given
-- m of the car that must be inside a checkpoint for it to count. The game's
-- bounding box is a little bigger than the car itself, so this is generous
-- enough that the car visibly clips the checkpoint.
M.PENETRATION = 0.10
-- m above or below the base that still counts: roads on lidar terrain aren't
-- always where you expect, but a bridge over the checkpoint shouldn't count.
M.HEIGHT_TOL = 5
-- m above the base that still counts as passing a checkpoint (not being at
-- the start): the checkpoint's own height, so a jump through it counts.
M.HEIGHT_ABOVE = 100

function M.horizontalDistance(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

function M.distance(a, b)
  local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
  return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function heightOk(checkpoint, z)
  return math.abs(z - checkpoint.pos.z) <= (checkpoint.heightTol or M.HEIGHT_TOL)
end

-- Passing: up to the tolerance below the base, up to HEIGHT_ABOVE above it.
local function passHeightOk(checkpoint, z)
  local tol = checkpoint.heightTol or M.HEIGHT_TOL
  local dz = z - checkpoint.pos.z
  return dz >= -tol and dz <= math.max(tol, M.HEIGHT_ABOVE)
end

M.START_BEHIND = 10   -- m behind a gate start's line that still counts as in it
M.START_AHEAD = 2     -- m past it

-- p relative to a gate: along its heading, and across (to its right).
local function gateFrame(checkpoint, p)
  local n = checkpoint.gate
  local dx, dy = p.x - checkpoint.pos.x, p.y - checkpoint.pos.y
  return dx * n.x + dy * n.y, dx * n.y - dy * n.x
end

-- Is p inside the checkpoint (within the radius and the height tolerance)?
-- A gate: within its start zone (see the top).
function M.inside(checkpoint, p)
  if not heightOk(checkpoint, p.z) then return false end
  if checkpoint.gate then
    local along, across = gateFrame(checkpoint, p)
    return math.abs(across) <= checkpoint.width / 2 and along >= -M.START_BEHIND and along <= M.START_AHEAD
  end
  return M.horizontalDistance(checkpoint.pos, p) <= checkpoint.width / 2
end

-- The fractions t in [0, 1] at which |v0 + dv * t| <= e, as t0, t1, or nil.
local function within(v0, dv, e)
  if e < 0 then return nil end
  if math.abs(dv) < 1e-12 then
    if math.abs(v0) <= e then return 0, 1 end
    return nil
  end
  local ta, tb = (-e - v0) / dv, (e - v0) / dv
  if ta > tb then ta, tb = tb, ta end
  ta, tb = math.max(0, ta), math.min(1, tb)
  if ta > tb then return nil end
  return ta, tb
end

-- A gate's crossing (see the top): the footprint, a rectangle, reaches over
-- the line where its extent along the gate's heading spans it, and lies
-- within the gate where its extent across overlaps the gate's width. (Across,
-- the rectangle's whole extent is used, a little generous for a car crossing
-- at a slant.) Arguments and result as crossing.
local function gateCrossing(checkpoint, p0, p1, shape)
  local n = checkpoint.gate
  local sx, sy = n.y, -n.x   -- along the line (the gate's right)
  local ea, eb, pen, ox, oy = 0, 0, 0, 0, 0
  if shape then
    local fx, fy = shape.fwd.x, shape.fwd.y
    local rx, ry = fy, -fx
    local hl, hw = shape.halfLength or 0, shape.halfWidth or 0
    ea = hl * math.abs(fx * n.x + fy * n.y) + hw * math.abs(rx * n.x + ry * n.y)
    eb = hl * math.abs(fx * sx + fy * sy) + hw * math.abs(rx * sx + ry * sy)
    ox, oy = shape.dx or 0, shape.dy or 0
    pen = math.min(M.PENETRATION, ea)
  end
  local cx, cy = p0.x + ox - checkpoint.pos.x, p0.y + oy - checkpoint.pos.y
  local mx, my = p1.x - p0.x, p1.y - p0.y
  local a0, da = cx * n.x + cy * n.y, mx * n.x + my * n.y
  local b0, db = cx * sx + cy * sy, mx * sx + my * sy
  local ta1, ta2 = within(a0, da, ea - pen)
  if not ta1 then return nil end
  local tb1, tb2 = within(b0, db, checkpoint.width / 2 + eb - (shape and M.PENETRATION or 0))
  if not tb1 then return nil end
  local t1, t2 = math.max(ta1, tb1), math.min(ta2, tb2)
  if t1 > t2 then return nil end
  if not passHeightOk(checkpoint, p0.z + (p1.z - p0.z) * t1) then return nil end
  return t1
end

-- First fraction t in [0, 1] at which p + d*t is inside the axis-aligned box
-- [x0, x1] x [y0, y1] (0 if p already is), or nil.
local function boxEntry(px, py, dx, dy, x0, x1, y0, y1)
  local t0, t1 = 0, 1
  for _, a in ipairs({ { px, dx, x0, x1 }, { py, dy, y0, y1 } }) do
    local p, d, lo, hi = a[1], a[2], a[3], a[4]
    if math.abs(d) < 1e-12 then
      if p < lo or p > hi then return nil end
    else
      local ta, tb = (lo - p) / d, (hi - p) / d
      if ta > tb then ta, tb = tb, ta end
      t0, t1 = math.max(t0, ta), math.min(t1, tb)
      if t0 > t1 then return nil end
    end
  end
  return t0
end

-- First fraction t in [0, 1] at which p + d*t is within r of (cx, cy) (0 if p
-- already is), or nil.
local function circleEntry(px, py, dx, dy, cx, cy, r)
  local ox, oy = px - cx, py - cy
  local c = ox * ox + oy * oy - r * r
  if c <= 0 then return 0 end
  local a = dx * dx + dy * dy
  local b = ox * dx + oy * dy
  local disc = b * b - a * c
  if a < 1e-12 or b >= 0 or disc < 0 then return nil end
  local t = (-b - math.sqrt(disc)) / a
  if t > 1 then return nil end
  return t
end

-- Did the car, moving from p0 to p1, pass the checkpoint? Returns the
-- fraction along p0 -> p1 at which it first did (0..1; 0 if it already was
-- in it), or nil.
--
-- shape: the car's footprint, or nil for a single point (its position):
-- { dx, dy = its centre relative to the car's position, fwd = {x, y} unit
--   forward direction, halfLength, halfWidth }
-- The footprint counts once it overlaps the circle by PENETRATION: the
-- checkpoint's centre, seen from the car, is within (radius - PENETRATION) of
-- the rectangle. The car's turning within one frame is ignored.
function M.crossing(checkpoint, p0, p1, shape)
  if checkpoint.gate then return gateCrossing(checkpoint, p0, p1, shape) end
  local r = checkpoint.width / 2
  local hl, hw, ox, oy, fx, fy = 0, 0, 0, 0, 0, 1
  if shape then
    hl, hw = shape.halfLength or 0, shape.halfWidth or 0
    ox, oy = shape.dx or 0, shape.dy or 0
    fx, fy = shape.fwd.x, shape.fwd.y
    r = math.max(0, r - M.PENETRATION)
  end
  local rx, ry = fy, -fx   -- the car's right, in a z-up frame
  -- the checkpoint's centre relative to the footprint's centre, in the car's
  -- frame (u forward, v right), at p0 and how it moves to p1
  local qx = checkpoint.pos.x - (p0.x + ox)
  local qy = checkpoint.pos.y - (p0.y + oy)
  local mx, my = -(p1.x - p0.x), -(p1.y - p0.y)
  local u, v = qx * fx + qy * fy, qx * rx + qy * ry
  local du, dv = mx * fx + my * fy, mx * rx + my * ry
  -- the rectangle grown by r, with round corners: two boxes and four circles
  local best
  local function take(t) if t and (not best or t < best) then best = t end end
  take(boxEntry(u, v, du, dv, -hl - r, hl + r, -hw, hw))
  take(boxEntry(u, v, du, dv, -hl, hl, -hw - r, hw + r))
  for _, sx in ipairs({ -1, 1 }) do
    for _, sy in ipairs({ -1, 1 }) do take(circleEntry(u, v, du, dv, sx * hl, sy * hw, r)) end
  end
  if not best then return nil end
  if not passHeightOk(checkpoint, p0.z + (p1.z - p0.z) * best) then return nil end
  return best
end

-- The start line: across the front edge of the start cylinder, at right
-- angles to the start's heading. It isn't drawn or tested; the car is set
-- down just behind it when Start is pressed (startPlacement).

-- start: the start's frame (checkpointFrame(1)); dir: unit game direction of
-- its heading. Returns { center, dir }. A gate start's line is the gate itself.
function M.startLine(start, dir)
  local r = start.gate and 0 or start.width / 2
  return {
    center = { x = start.pos.x + dir.x * r, y = start.pos.y + dir.y * r, z = start.pos.z },
    dir = { x = dir.x, y = dir.y },
  }
end

-- Where to set the car down at the start when Start is pressed (and after
-- Teleport to start): facing along the start's heading, centred across the
-- start, the front of its footprint START_GAP behind the start line (the
-- footprint is a little bigger than the car, so the bumper itself is a bit
-- further back).
M.START_GAP = 0.25   -- m

-- line: M.startLine; shape: the car's footprint (see crossing) as it stands
-- now, in any direction; gap: m, or nil for START_GAP. Returns the position
-- {x, y} for the car (the point shape is relative to) once turned to line.dir.
function M.startPlacement(line, shape, gap)
  gap = gap or M.START_GAP
  local fx, fy = line.dir.x, line.dir.y
  local rx, ry = fy, -fx
  -- the footprint's centre relative to the car, in the car's own frame
  local ax, ay = shape.fwd.x, shape.fwd.y
  local dx, dy = shape.dx or 0, shape.dy or 0
  local along, side = dx * ax + dy * ay, dx * ay - dy * ax
  -- where the footprint's centre goes, and the car from it once turned
  local back = gap + (shape.halfLength or 0)
  local cx, cy = line.center.x - fx * back, line.center.y - fy * back
  return { x = cx - (fx * along + rx * side), y = cy - (fy * along + ry * side) }
end

return M
