-- guard.lua -- the cart rules, watched live. dofile() it from a harness
-- (GUARD_IMG = the image, GUARD_MAP = its ld65 map); every violation is
-- printed once per (kind, pc, address page) as "GUARD kind pc addr", and
-- G.count() says how many there were.
--
--   store    any store into $4000-$BFFF: on the FujiNet cart it is a read,
--            and so a mailbox event or a bank switch
--   switch   a bank switch by code running in the cart: a read of
--            $BFD0-$BFDF, or of $BFE0-$BFFF with N mapped (the cart serves
--            $FF just after a switch). $BFC0-$BFCF switch nothing at 128K.
--   oldblk   game code reading the space the moved engine left in G
--            ($AEB3-$B9AD outside our segments)
--   ncore    with N mapped, a read of a byte where N differs from G by code
--            that is not ours: the DLIs, render prep or ANTIC would get
--            netcode bytes instead of the game's
--   stack    the stack below GUARD_SP (default $0140)
local G = {}
local A = dofile(os.getenv("BB_EMU") .. "/a52.lua")
local prog, cpu = A.prog, A.cpu
local st_pc, st_sp = cpu.state["CURPC"], cpu.state["SP"]
local CUR_BANK = 0x0243
local quiet = false
local seen, n = {}, 0
local splow = 0x1FF
local spmin = tonumber(os.getenv("GUARD_SP") or "0x140")

local img
do
  local f = assert(io.open(os.getenv("GUARD_IMG"), "rb"))
  img = f:read("a"); f:close()
end
local function nbyte(a) return img:byte(a - 0x4000 + 1) end
local function gbyte(a) return img:byte(3 * 0x8000 + a - 0x4000 + 1) end

-- our code: segment ranges from the map (run addresses), and the RAM stubs
local ours = {}
do
  local on = false
  for line in io.lines(os.getenv("GUARD_MAP")) do
    if line:match("^Segment list:") then on = true
    elseif on then
      local name, s, e = line:match("^(%S+)%s+(%x%x%x%x%x%x)%s+(%x%x%x%x%x%x)")
      if name then ours[#ours + 1] = { tonumber(s, 16), tonumber(e, 16), name }
      elseif #ours > 0 and line:match("^%s*$") then break end
    end
  end
end
local function is_ours(pc)
  if pc < 0x4000 then return true end            -- RAM: the stubs, nothing else runs there
  if pc >= 0xADB2 and pc <= 0xAEB2 then return true end  -- the triggers the moved engine calls back
  for _, r in ipairs(ours) do
    if pc >= r[1] and pc <= r[2] and r[3] ~= "RODATA" and r[3] ~= "UIDL" then return true end
  end
  return false
end
local diff = {}
for a = 0x4000, 0xBFFF do
  if nbyte(a) ~= gbyte(a) then diff[a] = true end
end

local function report(kind, pc, addr)
  local key = kind .. string.format("%04X%02X", pc, addr >> 8)
  if seen[key] then return end
  seen[key] = true
  n = n + 1
  print(string.format("GUARD %s pc=%04X addr=%04X frame=%d", kind, pc, addr, A.frame()))
end

_G.__gw = prog:install_write_tap(0x4000, 0xBFFF, "gw", function(off, data)
  report("store", st_pc.value, off)
end)
_G.__gr = prog:install_read_tap(0x4000, 0xBFFF, "gr", function(off)
  if quiet then return end
  local pc = st_pc.value
  quiet = true
  local bank = prog:read_u8(CUR_BANK)
  quiet = false
  if off >= 0xBFC0 then
    if pc >= 0x4000 and pc < 0xC000 and
       ((off >= 0xBFD0 and off < 0xBFE0) or (off >= 0xBFE0 and bank == 0)) then
      report("switch", pc, off)
    end
    return
  end
  if off == pc + 1 or off == pc + 2 then return end  -- its own bytes, or a dummy
  if bank == 0 then
    if diff[off] and not is_ours(pc) then report("ncore", pc, off) end
  else
    if off >= 0xAEB3 and off <= 0xB9AD and not is_ours(pc) and pc >= 0x4000 then
      report("oldblk", pc, off)
    end
  end
end)
_G.__gs = prog:install_write_tap(0x0100, 0x01FF, "gs", function(off)
  if off < splow then splow = off end
  if off < spmin then report("stack", st_pc.value, off) end
end)

function G.count() return n end
function G.splow() return splow end
return G
