-- cartlag.lua -- the real cart's slow bank switch, modelled (from
-- fujinet-fujibarrage/tools/a52sim, after M.U.L.E.'s). On firmware before
-- fujinet-firmware #2563 the cart rebuilds its page table after a Super Cart
-- switch (about a microsecond) and serves nothing meanwhile: a cart read in
-- the next cycle or two gets the byte it drove last. MAME switches at once;
-- these taps do what the cart did. CARTLAG (default 2) bus cycles; ANTIC's
-- DMA counts too. L.lagged() says how many CPU reads came back stale --
-- anything but 0 would break on such a cart; L.antic() how many of ANTIC's
-- did (a charset byte wrong for one scanline of one frame: cosmetic). A
-- stale read while the CPU runs from RAM is ANTIC's: the CPU is reading RAM.
local L = {}
local A = dofile(os.getenv("BB_EMU") .. "/a52.lua")
local mem = A.prog
local cartlag = tonumber(os.getenv("CARTLAG") or "2")
local bank, owed, held, lagged, antic = 3, 0, 0xFF, 0, 0
local st_pc = A.cpu.state["CURPC"]
local seen = {}
local function switch(off)
  local o, nb = off - 0x4000, 3
  if (o & 0x20) == 0 then
    if (o & 0x10) ~= 0 then nb = (bank & 0x0C) | ((o & 0x0C) >> 2)
    else nb = (bank & 0x03) | (o & 0x0C) end
    nb = nb & 3
  end
  if nb ~= bank then bank = nb; owed = cartlag end
end
if cartlag > 0 then
  _G.__lagtaps = {
    mem:install_read_tap(0x0000, 0xFFFF, "cartlag", function(off, data)
      if owed > 0 then
        owed = owed - 1
        if off >= 0x4000 and off < 0xC000 then
          local pc = st_pc.value
          if pc < 0x4000 then antic = antic + 1 else lagged = lagged + 1 end
          local k = string.format("%04X:%04X", pc, off & 0xFFF0)
          if not seen[k] and lagged + antic <= 400 then
            seen[k] = true
            print(string.format("CARTLAG stale read addr=%04X pc=%04X frame=%d", off, pc, A.frame()))
          end
          return held
        end
        return
      end
      if off >= 0x4000 and off < 0xC000 then
        held = data
        if off >= 0xBFC0 then switch(off) end
      end
    end),
    mem:install_write_tap(0x0000, 0xFFFF, "cartlagw", function(off, data)
      if owed > 0 then owed = owed - 1
      elseif off >= 0xBFC0 and off < 0xC000 then switch(off) end
    end) }
end
function L.lagged() return lagged end
function L.antic() return antic end
function L.bank() return bank end
return L
