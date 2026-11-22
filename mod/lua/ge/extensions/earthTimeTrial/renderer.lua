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
  -- from GO until more than half the car is through it
  wallGo         = { r = 0.2, g = 0.9, b = 0.3, a = 0.6 },
}

M.WALL_SINK = 0.3 -- m of the wall below the start's altitude, so it doesn't float

local function v3(x, y, z) return vec3(x, y, z) end

-- checkpoint: a game-space frame from session:checkpointFrame. style: a key of STYLES.
function M.drawCheckpoint(checkpoint, style, label, carPos, fade)
  local dd = rawget(_G, 'debugDrawer')
  if not dd or not checkpoint then return end
  fade = fade or 1
  if fade <= 0 then return end
  if carPos and checkpointDetector.horizontalDistance(checkpoint.pos, carPos) > M.MAX_DRAW_DISTANCE then return end
  local c = STYLES[style] or STYLES.next
  local p = checkpoint.pos
  -- a checkpoint still waiting for its altitude sits at height 0: draw it
  -- from the car's height instead, which is near enough to see
  local base = (checkpoint.needsAlt and carPos) and carPos.z or p.z
  pcall(function()
    dd:drawCylinder(v3(p.x, p.y, base - M.SINK), v3(p.x, p.y, base + M.HEIGHT),
      checkpoint.width / 2, ColorF(c.r, c.g, c.b, c.a * fade))
    if label then
      dd:drawTextAdvanced(v3(p.x, p.y, base + M.LABEL_HEIGHT), String(label),
        ColorF(1, 1, 1, fade), true, false, ColorI(0, 0, 0, math.floor(160 * fade + 0.5)))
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

-- Which way next: a sign inside the next checkpoint's column, about cockpit
-- height, pointing one of four ways for the turn after the checkpoint
-- (turnHint.lua): up for ahead, left, right, or down for back. It's an arrow
-- of a cube (the square) and a pyramid tapering to a point (the triangle),
-- both drawSquarePrism, the call the columns and the start wall use; seen
-- from the car it's a square with a triangle on it, from any angle. Its
-- "up" and "right" are as the driver sees them (the plane facing the car).
-- It goes with its checkpoint.
M.SIGN_HEIGHT = 2.3      -- m above the checkpoint's altitude, the arrow's centre
                         -- (its lowest point 0.8 m up, pointing up or down)
M.SIGN_BODY = 1.4        -- m, the cube's side
M.SIGN_HEAD_WIDTH = 2.8  -- m, the pyramid's base
M.SIGN_HEAD_LENGTH = 1.6 -- m, the pyramid's height
M.SIGN_COLOUR = { r = 1.0, g = 0.81, b = 0.42, a = 0.9 }

-- the four ways the arrow points, as a rotation from up (degrees, + right)
local SIGN_TURN = { ahead = 0, right = 90, back = 180, left = -90 }

local signFailed = false   -- log the first drawing error only

function M.drawTurnSign(frame, turn, carPos, carDir)
  local dd = rawget(_G, 'debugDrawer')
  if not dd or not frame or not turn or not carPos then return end
  local rot = SIGN_TURN[turn.kind]
  if not rot then return end   -- (the finish: its label already says so)
  local p = frame.pos
  -- the direction the car looks at the sign from (car -> checkpoint); right
  -- on top of it, the car's own direction
  local fx, fy = p.x - carPos.x, p.y - carPos.y
  local l = math.sqrt(fx * fx + fy * fy)
  if l < 0.5 and carDir then fx, fy, l = carDir.x, carDir.y, math.sqrt(carDir.x ^ 2 + carDir.y ^ 2) end
  if l < 1e-6 then return end
  fx, fy = fx / l, fy / l
  local rx, ry = fy, -fx   -- the sign's right, as the driver sees it
  local a = math.rad(rot)
  local dx, dy, dz = rx * math.sin(a), ry * math.sin(a), math.cos(a)   -- the way it points
  local cz = p.z + M.SIGN_HEIGHT
  local total = M.SIGN_BODY + M.SIGN_HEAD_LENGTH
  local function at(k) return vec3(p.x + dx * k, p.y + dy * k, cz + dz * k) end
  local y0 = -total / 2              -- the cube's back
  local y1 = y0 + M.SIGN_BODY        -- the cube's front, the pyramid's base
  local y2 = total / 2               -- the tip
  local c = M.SIGN_COLOUR
  local ok, err = pcall(function()
    local col = ColorF(c.r, c.g, c.b, c.a)
    local body = Point2F(M.SIGN_BODY, M.SIGN_BODY)
    dd:drawSquarePrism(at(y0), at(y1), body, body, col)
    dd:drawSquarePrism(at(y1), at(y2), Point2F(M.SIGN_HEAD_WIDTH, M.SIGN_HEAD_WIDTH), Point2F(0.01, 0.01), col)
  end)
  if not ok and not signFailed then
    signFailed = true
    if rawget(_G, 'log') then log('W', 'earthTimeTrial', 'Could not draw the which-way-next sign: ' .. tostring(err)) end
  end
end

-- The finish of a sprint: a chequered barrier (and, from afar, its column),
-- the barrier the same size as the start wall, on the session's finish line (session:finishLine:
-- on the edge of the finish cylinder nearest the car, square to it, frozen
-- once the car is close). Touching the line is the finish.
--
-- debugDrawer draws immediately and has no objects to parent, so the barrier
-- is done as a parent transform by hand: its chequer of boxes is laid out
-- once, in the barrier's own frame (across, up), and each frame only the
-- frame itself (its centre and across direction) is worked out; each box is
-- then a couple of multiply-adds.
M.FLAG_HEIGHT = 1.25      -- m (as the start wall)
M.FLAG_THICKNESS = 0.2    -- m
M.FLAG_ROWS = 2           -- boxes up; across, as near square as fits
M.FLAG_WHITE = { r = 1.0, g = 1.0, b = 1.0, a = 0.9 }
M.FLAG_BLACK = { r = 0.05, g = 0.05, b = 0.05, a = 0.9 }
M.FLAG_FAINT = 0.3        -- alpha factor when it's the checkpoint after next
-- The finish's column is drawn too, so the finish can be seen from far off,
-- fading out as the car closes in: whole beyond FINISH_FADE_START, gone
-- within FINISH_FADE_END (m from the cylinder's edge), leaving the barrier.
M.FINISH_FADE_START = 100
M.FINISH_FADE_END = 50

-- Alpha factor for the finish's column with the car at carPos.
function M.finishFade(finish, carPos)
  if not finish or not carPos then return 1 end
  local edge = checkpointDetector.horizontalDistance(finish.pos, carPos) - finish.width / 2
  local span = M.FINISH_FADE_START - M.FINISH_FADE_END
  if span <= 0 then return edge > M.FINISH_FADE_END and 1 or 0 end
  return math.max(0, math.min(1, (edge - M.FINISH_FADE_END) / span))
end

local flagCells = {}      -- laid-out boxes, by finish width: { across, up, w, h, black }

-- The chequer for a finish of this width, in the barrier's frame: `across`
-- from its centre (right +), `up` from its base, each box w wide, h tall.
function M.flagLayout(finishWidth)
  local key = string.format('%.2f', finishWidth)
  if flagCells[key] then return flagCells[key] end
  local width = finishWidth * checkpointDetector.WALL_WIDTH
  local h = M.FLAG_HEIGHT / M.FLAG_ROWS
  local cols = math.max(1, math.floor(width / h + 0.5))
  local w = width / cols
  local cells = {}
  for i = 1, cols do
    for j = 1, M.FLAG_ROWS do
      cells[#cells + 1] = { across = -width / 2 + (i - 0.5) * w, up = (j - 0.5) * h, w = w, h = h,
                            black = (i + j) % 2 == 0 }
    end
  end
  flagCells[key] = cells
  return cells
end

-- line: the finish line (session:finishLine; its radius is the finish
-- cylinder's); carPos: for the draw distance.
function M.drawFinishFlag(line, carPos, faint)
  local dd = rawget(_G, 'debugDrawer')
  if not dd or not line or not carPos then return end
  if checkpointDetector.horizontalDistance(line.center, carPos) > M.MAX_DRAW_DISTANCE then return end
  local f = { x = line.center.x, y = line.center.y, z = line.center.z - M.WALL_SINK,
              rx = line.dir.y, ry = -line.dir.x }                  -- across: the car's right
  local k = faint and M.FLAG_FAINT or 1
  pcall(function()
    local white = ColorF(M.FLAG_WHITE.r, M.FLAG_WHITE.g, M.FLAG_WHITE.b, M.FLAG_WHITE.a * k)
    local black = ColorF(M.FLAG_BLACK.r, M.FLAG_BLACK.g, M.FLAG_BLACK.b, M.FLAG_BLACK.a * k)
    for _, c in ipairs(M.flagLayout(line.radius * 2)) do
      local a0, a1 = c.across - c.w / 2, c.across + c.w / 2
      local z = f.z + c.up
      -- a box along the barrier: cross-section (height, thickness)
      local size = Point2F(c.h, M.FLAG_THICKNESS)
      dd:drawSquarePrism(v3(f.x + f.rx * a0, f.y + f.ry * a0, z), v3(f.x + f.rx * a1, f.y + f.ry * a1, z),
        size, size, c.black and black or white)
    end
  end)
end

-- Draw the next checkpoint and a faint one for the checkpoint after, and the
-- start wall: only from Start (the car is set down behind it then), white
-- until GO, then green until more than half the car is through it; red after
-- a false start until the car backs off it, is reset or Start is pressed
-- again. The start itself is hidden once Start is pressed. carDir: the car's
-- forward direction, for the which-way-next sign.
function M.drawSession(session, carPos, showAfter, carDir)
  if session.wallRed then
    M.drawWall(session:wallFrame(), 'wallFalseStart', carPos)
  elseif session.state == 'staged' then
    M.drawWall(session:wallFrame(), 'wall', carPos)
  elseif session.state == 'running' and not session.wallPassed then
    M.drawWall(session:wallFrame(), 'wallGo', carPos)
  end
  -- which way after the next checkpoint, once it's coming up: the start's
  -- before Start, the way out of it, until the car is in it (it would block
  -- the view); not during the countdown. On a circuit it's back at the
  -- start/finish each lap.
  if session.state == 'running' or (session.state == 'approach' and not session.inStart) then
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
      if session.route.type ~= 'circuit' and ci == n and ci ~= 1 then
        -- a sprint's finish: the chequered barrier, and its column fading
        -- out as the car gets close
        local finish = session:checkpointFrame(ci)
        M.drawFinishFlag(session:finishLine(carPos, carDir), carPos, k ~= 1)
        M.drawCheckpoint(finish, style, label, carPos, M.finishFade(finish, carPos))
      else
        M.drawCheckpoint(session:checkpointFrame(ci), style, label, carPos)
      end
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
