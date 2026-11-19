-- A tiny busted-style runner, so the specs run with plain LuaJIT (the game's
-- Lua) and no extra installs:
--
--   luajit tests/run.lua                 -- every tests/*_spec.lua
--   luajit tests/run.lua session         -- only specs whose name matches
--
-- The specs only use describe / it / before_each and the assert.* calls
-- below, so they also run under busted if you have it.

package.path = 'mod/lua/ge/extensions/?.lua;tests/?.lua;' .. package.path

local filter = arg[1]
local passed, failed = 0, 0
local failures = {}
local stack = {}
local beforeEach = {}

local function fmt(v)
  if type(v) == 'string' then return string.format('%q', v) end
  return tostring(v)
end

local A = {}
function A.equal(expected, actual, msg)
  if expected ~= actual then
    error((msg and msg .. ': ' or '') .. 'expected ' .. fmt(expected) .. ', got ' .. fmt(actual), 2)
  end
end
A.equals = A.equal
A.are = { equal = A.equal }
function A.near(expected, actual, tol, msg)
  if type(actual) ~= 'number' or math.abs(expected - actual) > tol then
    error((msg and msg .. ': ' or '') .. 'expected ' .. fmt(expected) .. ' +/- ' .. tol .. ', got ' .. fmt(actual), 2)
  end
end
function A.is_true(v, msg) if v ~= true then error((msg or 'expected true') .. ', got ' .. fmt(v), 2) end end
function A.is_false(v, msg) if v ~= false then error((msg or 'expected false') .. ', got ' .. fmt(v), 2) end end
function A.is_nil(v, msg) if v ~= nil then error((msg or 'expected nil') .. ', got ' .. fmt(v), 2) end end
function A.is_not_nil(v, msg) if v == nil then error(msg or 'expected a value, got nil', 2) end end
function A.truthy(v, msg) if not v then error((msg or 'expected truthy') .. ', got ' .. fmt(v), 2) end end
function A.falsy(v, msg) if v then error((msg or 'expected falsy') .. ', got ' .. fmt(v), 2) end end
setmetatable(A, { __call = function(_, v, msg, ...) if not v then error(msg or 'assertion failed', 2) end return v, msg, ... end })

_G.assert = A

function _G.describe(name, fn)
  stack[#stack + 1] = name
  local saved = #beforeEach
  fn()
  for i = #beforeEach, saved + 1, -1 do beforeEach[i] = nil end
  stack[#stack] = nil
end

function _G.before_each(fn) beforeEach[#beforeEach + 1] = fn end

function _G.it(name, fn)
  local full = table.concat(stack, ' > ') .. ' > ' .. name
  local ok, err = pcall(function()
    for _, b in ipairs(beforeEach) do b() end
    fn()
  end)
  if ok then
    passed = passed + 1
  else
    failed = failed + 1
    failures[#failures + 1] = full .. '\n    ' .. tostring(err)
  end
end

local specs = {}
local p = io.popen('ls tests/*_spec.lua 2>/dev/null || dir /b tests\\*_spec.lua')
for line in p:lines() do
  local path = line:find('tests') and line or ('tests/' .. line)
  if not filter or path:find(filter, 1, true) then specs[#specs + 1] = path end
end
p:close()
table.sort(specs)

for _, path in ipairs(specs) do
  local chunk, err = loadfile(path)
  if not chunk then
    failed = failed + 1
    failures[#failures + 1] = path .. '\n    ' .. err
  else
    stack = { path:match('([^/\\]+)_spec%.lua$') }
    local ok, rerr = pcall(chunk)
    if not ok then
      failed = failed + 1
      failures[#failures + 1] = path .. ' (load)\n    ' .. tostring(rerr)
    end
  end
end

for _, f in ipairs(failures) do print('FAIL ' .. f) end
print(string.format('%d passed, %d failed (%d spec files)', passed, failed, #specs))
os.exit(failed == 0 and 0 or 1)
