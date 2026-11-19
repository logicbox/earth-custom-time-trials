-- gateDetector: segment-vs-gate crossing tests. Pure Lua, no game APIs.
--
-- A gate is { pos = {x,y,z}, dir = {x,y,z} (horizontal unit), width = m,
-- heightTol = m (optional) } in game coordinates. Its line runs through
-- `pos`, at right angles to `dir`, `width` wide.

local M = {}

M.HEIGHT_TOL = 5 -- m, roads on lidar terrain aren't always where you expect

local function sub(a, b) return a.x - b.x, a.y - b.y, a.z - b.z end

-- Signed distance of p along the gate's direction (negative = before the line).
function M.along(gate, p)
  local dx, dy = p.x - gate.pos.x, p.y - gate.pos.y
  return dx * gate.dir.x + dy * gate.dir.y
end

-- Signed distance of p across the gate (along the line, right of travel positive).
function M.across(gate, p)
  local dx, dy = p.x - gate.pos.x, p.y - gate.pos.y
  -- right-hand normal of (dx, dy) in a z-up frame is (dir.y, -dir.x)
  return dx * gate.dir.y - dy * gate.dir.x
end

function M.horizontalDistance(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

function M.distance(a, b)
  local dx, dy, dz = sub(a, b)
  return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- Did the move p0 -> p1 cross the gate forwards, between the posts and within
-- the height tolerance? Returns the fraction along p0 -> p1 where it crossed
-- (0..1), or nil.
function M.crossing(gate, p0, p1)
  local s0, s1 = M.along(gate, p0), M.along(gate, p1)
  -- forwards only: from before the line to on or past it
  if not (s0 < 0 and s1 >= 0) then return nil end
  local f = s0 / (s0 - s1)
  local c = {
    x = p0.x + (p1.x - p0.x) * f,
    y = p0.y + (p1.y - p0.y) * f,
    z = p0.z + (p1.z - p0.z) * f,
  }
  if math.abs(M.across(gate, c)) > gate.width / 2 then return nil end
  local tol = gate.heightTol or M.HEIGHT_TOL
  if math.abs(c.z - gate.pos.z) > tol then return nil end
  return f
end

-- Is p in the box round a gate: between the posts, from `back` metres before
-- the line to `front` metres past it, within the height tolerance?
function M.inBox(gate, p, back, front)
  local s = M.along(gate, p)
  if s < -back or s > front then return false end
  if math.abs(M.across(gate, p)) > gate.width / 2 then return false end
  local tol = gate.heightTol or M.HEIGHT_TOL
  return math.abs(p.z - gate.pos.z) <= tol
end

-- The two post positions, left then right (relative to travel).
function M.posts(gate)
  local h = gate.width / 2
  local rx, ry = gate.dir.y, -gate.dir.x
  return { x = gate.pos.x - rx * h, y = gate.pos.y - ry * h, z = gate.pos.z },
         { x = gate.pos.x + rx * h, y = gate.pos.y + ry * h, z = gate.pos.z }
end

return M
