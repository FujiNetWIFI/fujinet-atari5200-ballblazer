-- a52.lua -- shared helpers for the Ballblazer harnesses.
--   local A = dofile(os.getenv("BB_EMU") .. "/a52.lua")
-- Inputs follow MAME's a5200 ports: sticks on analog_0..3 (P1 X/Y, P2 X/Y),
-- bottom/top buttons on djoy_b, and ONE shared keypad (MAME does not model
-- the per-controller CONSOL select).
local A = {}

A.cpu = manager.machine.devices[":maincpu"]
A.prog = A.cpu.spaces["program"]

function A.rd(a) return A.prog:read_u8(a) end
function A.wr(a, v) A.prog:write_u8(a, v) end
function A.pc() return A.cpu.state["PC"].value end
function A.now() return manager.machine.time:as_double() end
function A.frame() return manager.machine.screens[":screen"]:frame_number() end

local KEYS = {
  ["#"] = { ":keypad.0", "[#]" }, ["*"] = { ":keypad.0", "[*]" }, ["0"] = { ":keypad.0", "[0]" },
  reset = { ":keypad.1", "Reset" }, ["9"] = { ":keypad.1", "[9]" },
  ["8"] = { ":keypad.1", "[8]" }, ["7"] = { ":keypad.1", "[7]" },
  pause = { ":keypad.2", "Pause" }, ["6"] = { ":keypad.2", "[6]" },
  ["5"] = { ":keypad.2", "[5]" }, ["4"] = { ":keypad.2", "[4]" },
  start = { ":keypad.3", "Start" }, ["3"] = { ":keypad.3", "[3]" },
  ["2"] = { ":keypad.3", "[2]" }, ["1"] = { ":keypad.3", "[1]" },
}
A.KEYNAMES = { "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "*", "#", "start", "pause", "reset" }

local function field(port, name)
  return manager.machine.ioport.ports[port].fields[name]
end

-- key(name, down)
function A.key(name, down)
  local k = KEYS[name]
  if not k then error("a52.lua: unknown key " .. tostring(name)) end
  field(k[1], k[2]):set_value(down and 1 or 0)
end

-- fire(player 1|2, down), top(player, down)
function A.fire(p, down) field(":djoy_b", "P" .. p .. " Button 1"):set_value(down and 1 or 0) end
function A.top(p, down) field(":djoy_b", "P" .. p .. " Button 2"):set_value(down and 1 or 0) end

-- stick(player, x, y): 0..$E4, nil = centre
local function only_field(port)
  for _, f in pairs(manager.machine.ioport.ports[port].fields) do return f end
end
function A.stick(p, x, y)
  local fx = only_field(":analog_" .. (2 * (p - 1)))
  local fy = only_field(":analog_" .. (2 * (p - 1) + 1))
  if x then fx:set_value(x) else fx:clear_value() end
  if y then fy:set_value(y) else fy:clear_value() end
end

-- Notifier tokens are garbage-collected unless kept (DG 3.8).
_G.__a52_subs = _G.__a52_subs or {}
function A.every_frame(fn)
  _G.__a52_subs[#_G.__a52_subs + 1] = emu.add_machine_frame_notifier(fn)
end

-- A tiny LCG for reproducible fuzz.
function A.rng(seed)
  local s = seed & 0xFFFFFFFF
  return function(n)
    s = (s * 1103515245 + 12345) & 0x7FFFFFFF
    return (s >> 8) % n
  end
end

function A.snap() manager.machine.screens[":screen"]:snapshot() end

-- The game's mode-2 text rows are ANTIC internal codes; $80+ is inverse.
function A.ascii(c)
  c = c & 0x7F
  if c < 0x40 then return c + 0x20 end
  if c < 0x60 then return 0x20 end
  return c
end

function A.text(base, n)
  local s = {}
  for i = 0, n - 1 do s[#s + 1] = string.char(A.ascii(A.rd(base + i))) end
  return (table.concat(s):gsub("%s+$", ""))
end

function A.exit() manager.machine:exit() end

return A
