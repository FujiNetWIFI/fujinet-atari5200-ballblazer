-- det.lua -- the determinism gate's recorder. TRACE builds write each tick's
-- whole-state checksum into STAT (TRACE_LO/HI, then its tick, high byte
-- last); this logs one line per tick, "T tick crc", and at DET_TICKS the
-- states the run went through (a run that never left a menu agrees with
-- anything: look where it went).
local A = dofile(os.getenv("BB_EMU") .. "/a52.lua")
local STAT = 0x021C
local want = tonumber(os.getenv("DET_TICKS") or "12000")
local n, states, seen = 0, {}, {}
local last = -1
_G.__dt = A.prog:install_write_tap(STAT + 0x1F, STAT + 0x1F, "trace", function(off, data)
  local tick = A.rd(STAT + 0x1E) | (data << 8)
  local crc = A.rd(STAT + 0x1C) | (A.rd(STAT + 0x1D) << 8)
  print(string.format("T %d %04X", tick, crc))
  n = n + 1
end)
A.every_frame(function()
  local a1 = A.rd(0xA1)
  if a1 ~= last then
    last = a1
    if not seen[a1] then seen[a1] = true; states[#states + 1] = string.format("%02X", a1) end
  end
  if n > want then
    print(string.format("END A1=%02X states %s score %d-%d paused %02X", a1,
      table.concat(states, ","), A.rd(0x23DC), A.rd(0x33DC), A.rd(0xB9)))
    A.snap()
    A.exit()
  end
end)
