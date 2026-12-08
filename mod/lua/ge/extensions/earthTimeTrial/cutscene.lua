-- cutscene: the camera shots before a route's first Start (the cutscenes
-- setting), as plain maths, so it can be tested: where the eye is and what
-- it looks at, at time t, for the car as it stands. The extension hides the
-- UI, shows these through its cutscene camera, then starts the countdown.
--
-- Shot 1 (SHOT1 s): high above and behind the car, looking down at it,
-- craning down and round a little while the view rises to the horizon.
-- Shot 2 (SHOT2 s): a cut to close in at a front three-quarter, swinging
-- round to nearly head on, looking at the car. Which side each comes from,
-- and by how much, is random (new()).

local M = {}

M.SHOT1 = 3              -- s
M.SHOT2 = 3              -- s
M.HIGH_BACK = 20         -- m behind the car, shot 1's start
M.HIGH_UP = 20           -- m above it
M.LOW_BACK = 14.5        -- m behind, shot 1's end (half way in from HIGH_BACK)
M.LOW_UP = 10.6          -- m above the car's middle, shot 1's end (half way down)
M.SWING1 = math.rad(15)  -- shot 1's swing round the car, either way
M.OFF1 = math.rad(30)    -- most shot 1 starts off straight behind, either side
M.NEAR = 5.5             -- m from the car's middle, shot 2
M.NEAR_UP = 0.5          -- m above it
M.QUARTER_MIN, M.QUARTER_MAX = math.rad(40), math.rad(60)   -- shot 2's start off head on
M.END_MIN, M.END_MAX = math.rad(10), math.rad(20)           -- and its end: nearly, not quite, head on
M.HORIZON = 1000         -- m: the end of shot 1 looks this far out, level

function M.duration() return M.SHOT1 + M.SHOT2 end

-- A cutscene's random choices. rand: math.random or a stand-in (no
-- arguments: 0 <= x < 1).
function M.new(rand)
  rand = rand or math.random
  local function side() return rand() < 0.5 and -1 or 1 end
  return {
    off1 = (rand() * 2 - 1) * M.OFF1,                 -- where shot 1 starts round from behind
    swing1 = side() * M.SWING1,                       -- and which way it swings
    side2 = side(),                                   -- shot 2: left or right front quarter
    quarter = M.QUARTER_MIN + rand() * (M.QUARTER_MAX - M.QUARTER_MIN),
    finish = M.END_MIN + rand() * (M.END_MAX - M.END_MIN),   -- shot 2's end off head on (the same side)
  }
end

local function ease(u)   -- 0..1, slow in and out
  u = math.max(0, math.min(1, u))
  return u * u * (3 - 2 * u)
end

local function lerp(a, b, u) return a + (b - a) * u end

-- the horizontal unit vector at angle a round from dir (radians, anticlockwise from above)
local function turn(dir, a)
  local c, s = math.cos(a), math.sin(a)
  return { x = dir.x * c - dir.y * s, y = dir.x * s + dir.y * c }
end

-- The shot at time t (s since the cutscene began). car: { x, y, z } its
-- middle; fwd: { x, y } the way it faces (unit). Returns { shot (1 or 2),
-- eye = { x, y, z }, look = { x, y, z } (a point to look at) }, or nil once
-- it's over.
function M.at(c, t, car, fwd)
  if t >= M.duration() then return nil end
  if t < M.SHOT1 then
    local u = ease(t / M.SHOT1)
    local back = turn({ x = -fwd.x, y = -fwd.y }, c.off1 + c.swing1 * u)
    local dist = lerp(M.HIGH_BACK, M.LOW_BACK, u)
    local eye = { x = car.x + back.x * dist, y = car.y + back.y * dist, z = car.z + lerp(M.HIGH_UP, M.LOW_UP, u) }
    -- looking at the car, rising to level over the car towards the horizon
    local tx, ty, tz = car.x - eye.x, car.y - eye.y, car.z - eye.z
    local tl = math.sqrt(tx * tx + ty * ty + tz * tz)
    local hl = math.sqrt(tx * tx + ty * ty)
    local dx, dy, dz = tx / tl, ty / tl, tz / tl                     -- at the car
    local lx, ly = tx / hl, ty / hl                                   -- level, past it
    local ux, uy, uz = lerp(dx, lx, u), lerp(dy, ly, u), lerp(dz, 0, u)
    local ul = math.sqrt(ux * ux + uy * uy + uz * uz)
    local look = { x = eye.x + ux / ul * M.HORIZON, y = eye.y + uy / ul * M.HORIZON, z = eye.z + uz / ul * M.HORIZON }
    return { shot = 1, eye = eye, look = look }
  end
  local u = ease((t - M.SHOT1) / M.SHOT2)
  local front = turn(fwd, c.side2 * lerp(c.quarter, c.finish, u))   -- round to nearly straight ahead
  local eye = { x = car.x + front.x * M.NEAR, y = car.y + front.y * M.NEAR, z = car.z + M.NEAR_UP }
  return { shot = 2, eye = eye, look = { x = car.x, y = car.y, z = car.z } }
end

return M
