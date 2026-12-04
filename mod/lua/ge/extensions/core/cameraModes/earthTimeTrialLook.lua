-- Time Trials for BeamNG.Earth: the gate edit's eye camera. A global camera
-- that orbits a fixed point (the checkpoint) and always looks at it: the
-- mouse or the turn keys (and A/D) circle it and tilt up and down, W/S and
-- the zoom move closer or further. Set with
--   core_camera.setGlobalCameraByName('earthTimeTrialLook', false, { target = vec3, yaw = rad, pitch = rad, dist = m })
-- (yaw 0: south of the target, looking north; pitch: up from level). Signs
-- and rates as the game's own orbit cameras.

local C = {}
C.__index = C

local MIN_DIST, MAX_DIST = 3, 300
local MIN_PITCH, MAX_PITCH = math.rad(3), math.rad(85)
local MOUSE_RATE = math.rad(10)   -- per unit of mouse movement
local KEY_RATE = math.rad(90)     -- per second, a key held
local ZOOM_RATE = 1.5             -- distance x e^(rate) per second, zooming
local FOV = 65

function C:init()
  self.isGlobal = true
  self.hidden = true   -- (not in the game's camera cycle)
  self.target = vec3(0, 0, 0)
  self.yaw, self.pitch, self.dist = 0, math.rad(35), 18
end

function C:reset() end

function C:setCustomData(d)
  if d.target then self.target = vec3(d.target) end
  self.yaw = d.yaw or self.yaw
  self.pitch = clamp(d.pitch or self.pitch, MIN_PITCH, MAX_PITCH)
  self.dist = clamp(d.dist or self.dist, MIN_DIST, MAX_DIST)
end

function C:setRef(target)
  self.target = vec3(target)
end

function C:update(data)
  local dt = data.dt
  local mm = MoveManager
  self.yaw = self.yaw - mm.yawRelative * MOUSE_RATE
    - (mm.yawRight - mm.yawLeft + mm.left - mm.right) * KEY_RATE * dt
  self.pitch = clamp(self.pitch - mm.pitchRelative * MOUSE_RATE
    + (mm.pitchUp - mm.pitchDown) * KEY_RATE * dt, MIN_PITCH, MAX_PITCH)
  self.yaw = (self.yaw + math.pi) % (2 * math.pi) - math.pi
  local zoom = mm.zoomIn - mm.zoomOut + mm.backward - mm.forward
  self.dist = clamp(self.dist * math.exp(zoom * ZOOM_RATE * dt), MIN_DIST, MAX_DIST)

  local cp = math.cos(self.pitch)
  local offset = vec3(math.sin(self.yaw) * cp, -math.cos(self.yaw) * cp, math.sin(self.pitch))
  local pos = self.target + offset * self.dist
  data.res.pos = pos
  data.res.rot = quatFromDir(self.target - pos, vec3(0, 0, 1))
  data.res.fov = FOV
  return true
end

-- the game's camera class pattern
return function(...)
  local o = ... or {}
  setmetatable(o, C)
  o:init()
  return o
end
