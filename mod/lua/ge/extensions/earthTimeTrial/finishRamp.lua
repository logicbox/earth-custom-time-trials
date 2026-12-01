-- finishRamp (experimental): the game's Metal Ramp prop (a vehicle,
-- 'metal_ramp') set down on a sprint's finish line, facing the way the route
-- arrives, for a jump to watch with the free camera at the finish (only with
-- the freeCameraAtFinish setting; the extension decides when).
--
-- It's spawned once the car is within SPAWN_WITHIN m of the finish (by then
-- the ground there has streamed in, so it lands on the road), its foot
-- PAST_LINE m past the line so the run is timed before the car takes off,
-- and removed when the run ends (restart, a new run, the route closed, the
-- level ending). The game calls go through a backend, so tests can stand in
-- for them.

local M = {}

M.MODEL = 'metal_ramp'
M.SPAWN_WITHIN = 300   -- m (horizontal) from the finish
M.PAST_LINE = 4        -- m from the finish line to the ramp's centre, along the route
M.FLIP = false         -- turn it round, if the model's front turns out to be its high end
M.LIFT = 0.05          -- m between the ground and the bottom of its box

local function groundAt(v3, x, y, z)
  local be_ = rawget(_G, 'be')
  if not be_ then return z end
  local ground = be_:getSurfaceHeightBelow(v3(x, y, z + 3))
  if ground and ground > -1e6 then return ground end
  return z
end

-- Where to put the vehicle's position (its reference node, which isn't its
-- middle: a spawned vehicle sits by that node) so its bounding box is
-- centred on (x, y) with its bottom at z. box: the spawned vehicle's
-- getSpawnWorldOOBB(); at: its position then.
function M.refFor(box, at, x, y, z)
  local c, h = box:getCenter(), box:getHalfExtents()
  local down = 0   -- how far the box reaches below its centre
  for i, half in ipairs({ h.x, h.y, h.z }) do
    down = down + math.abs(box:getAxis(i - 1).z * half)
  end
  return { x = x + (at.x - c.x), y = y + (at.y - c.y), z = z + (at.z - (c.z - down)) }
end

local function gameBackend()
  return {
    spawn = function(pos, dir)
      local cv, v3, q = rawget(_G, 'core_vehicles'), rawget(_G, 'vec3'), rawget(_G, 'quatFromDir')
      if not cv or not v3 or not q then return nil end
      local rot = q(v3(dir.x, dir.y, 0), v3(0, 0, 1))
      local z = groundAt(v3, pos.x, pos.y, pos.z)
      local veh = cv.spawnNewVehicle(M.MODEL, {
        pos = v3(pos.x, pos.y, z + M.LIFT), rot = rot,
        autoEnterVehicle = false, vehicleName = 'ett_finish_ramp',
      })
      if not veh then return nil end
      -- then centred where it was meant to go, on the ground
      local ok, err = pcall(function()
        local r = M.refFor(veh:getSpawnWorldOOBB(), veh:getPosition(), pos.x, pos.y, z + M.LIFT)
        local sp = rawget(_G, 'spawn')
        if sp and sp.safeTeleport then sp.safeTeleport(veh, v3(r.x, r.y, r.z), rot)
        else veh:setPosition(v3(r.x, r.y, r.z)) end
      end)
      if not ok then
        local log = rawget(_G, 'log')
        if log then pcall(log, 'W', 'earthTimeTrial', 'Finish ramp: could not centre it: ' .. tostring(err)) end
      end
      return veh:getID()
    end,
    remove = function(id)
      local be_ = rawget(_G, 'be')
      local obj = be_ and be_:getObjectByID(id)
      if obj then obj:delete() end
    end,
  }
end

local backend = gameBackend()
local rampId = nil
local failed = false   -- a failed spawn isn't retried (until clear) or logged twice

function M.setBackend(b) backend, rampId, failed = b or gameBackend(), nil, false end

local function warn(what, err)
  local log = rawget(_G, 'log')
  if log then pcall(log, 'W', 'earthTimeTrial', 'Finish ramp: ' .. what .. ': ' .. tostring(err)) end
end

-- Each frame while the finish is next. finish: its game position {x, y, z};
-- dir: {x, y} unit direction the route arrives in; carPos: the car's.
function M.update(finish, dir, carPos)
  if rampId or failed or not finish or not dir or not carPos then return end
  local dx, dy = finish.x - carPos.x, finish.y - carPos.y
  if dx * dx + dy * dy > M.SPAWN_WITHIN * M.SPAWN_WITHIN then return end
  local fx, fy = dir.x, dir.y
  if M.FLIP then fx, fy = -fx, -fy end
  local at = { x = finish.x + dir.x * M.PAST_LINE, y = finish.y + dir.y * M.PAST_LINE, z = finish.z }
  local ok, id = pcall(backend.spawn, at, { x = fx, y = fy })
  if ok and id then
    rampId = id
  else
    failed = true
    warn('could not spawn ' .. M.MODEL, ok and 'no vehicle' or id)
  end
end

-- Remove it (and allow another spawn).
function M.clear()
  failed = false
  if not rampId then return end
  local id = rampId
  rampId = nil
  local ok, err = pcall(backend.remove, id)
  if not ok then warn('could not remove it', err) end
end

-- The ramp's vehicle id, or nil (tests, and so it isn't taken for the player's).
function M.id() return rampId end

return M
