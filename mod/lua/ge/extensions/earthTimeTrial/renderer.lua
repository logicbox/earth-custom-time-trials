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

-- Which way next: a sign inside the next checkpoint's column, always facing
-- the car, with an arrow rotated by the turn after it (turnHint.lua): up is
-- straight on, sideways left or right, down back. Drawn from bars, like a
-- road sign seen from wherever the car approaches.
M.SIGN_HEIGHT = 9    -- m above the checkpoint's base, the arrow's centre
M.SIGN_LENGTH = 4    -- m, the arrow's shaft
M.SIGN_HEAD = 1.6    -- m, each side of the arrow head
M.SIGN_BAR = 0.35    -- m, the bars' thickness
M.SIGN_COLOUR = { r = 1.0, g = 0.81, b = 0.42, a = 0.9 }

function M.drawTurnSign(frame, turn, carPos, carDir)
  local dd = rawget(_G, 'debugDrawer')
  if not dd or not frame or not turn or turn.kind == 'finish' or not carPos then return end
  local p = frame.pos
  -- the direction the car looks at the sign from (car -> checkpoint); right
  -- next to it, the car's own direction
  local fx, fy = p.x - carPos.x, p.y - carPos.y
  local l = math.sqrt(fx * fx + fy * fy)
  if l < 3 and carDir then fx, fy, l = carDir.x, carDir.y, math.sqrt(carDir.x ^ 2 + carDir.y ^ 2) end
  if l < 1e-6 then return end
  fx, fy = fx / l, fy / l
  local rx, ry = fy, -fx   -- the sign's right, as the driver sees it
  local a = math.rad(turn.angle or 0)
  local ca, sa = math.cos(a), math.sin(a)
  -- in the sign's plane: d along the arrow, n across it (up is z)
  local d = { x = rx * sa, y = ry * sa, z = ca }
  local n = { x = rx * ca, y = ry * ca, z = -sa }
  local c = { x = p.x, y = p.y, z = p.z + M.SIGN_HEIGHT }
  local function at(base, v, k) return { x = base.x + v.x * k, y = base.y + v.y * k, z = base.z + v.z * k } end
  local tail, tip = at(c, d, -M.SIGN_LENGTH / 2), at(c, d, M.SIGN_LENGTH / 2)
  local k30, s30 = math.cos(math.rad(35)), math.sin(math.rad(35))
  local back1 = { x = -d.x * k30 + n.x * s30, y = -d.y * k30 + n.y * s30, z = -d.z * k30 + n.z * s30 }
  local back2 = { x = -d.x * k30 - n.x * s30, y = -d.y * k30 - n.y * s30, z = -d.z * k30 - n.z * s30 }
  local col = M.SIGN_COLOUR
  local w = Point2F(M.SIGN_BAR, M.SIGN_BAR)
  pcall(function()
    local cf = ColorF(col.r, col.g, col.b, col.a)
    for _, bar in ipairs({ { tail, tip }, { tip, at(tip, back1, M.SIGN_HEAD) }, { tip, at(tip, back2, M.SIGN_HEAD) } }) do
      dd:drawSquarePrism(v3(bar[1].x, bar[1].y, bar[1].z), v3(bar[2].x, bar[2].y, bar[2].z), w, w, cf)
    end
  end)
end

-- Draw the next checkpoint and a faint one for the checkpoint after, and the
-- start wall until GO (the start itself is hidden once Start is pressed).
-- carDir: the car's forward direction, for the which-way-next sign.
function M.drawSession(session, carPos, showAfter, carDir)
  if session.state == 'approach' or session.state == 'staged' then
    M.drawWall(session:wallFrame(), session.wallRed and 'wallFalseStart' or 'wall', carPos)
  end
  -- which way after the next checkpoint, once it's coming up (running only)
  if session.state == 'running' then
    local nextIdx = session:upcoming(1)[1]
    M.drawTurnSign(nextIdx and session:checkpointFrame(nextIdx), session:turnHint(carPos, carDir), carPos, carDir)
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
