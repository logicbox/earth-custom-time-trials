-- cutscene: the camera shots before a route's first Start (the cutscenes
-- setting), as plain maths, so it can be tested: where the eye is and what
-- it looks at, at time t, for the car as it stands. The extension hides the
-- UI, shows these through its cutscene camera, then starts the countdown.
--
-- Shot 1 (SHOT1 s): high above and behind the car, off to one side,
-- looking down at it, craning down and round a little while the view rises
-- towards the horizon, as far as keeps the car in the frame.
-- Shot 2 (SHOT2 s): a cut to close in at a front three-quarter, swinging
-- round to nearly head on, looking at the car. Which side each comes from,
-- and by how much, is random (new()).

local M = {}

M.SHOT1 = 5              -- s
M.SHOT2 = 3              -- s
M.HIGH_BACK = 20         -- m behind the car, shot 1's start
M.HIGH_UP = 20           -- m above it
M.LOW_BACK = 14.5        -- m behind, shot 1's end (half way in from HIGH_BACK)
M.LOW_UP = 10.6          -- m above the car's middle, shot 1's end (half way down)
M.SWING1 = math.rad(15)  -- shot 1's swing round the car, either way
M.OFF1_MIN, M.OFF1 = math.rad(15), math.rad(35)   -- shot 1 starts this far off straight behind, either side
M.NEAR = 5.5             -- m from the car's middle, shot 2
M.NEAR_UP = 1.2            -- m above it
M.QUARTER_MIN, M.QUARTER_MAX = math.rad(40), math.rad(60)   -- shot 2's start off head on
M.END_MIN, M.END_MAX = math.rad(10), math.rad(20)           -- and its end: nearly, not quite, head on
M.TITLE_AT = 2           -- s into shot 1 the route's name shows (until the cut to shot 2)
M.HORIZON = 1000         -- m: how far out the look point is, shot 1
M.FOV = 55               -- degrees, the cutscene camera's (vertical) field of view
M.KEEP = 0.7             -- shot 1's view rises until the car is this far from the middle to the frame's edge

function M.duration() return M.SHOT1 + M.SHOT2 end

-- The cutscene's own random numbers (0 <= x < 1), seeded from the clock the
-- first time: the game never seeds math.random, so it gives the same choices
-- every time the game starts.
local seed
function M.random()
  if not seed then
    seed = (os.time() + math.floor(os.clock() * 1e6)) % 2147483647
    if seed == 0 then seed = 1 end
  end
  seed = (seed * 16807) % 2147483647
  return seed / 2147483647
end

-- A cutscene's random choices. rand: M.random or a stand-in (no arguments:
-- 0 <= x < 1).
function M.new(rand)
  rand = rand or M.random
  local function side() return rand() < 0.5 and -1 or 1 end
  local s1 = side()
  return {
    off1 = s1 * (M.OFF1_MIN + rand() * (M.OFF1 - M.OFF1_MIN)),   -- where shot 1 starts round from behind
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
    -- looking at the car, the view rising towards the horizon, but only so
    -- far that the car stays KEEP of the way from the middle to the frame's
    -- bottom edge
    local tx, ty, tz = car.x - eye.x, car.y - eye.y, car.z - eye.z
    local hl = math.sqrt(tx * tx + ty * ty)
    local down = math.atan2(-tz, hl)                                  -- the car, below level
    local rise = math.min(down, math.rad(M.FOV) / 2 * M.KEEP) * u
    local pitch = -(down - rise)
    local cp = math.cos(pitch)
    local look = { x = eye.x + tx / hl * cp * M.HORIZON, y = eye.y + ty / hl * cp * M.HORIZON,
                   z = eye.z + math.sin(pitch) * M.HORIZON }
    return { shot = 1, eye = eye, look = look }
  end
  local u = ease((t - M.SHOT1) / M.SHOT2)
  local front = turn(fwd, c.side2 * lerp(c.quarter, c.finish, u))   -- round to nearly straight ahead
  local eye = { x = car.x + front.x * M.NEAR, y = car.y + front.y * M.NEAR, z = car.z + M.NEAR_UP }
  return { shot = 2, eye = eye, look = { x = car.x, y = car.y, z = car.z } }
end

-- A sprint's finish (the extension runs it): the game drops at once to
-- SLOWMO speed ("PB!" shows as usual), and after SIDE_AFTER s cuts to the
-- side-on shot for SIDE_SHOT s, then back to normal speed and the car's
-- camera. The side-on shot: beside the car, SIDE_GAP m out from its side
-- (close, so it's less likely to be inside a building) across the way it
-- was going when the shot began, SIDE_UP m up, keeping that offset as the
-- car goes on, so it tracks it, and looking at it. All in real seconds.
M.SLOWMO = 0.25          -- the game's speed from the finish to the end of the side-on shot (1: normal)
M.SIDE_AFTER = 2         -- s from the finish, in slow motion, before the side-on shot
M.SIDE_SHOT = 4          -- s the side-on shot holds
M.SIDE_GAP = 3           -- m out from the car's side
M.SIDE_UP = 0            -- m above the car's middle

-- Which way the shot looks from: { x, y }, the unit vector from the car to
-- the eye, level. travel: the car's velocity { x, y } (or nil); fwd: the way
-- it faces, for when it's barely moving; side: -1 (left) or 1 (right).
function M.sideOf(travel, fwd, side)
  local d = fwd
  if travel then
    local l = math.sqrt(travel.x * travel.x + travel.y * travel.y)
    if l > 1 then d = { x = travel.x / l, y = travel.y / l } end
  end
  return { x = d.y * side, y = -d.x * side }   -- (side 1: to the right of the way it goes)
end

-- The side-on shot for the car's middle (car: { x, y, z }), out (sideOf)
-- and the car's half width (m, from its middle to its side).
function M.sideOn(car, out, halfWidth)
  local d = (halfWidth or 0) + M.SIDE_GAP
  return {
    eye = { x = car.x + out.x * d, y = car.y + out.y * d, z = car.z + M.SIDE_UP },
    look = { x = car.x, y = car.y, z = car.z },
  }
end

return M
