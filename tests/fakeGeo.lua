-- A stand-in for the geo adapter: a flat frame round (lat0, lon0) with a
-- floating origin the tests can move, the way BeamNG.Earth's rebase does.
--
-- "World" coordinates are metres east/north/up of (lat0, lon0) and never
-- change. Game coordinates are world minus the current origin.

local geo = require('earthTimeTrial/geo')

local M = {}

function M.new(lat0, lon0)
  local flat = geo.flatFrame(lat0, lon0, 0)
  local f = {
    convOrigin = { x = 0, y = 0 },  -- origin toGame / toGeo use
    vehOrigin = { x = 0, y = 0 },   -- origin the vehicles are in
    epoch = 0,
    isReady = true,
    isRebasing = false,
    flat = flat,
  }

  function f.toGame(lat, lon, alt)
    local x, y, z = flat.toGame(lat, lon, alt)
    return { x = x - f.convOrigin.x, y = y - f.convOrigin.y, z = z }
  end
  function f.toGeo(p)
    return flat.toGeo(p.x + f.convOrigin.x, p.y + f.convOrigin.y, p.z)
  end
  -- the fake world's north is +y
  function f.headingToGame(lat, lon, alt, h)
    local r = math.rad(h or 0)
    return { x = math.sin(r), y = math.cos(r), z = 0 }
  end
  function f.originEpoch() return f.epoch end
  function f.ready() return f.isReady and not f.isRebasing end
  function f.rebasing() return f.isRebasing end

  -- route coordinates of a world point
  function f.geoAt(x, y, z)
    local lat, lon, alt = flat.toGeo(x, y, z or 0)
    return lat, lon, alt
  end
  -- game coordinates the car reports for a world point
  function f.carPos(wx, wy, wz)
    return { x = wx - f.vehOrigin.x, y = wy - f.vehOrigin.y, z = wz or 0 }
  end
  -- first frame of a rebase: vehicles move to the new frame, conversions don't yet
  function f.beginRebase(dx, dy)
    f.isRebasing = true
    f.vehOrigin = { x = f.vehOrigin.x + dx, y = f.vehOrigin.y + dy }
  end
  -- second frame: conversions catch up; caller then fires onRebased
  function f.endRebase()
    f.isRebasing = false
    f.convOrigin = { x = f.vehOrigin.x, y = f.vehOrigin.y }
    f.epoch = f.epoch + 1
  end

  return f
end

-- A route whose checkpoints sit at world points {x, y}.
function M.route(fake, points, opts)
  opts = opts or {}
  local checkpoints = {}
  for i, p in ipairs(points) do
    local lat, lon, alt = fake.geoAt(p[1], p[2], 0)
    checkpoints[i] = { lat = lat, lon = lon, alt = alt, width = opts.width or 8,
                       heading = opts.headings and opts.headings[i] or nil }
  end
  return {
    format = 1, id = 'test0001', name = 'Test', type = opts.type or 'sprint',
    laps = opts.laps or 1, checkpoints = checkpoints, cpType = opts.cpType,
  }
end

return M
