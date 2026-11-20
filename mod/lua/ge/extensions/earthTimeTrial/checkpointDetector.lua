-- checkpointDetector: checkpoint tests. Pure Lua, no game APIs.
--
-- A checkpoint is an upright cylinder: { pos = {x,y,z} (centre of its base),
-- width = diameter in m, heightTol = m (optional) } in game coordinates. The
-- car passes it by entering the circle, from any direction, with its
-- reference point within the height tolerance of the base. (The route file
-- and the code still call checkpoints "checkpoints".)

local M = {}

-- Diameter, m: a little over two 12 ft US lanes.
M.DEFAULT_WIDTH = 8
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

-- Did the move p0 -> p1 enter the checkpoint? Returns the fraction along
-- p0 -> p1 where it first touched the circle (0..1; 0 if p0 was already
-- inside), or nil. Testing the segment, not just p1, catches a fast car at a
-- low frame rate that goes right through in one frame.
function M.crossing(checkpoint, p0, p1)
  local r = checkpoint.width / 2
  local ox, oy = p0.x - checkpoint.pos.x, p0.y - checkpoint.pos.y
  local dx, dy = p1.x - p0.x, p1.y - p0.y
  local c = ox * ox + oy * oy - r * r
  local f
  if c <= 0 then
    f = 0
  else
    -- |o + f d|^2 = r^2: a f^2 + 2 b f + c = 0, first root
    local a = dx * dx + dy * dy
    local b = ox * dx + oy * dy
    local disc = b * b - a * c
    if a < 1e-12 or b >= 0 or disc < 0 then return nil end
    f = (-b - math.sqrt(disc)) / a
    if f > 1 then return nil end
  end
  if not heightOk(checkpoint, p0.z + (p1.z - p0.z) * f) then return nil end
  return f
end

return M
