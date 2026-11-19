-- renderer: draws gates with the GE debugDrawer, every frame. Redrawing each
-- frame means origin shifts and streaming never leave stale objects behind.
--
-- TODO(check in game): check these debugDrawer calls and colours in 0.40.x and how
-- they look at night and in fog.

local gateDetector = require('earthTimeTrial/gateDetector')

local M = {}

M.MAX_DRAW_DISTANCE = 2000 -- m; beyond this the HUD is enough
M.POST_HEIGHT = 4
M.POST_RADIUS = 0.25
M.BANNER_HEIGHT = 0.8

local STYLES = {
  next     = { r = 1.0, g = 0.75, b = 0.1, a = 0.9 },
  after    = { r = 1.0, g = 1.0, b = 1.0, a = 0.25 },
  start    = { r = 0.2, g = 0.9, b = 0.3, a = 0.9 },
  recorded = { r = 0.3, g = 0.7, b = 1.0, a = 0.6 },
}

local function v3(p, dz) return vec3(p.x, p.y, p.z + (dz or 0)) end

-- gate: a game-space frame from session:gateFrame. style: a key of STYLES.
function M.drawGate(gate, style, label, carPos)
  local dd = rawget(_G, 'debugDrawer')
  if not dd or not gate then return end
  if carPos and gateDetector.horizontalDistance(gate.pos, carPos) > M.MAX_DRAW_DISTANCE then return end
  local c = STYLES[style] or STYLES.next
  local col = ColorF(c.r, c.g, c.b, c.a)
  local left, right = gateDetector.posts(gate)
  dd:drawCylinder(v3(left), v3(left, M.POST_HEIGHT), M.POST_RADIUS, col)
  dd:drawCylinder(v3(right), v3(right, M.POST_HEIGHT), M.POST_RADIUS, col)
  if style ~= 'after' then
    local top = M.POST_HEIGHT
    local bh = M.BANNER_HEIGHT
    dd:drawSquarePrism(v3(left, top - bh / 2), v3(right, top - bh / 2),
      Point2F(bh, 0.05), Point2F(bh, 0.05), ColorF(c.r, c.g, c.b, c.a * 0.6))
  end
  if label then
    dd:drawTextAdvanced(v3(gate.pos, M.POST_HEIGHT + 0.8), String(label),
      ColorF(1, 1, 1, 1), true, false, ColorI(0, 0, 0, 160))
  end
end

-- Draw the next gate and the faint outline of the one after.
function M.drawSession(session, carPos, showAfter)
  local idx = session:upcoming(2)
  local n = #session.route.gates
  for k, gi in ipairs(idx) do
    if k == 1 or showAfter then
      local style = (k == 1) and ((gi == 1 and session.state ~= 'running') and 'start' or 'next') or 'after'
      local label
      if k == 1 then
        if gi == 1 and session.state ~= 'running' then label = 'START'
        elseif session.step == #session.seq then label = 'FINISH'
        elseif gi == 1 then label = string.format('LAP %d', session:lap() + 1)
        else label = string.format('%d / %d', gi - 1, n - 1) end
      end
      M.drawGate(session:gateFrame(gi), style, label, carPos)
    end
  end
end

-- Gates placed so far while making a route. frames: list of game-space frames.
function M.drawRecorder(frames, carPos)
  for i, f in ipairs(frames) do
    M.drawGate(f, i == 1 and 'start' or 'recorded', i == 1 and 'START' or tostring(i - 1), carPos)
  end
end

return M
