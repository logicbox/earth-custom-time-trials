-- renderer: draws checkpoints, every frame, as the game's own race markers
-- (raceMarkers.lua): a gate as its side columns, a simple checkpoint as its
-- cylinder marker, declared here each frame. Labels and a sprint's
-- chequered flag are drawn with the GE debugDrawer; redrawing each frame
-- means origin shifts and streaming never leave stale objects behind. The same
-- checkpoints are marked on the game's minimap (minimapMarks.lua), whatever
-- their distance.

local checkpointDetector = require('earthTimeTrial/checkpointDetector')
local raceMarkers = require('earthTimeTrial/raceMarkers')
local minimapMarks = require('earthTimeTrial/minimapMarks')

local M = {}

M.MAX_DRAW_DISTANCE = 2000 -- m; beyond this the HUD is enough
M.LABEL_HEIGHT = 6         -- m; at eye level, not at the top

local function v3(x, y, z) return vec3(x, y, z) end

-- A checkpoint as a race marker this frame (raceMarkers.lua), in the
-- marker's mode, and its label: a gate (a frame with a gate
-- direction) as its side columns, any other as a cylinder. key: unique to
-- the checkpoint. Within MAX_DRAW_DISTANCE of the car.
function M.drawMarker(frame, key, mode, label, carPos)
  if not frame then return end
  if carPos and checkpointDetector.horizontalDistance(frame.pos, carPos) > M.MAX_DRAW_DISTANCE then return end
  local p = frame.pos
  local base = (frame.needsAlt and carPos) and carPos.z or p.z
  raceMarkers.want(key, { x = p.x, y = p.y, z = base }, frame.width, frame.gate, mode,
    frame.gate and raceMarkers.COLUMNS or raceMarkers.CYLINDER)
  local dd = rawget(_G, 'debugDrawer')
  if label and dd then
    pcall(function()
      dd:drawTextAdvanced(v3(p.x, p.y, base + M.LABEL_HEIGHT), String(label),
        ColorF(1, 1, 1, 1), true, false, ColorI(0, 0, 0, 160))
    end)
  end
end

-- The finish of a sprint: its marker, with a chequered flag inside it,
-- FLAG_HEIGHT m up, turned to face the car.
--
-- debugDrawer draws immediately and has no objects to parent, so the flag is
-- done as a parent transform by hand: its chequer of boxes is laid out once,
-- in the flag's own frame (across, up from its centre), and each frame only
-- the frame itself (its centre and across direction) is worked out; each box
-- is then a couple of multiply-adds.
M.FLAG_HEIGHT = 2.3       -- m above the finish's altitude, the flag's centre
M.FLAG_COLS = 8           -- boxes across
M.FLAG_ROWS = 6           -- boxes up
M.FLAG_CELL = 0.5         -- m, each box's side: 4 x 3 m
M.FLAG_THICKNESS = 0.1    -- m
M.FLAG_WHITE = { r = 1.0, g = 1.0, b = 1.0, a = 0.9 }
M.FLAG_BLACK = { r = 0.05, g = 0.05, b = 0.05, a = 0.9 }
M.FLAG_FAINT = 0.3        -- alpha factor when it's the checkpoint after next

local flagCells   -- the laid-out boxes: { across, up, black }, from the flag's centre

-- The chequer in the flag's frame: `across` (right +) and `up` from its
-- centre, each box FLAG_CELL square; the top left box is black.
function M.flagLayout()
  if flagCells then return flagCells end
  local s = M.FLAG_CELL
  local w, h = M.FLAG_COLS * s, M.FLAG_ROWS * s
  flagCells = {}
  for i = 1, M.FLAG_COLS do
    for j = 1, M.FLAG_ROWS do
      flagCells[#flagCells + 1] = { across = -w / 2 + (i - 0.5) * s, up = h / 2 - (j - 0.5) * s,
                                    black = (i + j) % 2 == 0 }
    end
  end
  return flagCells
end

