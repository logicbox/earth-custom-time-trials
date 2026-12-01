-- raceMarkers: checkpoints drawn with the game's own race markers
-- (scenario/race_marker), the ones its built-in races use. A gate (cpType 2)
-- is its side column marker: a column either side of the gate. A simple
-- checkpoint, in a run, is its cylinder marker: one cylinder the size of the
-- checkpoint, with a ring at its foot.
--
-- Unlike the debugDrawer columns, markers are objects in the world, made
-- once and kept. So drawing is declared each frame: beginFrame(), then
-- want(key, ...) for every checkpoint to show this frame, then
-- endFrame(dt, dtSim), which makes the markers newly wanted, moves or
-- recolours the ones that changed, remakes one whose kind changed, removes
-- the ones no longer wanted and lets every marker update (its fade, and the
-- columns' turn towards the camera). A frame with nothing wanted leaves none
-- behind, and clear() removes them all (the extension unloading, the level
-- ending).
--
-- Positions are game coordinates: a rebase changes a checkpoint's position,
-- so its marker is simply moved there on the next frame.
--
-- Modes (the marker's own): 'start' green, 'default' red (the one to go
-- for), 'next' dark (the one after), 'final' blue (a sprint's finish), 'lap'
-- green (a circuit's line). The game objects come from a factory, so tests
-- can stand in for them.

local M = {}

M.COLUMNS = 'sideColumnMarker'   -- a gate
M.CYLINDER = 'cylinderMarker'    -- a simple checkpoint
M.MOVE_EPS = 0.01   -- m: a marker that moved less than this isn't set again

local function gameFactory(kind)
  local ok, rm = pcall(require, 'scenario/race_marker')
  if not ok or type(rm) ~= 'table' or not rm.createRaceMarker then return nil end
  local okM, marker = pcall(rm.createRaceMarker, true, kind)
  if okM then return marker end
end

local factory = gameFactory
local markers = {}   -- key -> { marker, kind, pos, radius, nx, ny, mode }
local wanted = {}    -- key -> { kind, pos, radius, nx, ny, mode }, this frame
local failed = false -- the first error making or updating one is logged, once

local function warn(what, err)
  if failed then return end
  failed = true
  local log = rawget(_G, 'log')
  if log then pcall(log, 'W', 'earthTimeTrial', 'Race markers: ' .. what .. ': ' .. tostring(err)) end
end

-- f(kind) makes a marker of that kind (tests); nil for the game's own.
function M.setFactory(f) factory = f or gameFactory end

function M.beginFrame() wanted = {} end

-- Show a checkpoint this frame. key: any string unique to it; pos: {x, y, z}
-- (its centre on the road); width: m across (between a gate's columns, a
-- cylinder's diameter); dir: {x, y} unit direction of a gate's heading (the
-- columns stand across it), or nil (columns turn to the camera; a cylinder
-- has none); mode: see the top; kind: COLUMNS (the default) or CYLINDER.
function M.want(key, pos, width, dir, mode, kind)
  wanted[key] = { kind = kind or M.COLUMNS, pos = { x = pos.x, y = pos.y, z = pos.z }, radius = width / 2,
                  nx = dir and dir.x, ny = dir and dir.y, mode = mode }
end

local function vec(x, y, z)
  local v = rawget(_G, 'vec3')
  if v then return v(x, y, z) end
  return { x = x, y = y, z = z }
end

local function place(m, w)
  local wp = { pos = vec(w.pos.x, w.pos.y, w.pos.z), radius = w.radius }
  if w.nx then wp.normal = vec(w.nx, w.ny, 0) end
  m:setToCheckpoint(wp)
end

local function moved(a, b)
  return math.abs(a.pos.x - b.pos.x) > M.MOVE_EPS or math.abs(a.pos.y - b.pos.y) > M.MOVE_EPS
      or math.abs(a.pos.z - b.pos.z) > M.MOVE_EPS or a.radius ~= b.radius or a.nx ~= b.nx or a.ny ~= b.ny
end

local function remove(key)
  local e = markers[key]
  markers[key] = nil
  if e and e.marker then
    local ok, err = pcall(function() e.marker:clearMarkers() end)
    if not ok then warn('removing one', err) end
  end
end

local function keep(e, w)
  e.kind, e.pos, e.radius, e.nx, e.ny, e.mode = w.kind, w.pos, w.radius, w.nx, w.ny, w.mode
end

function M.endFrame(dt, dtSim)
  for key, e in pairs(markers) do
    local w = wanted[key]
    if not w or w.kind ~= e.kind then remove(key) end
  end
  for key, w in pairs(wanted) do
    local e = markers[key]
    if not e then
      local marker = factory and factory(w.kind)
      if marker then
        e = { marker = marker }
        markers[key] = e
        local ok, err = pcall(function()
          place(marker, w)
          marker:setMode(w.mode)
        end)
        if not ok then warn('making one', err) end
        keep(e, w)
      end
    else
      local ok, err = pcall(function()
        if moved(e, w) then place(e.marker, w) end
        if e.mode ~= w.mode then e.marker:setMode(w.mode) end
      end)
      if not ok then warn('moving one', err) end
      keep(e, w)
    end
  end
  for _, e in pairs(markers) do
    local ok, err = pcall(function() e.marker:update(dt or 0, dtSim or 0) end)
    if not ok then warn('updating one', err) end
  end
end

-- Remove every marker (the extension unloading, the level ending).
function M.clear()
  for key in pairs(markers) do remove(key) end
  wanted = {}
end

-- How many markers there are now, and how many of a kind (tests).
function M.count(kind)
  local n = 0
  for _, e in pairs(markers) do
    if not kind or e.kind == kind then n = n + 1 end
  end
  return n
end

return M
