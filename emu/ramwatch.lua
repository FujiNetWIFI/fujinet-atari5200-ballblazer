-- ramwatch.lua -- who writes our RAM (RT $098A-$0AFF, the tails), by PC.
local A = dofile(os.getenv("BB_EMU") .. "/a52.lua")
local cpu = A.cpu
local st_pc = cpu.state["CURPC"]
local seen = {}
local function tap(lo, hi, name)
  _G["__rw" .. name] = A.prog:install_write_tap(lo, hi, name, function(off, data)
    local pc = st_pc.value
    if pc >= 0x4000 and pc < 0xC000 then
      local k = string.format("%04X>%04X", pc, off & 0xFFF0)
      if not seen[k] then seen[k] = true
        print(string.format("W pc=%04X addr=%04X frame=%d A1=%02X", pc, off, A.frame(), A.rd(0xA1)))
      end
    end
  end)
end
tap(0x098A, 0x0AFF, "rt")
tap(0x1AC6, 0x1AFF, "ta")
tap(0x1BC6, 0x1BFF, "tb")
local f = 0
A.every_frame(function()
  f = f + 1
  if f == 850 then A.key("*", true) end
  if f == 856 then A.key("*", false) end
  if f == 950 then A.key("#", true) end
  if f == 956 then A.key("#", false) end
  if f == 1300 then A.exit() end
end)
