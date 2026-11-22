-- checkpointDetector: checkpoint tests. Pure Lua, no game APIs.
--
-- A checkpoint is an upright cylinder: { pos = {x,y,z} (centre of its base),
-- width = diameter in m, heightTol = m (optional) } in game coordinates.
--
-- Passing one (crossing): any part of the car's footprint, a rectangle the
-- car's length and width, gets at least PENETRATION (10 cm) inside the circle,
-- from any direction, with the car's height within the tolerance of the base.
-- Clipping a checkpoint counts. Being at the start (inside): the car's own
-- position must be inside the circle, as before.

local M = {}

-- Diameter, m: a little over two 12 ft US lanes.
M.DEFAULT_WIDTH = 8
-- m of the car that must be inside a checkpoint for it to count. The game's
-- bounding box is a little bigger than the car itself, so this is generous
-- enough that the car visibly clips the checkpoint.
M.PENETRATION = 0.10
-- m above or below the base that still counts: roads on lidar terrain aren't
-- always where you expect, but a bridge over the checkpoint shouldn't count.
M.HEIGHT_TOL = 5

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

-- Is p inside the checkpoint (within the radius and the height tolerance)?
function M.inside(checkpoint, p)
  return M.horizontalDistance(checkpoint.pos, p) <= checkpoint.width / 2 and heightOk(checkpoint, p.z)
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
  if not heightOk(checkpoint, p0.z + (p1.z - p0.z) * best) then return nil end
  return best
end

-- The start wall: a line across the front edge of the start cylinder, at
-- right angles to the start's heading, WALL_WIDTH times the start's width
-- wide. The car must be behind it to press Start, and touching it during the
-- countdown is a false start.
M.WALL_WIDTH = 1.5      -- times the start's width
M.WALL_HEIGHT = 1.25    -- m (for drawing)
M.WALL_THICKNESS = 0.2  -- m

-- start: the start's frame (checkpointFrame(1)); dir: unit game direction of
-- its heading. Returns { center, dir, halfWidth, thickness, height }.
function M.wall(start, dir)
  local r = start.width / 2
  return {
    center = { x = start.pos.x + dir.x * r, y = start.pos.y + dir.y * r, z = start.pos.z },
    dir = { x = dir.x, y = dir.y },
    halfWidth = start.width * M.WALL_WIDTH / 2,
    thickness = M.WALL_THICKNESS,
    height = M.WALL_HEIGHT,
  }
end

-- Is any part of the car at p touching the wall or past it? shape: the car's
-- footprint (see crossing), or nil for its position alone. Only the part of
-- the wall's width counts; height is ignored (the car is on the ground at the
-- start).
function M.touchesWall(wall, p, shape)
  local fx, fy = wall.dir.x, wall.dir.y
  local rx, ry = fy, -fx
  local back = -wall.thickness / 2
  local points
  if shape then
    local cx, cy = p.x + (shape.dx or 0), p.y + (shape.dy or 0)
    local ax, ay = shape.fwd.x, shape.fwd.y
    local bx, by = ay, -ax
    local hl, hw = shape.halfLength or 0, shape.halfWidth or 0
    points = {}
    for _, sl in ipairs({ -1, 1 }) do
      for _, sw in ipairs({ -1, 1 }) do
        points[#points + 1] = { x = cx + ax * hl * sl + bx * hw * sw, y = cy + ay * hl * sl + by * hw * sw }
      end
    end
  else
    points = { p }
  end
  for _, q in ipairs(points) do
    local dx, dy = q.x - wall.center.x, q.y - wall.center.y
    local along, across = dx * fx + dy * fy, dx * rx + dy * ry
    if along >= back and math.abs(across) <= wall.halfWidth then return true end
  end
  return false
end

-- Is more than half the car past the wall: its footprint's centre (or its
-- position, without a footprint) beyond the wall's centre line?
function M.halfThroughWall(wall, p, shape)
  local cx, cy = p.x, p.y
  if shape then cx, cy = cx + (shape.dx or 0), cy + (shape.dy or 0) end
  return (cx - wall.center.x) * wall.dir.x + (cy - wall.center.y) * wall.dir.y > 0
end

return M