-- The flag's frame: its centre FLAG_HEIGHT up in the middle of the finish,
-- across the line of sight from the car (right on top of it, square to the
-- car's own direction). nil without a direction. lift: m higher (the finish
-- ramp's height, over it).
function M.flagFrame(finish, carPos, carDir, lift)
  local p = finish.pos
  lift = lift or 0
  -- a gate's flag hangs along the gate, between its columns
  if finish.gate then
    local z = ((finish.needsAlt and carPos) and carPos.z or p.z) + M.FLAG_HEIGHT + lift
    return { x = p.x, y = p.y, z = z, rx = finish.gate.y, ry = -finish.gate.x }
  end
  local fx, fy = p.x - carPos.x, p.y - carPos.y
  local l = math.sqrt(fx * fx + fy * fy)
  if l < 0.5 and carDir then fx, fy, l = carDir.x, carDir.y, math.sqrt(carDir.x ^ 2 + carDir.y ^ 2) end
  if l < 1e-6 then return nil end
  fx, fy = fx / l, fy / l
  return { x = p.x, y = p.y, z = p.z + M.FLAG_HEIGHT + lift, rx = fy, ry = -fx }   -- across: the driver's right
end

function M.drawFinishFlag(finish, carPos, carDir, faint, lift)
  local dd = rawget(_G, 'debugDrawer')
  if not dd or not finish or not carPos then return end
  if checkpointDetector.horizontalDistance(finish.pos, carPos) > M.MAX_DRAW_DISTANCE then return end
  local f = M.flagFrame(finish, carPos, carDir, lift)
  if not f then return end
  local k = faint and M.FLAG_FAINT or 1
  local half = M.FLAG_CELL / 2
  pcall(function()
    local white = ColorF(M.FLAG_WHITE.r, M.FLAG_WHITE.g, M.FLAG_WHITE.b, M.FLAG_WHITE.a * k)
    local black = ColorF(M.FLAG_BLACK.r, M.FLAG_BLACK.g, M.FLAG_BLACK.b, M.FLAG_BLACK.a * k)
    -- a box along the flag: cross-section (height, thickness)
    local size = Point2F(M.FLAG_CELL, M.FLAG_THICKNESS)
    for _, c in ipairs(M.flagLayout()) do
      local a0, a1 = c.across - half, c.across + half
      local z = f.z + c.up
      dd:drawSquarePrism(v3(f.x + f.rx * a0, f.y + f.ry * a0, z), v3(f.x + f.rx * a1, f.y + f.ry * a1, z),
        size, size, c.black and black or white)
    end
  end)
end

-- Draw the next checkpoint and a faint one for the checkpoint after (the
-- start itself is hidden once Start is pressed). carDir: the car's forward
-- direction, for the finish flag.
-- opts (all optional): noLabels, draw the checkpoints without their labels
-- (the showLabels setting); flagLift, m to raise a sprint's finish flag by
-- (the finish ramp).
function M.drawSession(session, carPos, showAfter, carDir, opts)
  opts = opts or {}
  local noLabels = opts.noLabels
  local n = #session.route.checkpoints
  -- the route's page (approach): every checkpoint in range, so the course
  -- can be seen before Start, labelled as in a run (n/N, FINISH) unless
  -- labels are off, a sprint's finish with its flag
  if session.state == 'approach' then
    for ci = 1, n do
      local frame = session:checkpointFrame(ci)
      local isFinish = session.route.type ~= 'circuit' and ci == n and ci ~= 1
      local label
      if not noLabels then
        if ci == 1 then label = 'START'
        elseif isFinish then label = 'FINISH'
        else label = string.format('%d/%d', ci - 1, session.route.type == 'circuit' and n or n - 1) end
      end
      -- markers: the start green, a sprint's finish blue, the rest dark (the
      -- course ahead); on the minimap the start to go for (an edge arrow
      -- while off the map), the rest paler
      M.drawMarker(frame, 'cp' .. ci, ci == 1 and 'start' or (isFinish and 'final' or 'next'), label, carPos)
      minimapMarks.add(frame, ci == 1 and 'start' or (isFinish and 'final' or 'after'), ci ~= 1, ci == 1)
      if isFinish then M.drawFinishFlag(frame, carPos, carDir, true) end
    end
    return
  end
  local idx = session:upcoming(2)
  for k, ci in ipairs(idx) do
    if k == 1 or showAfter then
      local label
      if k == 1 then
        if ci == 1 and session.state ~= 'running' then label = 'START'
        elseif session.route.type ~= 'circuit' and session.step == #session.seq then label = 'FINISH'
        elseif ci == 1 then label = string.format('LAP %d', session:lap() + 1)
        -- matches the HUD: a circuit's lap has one more sector than it has
        -- checkpoints after the start (the run back to the line)
        else label = string.format('%d/%d', ci - 1, session.route.type == 'circuit' and n or n - 1) end
      end
      if noLabels then label = nil end
      local isFinish = session.route.type ~= 'circuit' and ci == n and ci ~= 1
      local frame = session:checkpointFrame(ci)
      -- markers: the one to go for red (a sprint's finish blue, a circuit's
      -- line green), the one after it dark
      local mode
      if isFinish then mode = 'final'
      elseif ci == 1 then mode = (k == 1) and ((session.state == 'running') and 'lap' or 'start') or 'next'
      else mode = (k == 1) and 'default' or 'next' end
      M.drawMarker(frame, 'cp' .. ci, mode, label, carPos)
      -- on the minimap: the one to go for in its colour, with an edge
      -- arrow while off the map; the one after grey, with its own arrow (it's
      -- often off the map: without one it wouldn't show at all)
      local colour = ({ default = 'next', final = 'final', lap = 'start', start = 'start' })[mode] or 'after'
      minimapMarks.add(frame, colour, false, true)
      if isFinish then
        -- a sprint's finish: a chequered flag in it
        M.drawFinishFlag(frame, carPos, carDir, k ~= 1, opts.flagLift)
      end
    end
  end
end

-- The way through a checkpoint while making a route (a gate's, or the
-- start's heading): a flat arrow ARROW_LIFT m above its base, ARROW_LENGTH
-- of its width long, centred on it, as the barriers' debugging arrows. frame.arrow:
-- the way through (a unit vector, game x/y); none without one.
M.ARROW_LIFT = 1          -- m above the checkpoint's base
M.ARROW_LENGTH = 0.5      -- of the checkpoint's width: its length
M.ARROW_HEAD = 0.3        -- of its length: the head's length back from the tip...
M.ARROW_SPREAD = 0.2      -- ...and how far each side of the shaft it reaches
M.ARROW_COLOUR = { r = 1, g = 0.9, b = 0, a = 1 }   -- yellow, as the barriers' debugging arrows

function M.drawArrow(frame, carPos)
  local d = frame and frame.arrow
  local dd = rawget(_G, 'debugDrawer')
  if not (d and dd) then return end
  local p = frame.pos
  if carPos and checkpointDetector.horizontalDistance(p, carPos) > M.MAX_DRAW_DISTANCE then return end
  local base = (frame.needsAlt and carPos) and carPos.z or p.z
  local z = base + M.ARROW_LIFT
  local len = (frame.width or checkpointDetector.DEFAULT_WIDTH) * M.ARROW_LENGTH
  local half, back, side = len / 2, len * (0.5 - M.ARROW_HEAD), len * M.ARROW_SPREAD
  local tx, ty = p.x + d.x * half, p.y + d.y * half
  local c = M.ARROW_COLOUR
  pcall(function()
    local col = ColorF(c.r, c.g, c.b, c.a)
    local tip = v3(tx, ty, z)
    dd:drawLine(v3(p.x - d.x * half, p.y - d.y * half, z), tip, col)
    dd:drawLine(tip, v3(p.x + d.x * back + d.y * side, p.y + d.y * back - d.x * side, z), col)
    dd:drawLine(tip, v3(p.x + d.x * back - d.y * side, p.y + d.y * back + d.x * side, z), col)
  end)
end

-- Checkpoints placed so far while making a route. frames: list of game-space
-- frames. carDir: the car's forward direction;
-- circuit: the route is ticked as a circuit. preview: a frame (start: it's
-- the start) for where a checkpoint being edited would move to, drawn as a
-- temporary one, unlabelled. Each with an arrow (a frame's arrow: the way
-- through) has it drawn (drawArrow).
function M.drawRecorder(frames, carPos, carDir, circuit, preview)
  if preview then
    M.drawMarker(preview, 'preview', preview.start and 'start' or 'default', nil, carPos)
    M.drawArrow(preview, carPos)
  end
  for i, f in ipairs(frames) do
    local label = i == 1 and 'START' or tostring(i - 1)
    -- markers: the start green, a sprint's finish blue, the rest red
    local mode = i == 1 and 'start' or ((not circuit and i == #frames) and 'final' or 'default')
    M.drawMarker(f, 'cp' .. i, mode, label, carPos)
    M.drawArrow(f, carPos)
    minimapMarks.add(f, ({ start = 'start', final = 'final' })[mode] or 'next')
  end
end

return M
