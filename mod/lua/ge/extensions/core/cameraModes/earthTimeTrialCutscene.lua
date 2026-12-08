-- Time Trials for BeamNG.Earth: the cutscene camera before a route's first
-- Start. A global camera that shows what the extension tells it each frame
-- (earthTimeTrial/cutscene.lua works out the shots): where the eye is and a
-- point to look at. No input moves it. Set with
--   core_camera.setGlobalCameraByName('earthTimeTrialCutscene', false, { eye = vec3, look = vec3 })
-- then, each frame, its setShot(eye, look).

local C = {}
C.__index = C

local FOV = 55

function C:init()
  self.isGlobal = true
  self.hidden = true   -- (not in the game's camera cycle)
  self.eye = vec3(0, 0, 10)
  self.look = vec3(0, 1, 10)
end

function C:reset() end

function C:setCustomData(d)
  if d.eye then self.eye = vec3(d.eye) end
  if d.look then self.look = vec3(d.look) end
end

function C:setShot(eye, look)
  self.eye = vec3(eye)
  self.look = vec3(look)
end

function C:update(data)
  data.res.pos = self.eye
  data.res.rot = quatFromDir(self.look - self.eye, vec3(0, 0, 1))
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
