-- renderer: draws checkpoints as tall translucent cylinders with the GE
-- debugDrawer, every frame. Redrawing each frame means origin shifts and
-- streaming never leave stale objects behind.

local checkpointDetector = require('earthTimeTrial/checkpointDetector')

local M = {}

M.MAX_DRAW_DISTANCE = 2000 -- m; beyond this the HUD is enough
M.HEIGHT = 100             -- m; a column this tall clears trees and buildings from 1 km away
M.SINK = 2                 -- m below the base, so it doesn't float on a slope
M.LABEL_HEIGHT = 6         -- m; at eye level, not at the top

-- Translucent, so the road stays visible through the next checkpoint.
local STYLES = {
  next     = { r = 0.2, g = 0.9, b = 0.3, a = 0.35 },  -- green, like the start (orange was murky)
  after    = { r = 1.0, g = 1.0, b = 1.0, a = 0.12 },
  start    = { r = 0.2, g = 0.9, b = 0.3, a = 0.35 },
  recorded = { r = 0.3, g = 0.7, b = 1.0, a = 0.3 },
  -- the start wall: very transparent white, red after a false start until the
  -- car backs off it or is reset
  wall          = { r = 1.0, g = 1.0, b = 1.0, a = 0.15 },
  wallFalseStart = { r = 1.0, g = 0.15, b = 0.1, a = 0.6 },
}

M.WALL_SINK = 0.3 -- m of the wall below the start's altitude, so it doesn't float

local function v3(x, y, z) return vec3(x, y, z) end

-- checkpoint: a game-space frame from session:checkpointFrame. style: a key of STYLES.
function M.drawCheckpoint(checkpoint, style, label, carPos)
  local dd = rawget(_G, 'debugDrawer')
  if not dd or not checkpoint then return end
  if carPos and checkpointDetector.horizontalDistance(checkpoint.pos, carPos) > M.MAX_DRAW_DISTANCE then return end
  local c = STYLES[style] or STYLES.next
  local p = checkpoint.pos
  -- a checkpoint still waiting for its altitude sits at height 0: draw it
  -- from the car's height instead, which is near enough to see
  local base = (checkpoint.needsAlt and carPos) and carPos.z or p.z
  pcall(function()
    dd:drawCylinder(v3(p.x, p.y, base - M.SINK), v3(p.x, p.y, base + M.HEIGHT),
      checkpoint.width / 2, ColorF(c.r, c.g, c.b, c.a))
    if label then
      dd:drawTextAdvanced(v3(p.x, p.y, base + M.LABEL_HEIGHT), String(label),
        ColorF(1, 1, 1, 1), true, false, ColorI(0, 0, 0, 160))
    end
  end)
end

-- The start wall (checkpointDetector.wall): a box WALL_HEIGHT tall and
-- WALL_THICKNESS thick across its width.
function M.drawWall(wall, style, carPos)
  local dd = rawget(_G, 'debugDrawer')
  if not dd or not wall then return end
  if carPos and checkpointDetector.horizontalDistance(wall.center, carPos) > M.MAX_DRAW_DISTANCE then return end
  local c = STYLES[style] or STYLES.wall
  local rx, ry = wall.dir.y, -wall.dir.x
  local z = wall.center.z - M.WALL_SINK + wall.height / 2
  local hw = wall.halfWidth
  pcall(function()
    -- along the wall from end to end; the cross-section is (height, thickness)
    dd:drawSquarePrism(v3(wall.center.x - rx * hw, wall.center.y - ry * hw, z),
      v3(wall.center.x + rx * hw, wall.center.y + ry * hw, z),
      Point2F(wall.height, wall.thickness), Point2F(wall.height, wall.thickness),
      ColorF(c.r, c.g, c.b, c.a))
  end)
end

-- Draw the next checkpoint and a faint one for the checkpoint after, and the
-- start wall until GO (the start itself is hidden once Start is pressed).
function M.drawSession(session, carPos, showAfter)
  if session.state == 'approach' or session.state == 'staged' then
    M.drawWall(session:wallFrame(), session.wallRed and 'wallFalseStart' or 'wall', carPos)
  end
  local idx = session:upcoming(2)
  local n = #session.route.checkpoints
  for k, ci in ipairs(idx) do
    if k == 1 or showAfter then
      local style = (k == 1) and ((ci == 1 and session.state ~= 'running') and 'start' or 'next') or 'after'
      local label
      if k == 1 then
        if ci == 1 and session.state ~= 'running' then label = 'START'
        elseif session.route.type ~= 'circuit' and session.step == #session.seq then label = 'FINISH'
        elseif ci == 1 then label = string.format('LAP %d', session:lap() + 1)
        -- matches the HUD: a circuit's lap has one more sector than it has
        -- checkpoints after the start (the run back to the line)
        else label = string.format('%d / %d', ci - 1, session.route.type == 'circuit' and n or n - 1) end
      end
      M.drawCheckpoint(session:checkpointFrame(ci), style, label, carPos)
    end
  end
end

-- Checkpoints placed so far while making a route. frames: list of game-space frames.
function M.drawRecorder(frames, carPos)
  for i, f in ipairs(frames) do
    M.drawCheckpoint(f, i == 1 and 'start' or 'recorded', i == 1 and 'START' or tostring(i - 1), carPos)
  end
end

return M
