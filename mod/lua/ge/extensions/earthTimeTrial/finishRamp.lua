-- finishRamp (experimental): the game's Metal Ramp prop (a vehicle,
-- 'metal_ramp') set down on a sprint's finish line, facing the way the route
-- arrives, for a jump to watch with the free camera at the finish (only with
-- the freeCameraAtFinish setting; the extension decides when).
--
-- It's spawned once the car is within SPAWN_WITHIN m of the finish (by then
-- the ground there has streamed in, so it lands on the road), its centre
-- PAST_LINE m past the line less its own length (brought back towards the
-- car by its length), and removed when the run ends (restart, a new run, the
-- route closed, the level ending). Its length and height are measured once
-- it's spawned: the height raises the finish's flag, and the free camera
-- waits until the car's middle is past the ramp's far end (passedEnd). The
-- game calls go through a backend, so tests can stand in for them.

local M = {}

M.MODEL = 'metal_ramp'
M.SPAWN_WITHIN = 300   -- m (horizontal) from the finish
M.PAST_LINE = 4        -- m from the finish line to the ramp's centre, along the route, before
                       -- it's brought back by its length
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

-- The box's extent along the unit direction (dx, dy, dz), from its centre.
local function halfAlong(box, dx, dy, dz)
  local h = box:getHalfExtents()
  local n = 0
  for i, half in ipairs({ h.x, h.y, h.z }) do
    local a = box:getAxis(i - 1)
    n = n + math.abs((a.x * dx + a.y * dy + a.z * dz) * half)
  end
  return n
end

-- A spawned ramp's size: its length along dir and its height. box: its
-- getSpawnWorldOOBB().
function M.sizeOf(box, dir)
  return { length = 2 * halfAlong(box, dir.x, dir.y, 0), height = 2 * halfAlong(box, 0, 0, 1) }
end

local function gameBackend()
  return {
    -- Spawn it centred at pos (less its length back along dir), facing
    -- face; returns { id, length, height }.
    spawn = function(pos, dir, face)
      local cv, v3, q = rawget(_G, 'core_vehicles'), rawget(_G, 'vec3'), rawget(_G, 'quatFromDir')
      if not cv or not v3 or not q then return nil end
      local rot = q(v3(face.x, face.y, 0), v3(0, 0, 1))
      local z = groundAt(v3, pos.x, pos.y, pos.z)
      local veh = cv.spawnNewVehicle(M.MODEL, {
        pos = v3(pos.x, pos.y, z + M.LIFT), rot = rot,
        autoEnterVehicle = false, vehicleName = 'ett_finish_ramp',
      })
      if not veh then return nil end
      local out = { id = veh:getID() }
      -- then centred where it was meant to go, brought back by its length, on the ground
      local ok, err = pcall(function()
        local box = veh:getSpawnWorldOOBB()
        local size = M.sizeOf(box, dir)
        out.length, out.height = size.length, size.height
        local x, y = pos.x - dir.x * size.length, pos.y - dir.y * size.length
        local r = M.refFor(box, veh:getPosition(), x, y, groundAt(v3, x, y, pos.z) + M.LIFT)
        local sp = rawget(_G, 'spawn')
        if sp and sp.safeTeleport then sp.safeTeleport(veh, v3(r.x, r.y, r.z), rot)
        else veh:setPosition(v3(r.x, r.y, r.z)) end
      end)
      if not ok then
        local log = rawget(_G, 'log')
        if log then pcall(log, 'W', 'earthTimeTrial', 'Finish ramp: could not place it: ' .. tostring(err)) end
      end
      return out
    end,
    remove = function(id)
      local be_ = rawget(_G, 'be')
      local obj = be_ and be_:getObjectByID(id)
      if obj then obj:delete() end
    end,
  }
end

local backend = gameBackend()
local ramp = nil       -- { id, length, height }, while there's one
local lastHeight = nil -- the height of the last one spawned, kept between runs (the flag)
local failed = false   -- a failed spawn isn't retried (until clear) or logged twice

function M.setBackend(b) backend, ramp, lastHeight, failed = b or gameBackend(), nil, nil, false end

local function warn(what, err)
  local log = rawget(_G, 'log')
  if log then pcall(log, 'W', 'earthTimeTrial', 'Finish ramp: ' .. what .. ': ' .. tostring(err)) end
end

-- Each frame while the finish is next. finish: its game position {x, y, z};
-- dir: {x, y} unit direction the route arrives in; carPos: the car's.
function M.update(finish, dir, carPos)
  if ramp or failed or not finish or not dir or not carPos then return end
  local dx, dy = finish.x - carPos.x, finish.y - carPos.y
  if dx * dx + dy * dy > M.SPAWN_WITHIN * M.SPAWN_WITHIN then return end
  local face = M.FLIP and { x = -dir.x, y = -dir.y } or { x = dir.x, y = dir.y }
  local at = { x = finish.x + dir.x * M.PAST_LINE, y = finish.y + dir.y * M.PAST_LINE, z = finish.z }
  local ok, r = pcall(backend.spawn, at, { x = dir.x, y = dir.y }, face)
  if ok and r and r.id then
    ramp = { id = r.id, length = r.length or 0, height = r.height }
    if r.height then lastHeight = r.height end
  else
    failed = true
    warn('could not spawn ' .. M.MODEL, ok and 'no vehicle' or r)
  end
end

-- Remove it (and allow another spawn).
function M.clear()
  failed = false
  if not ramp then return end
  local id = ramp.id
  ramp = nil
  local ok, err = pcall(backend.remove, id)
  if not ok then warn('could not remove it', err) end
end

-- The ramp's vehicle id, or nil.
function M.id() return ramp and ramp.id end

-- The ramp's height (m), or the last one's once it's gone; nil before any.
function M.height() return (ramp and ramp.height) or lastHeight end

-- Is more than half the car past the ramp's far end: its middle (carCentre,
-- {x, y}) beyond it, along dir? finish, dir: as for update (the finish's
-- position now, so a rebase doesn't matter). nil without a ramp.
function M.passedEnd(finish, dir, carCentre)
  if not ramp or not finish or not dir or not carCentre then return nil end
  local along = M.PAST_LINE - ramp.length / 2   -- the far end, from the finish line
  local ex, ey = finish.x + dir.x * along, finish.y + dir.y * along
  return (carCentre.x - ex) * dir.x + (carCentre.y - ey) * dir.y > 0
end

return M
