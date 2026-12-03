-- minimapMarks: the checkpoints on the game's minimap (BeamNG 0.40's, which
-- BeamNG.Earth uses), as its own races mark theirs: a gate as a short line
-- between its columns, a cylinder as a dot, and for the one to go for an
-- arrow on the minimap's edge pointing at it while it's off the map.
--
-- The minimap draws itself and calls the onDrawOnMinimap hook every frame;
-- what to draw is collected each of our frames (beginFrame, then add while
-- the renderer draws) and drawn from there (draw, from the hook), so a frame
-- that marks nothing leaves nothing on the map. Drawing goes through the
-- minimap's own helpers (ui_apps_minimap_utils: simpleLine / simpleCircle,
-- and their WithEdgePointer forms) and colours (the game's color(r, g, b, a),
-- 0..255); without them (no minimap loaded) nothing happens.

local M = {}

-- The colours, 0..255, as the race markers' and the columns' (renderer.lua).
M.COLOURS = {
  start = { 102, 255, 51 },    -- green: the start, a circuit's line
  next = { 255, 18, 0 },       -- red: the gate to go for
  after = { 150, 150, 150 },   -- grey: the one after, as its marker (a lighter grey: near black is lost on the map)
  final = { 26, 77, 255 },     -- blue: a sprint's finish
  column = { 51, 230, 77 },    -- green: a cylinder to go for (its column's colour)
  recorded = { 77, 179, 255 }, -- blue: a cylinder while making a route (its column's colour)
}
M.ALPHA = 255
M.FAINT_ALPHA = 140            -- the one after, and the rest of a route being looked at
M.OUTLINE = { 255, 255, 255 }
M.DOT_RADIUS = 6               -- px, the minimap's own default
M.SMALL_RADIUS = 4             -- px, the faint ones

local items = {}
local failed = false

local function warn(err)
  if failed then return end
  failed = true
  local log = rawget(_G, 'log')
  if log then pcall(log, 'W', 'earthTimeTrial', 'Minimap marks: ' .. tostring(err)) end
end

function M.beginFrame() items = {} end

-- A mark this frame. frame: a checkpoint's game-space frame ({pos, width,
-- gate}); colour: a key of COLOURS; faint: the paler, smaller kind;
-- pointer: an edge arrow while it's off the map. A gate (frame.gate) is a
-- line across its heading, width long; anything else a dot.
function M.add(frame, colour, faint, pointer)
  if not frame or not frame.pos then return end
  local p = frame.pos
  local item = { colour = M.COLOURS[colour] or M.COLOURS.next, faint = faint, pointer = pointer }
  if frame.gate then
    local r = (frame.width or 0) / 2
    local sx, sy = frame.gate.y, -frame.gate.x   -- along the gate
    item.a = { x = p.x - sx * r, y = p.y - sy * r, z = p.z }
    item.b = { x = p.x + sx * r, y = p.y + sy * r, z = p.z }
  else
    item.pos = { x = p.x, y = p.y, z = p.z }
  end
  items[#items + 1] = item
end

-- What's marked this frame (tests).
function M.items() return items end

-- Draw the marks: from the onDrawOnMinimap hook, the last added first, so
-- the first (the one to go for) is drawn over the rest, its edge arrow over
-- the one after's. utils and colourFn: the minimap's helpers and the game's
-- color(), or nil for the game's own.
function M.draw(utils, colourFn)
  utils = utils or rawget(_G, 'ui_apps_minimap_utils')
  colourFn = colourFn or rawget(_G, 'color')
  local vec = rawget(_G, 'vec3')
  if not utils or not colourFn or not vec or #items == 0 then return end
  local ok, err = pcall(function()
    local outline = colourFn(M.OUTLINE[1], M.OUTLINE[2], M.OUTLINE[3], M.ALPHA)
    for i = #items, 1, -1 do
      local it = items[i]
      local c = it.colour
      local a = it.faint and M.FAINT_ALPHA or M.ALPHA
      local fill = colourFn(c[1], c[2], c[3], a)
      local edge = colourFn(M.OUTLINE[1], M.OUTLINE[2], M.OUTLINE[3], a)
      if it.a then
        local p1, p2 = vec(it.a.x, it.a.y, it.a.z), vec(it.b.x, it.b.y, it.b.z)
        if it.pointer then utils.simpleLineWithEdgePointer(p1, p2, fill, outline)
        else utils.simpleLine(p1, p2, fill, edge) end
      else
        local p = vec(it.pos.x, it.pos.y, it.pos.z)
        local r = it.faint and M.SMALL_RADIUS or M.DOT_RADIUS
        if it.pointer then utils.simpleCircleWithEdgePointer(p, fill, outline, r)
        else utils.simpleCircle(p, fill, edge, r) end
      end
    end
  end)
  if not ok then warn(err) end
end

return M
