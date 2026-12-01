-- engrec.lua -- record calls of the moved sound engine for
-- tools/engine_equiv.py: RAM going in, every store and POKEY write the
-- engine itself makes (its own code and the RANDOM stand-in, not a DLI that
-- lands meanwhile), and the random values it draws. Every ENGREC_EVERY-th
-- call of the per-frame entry, every call of sound init. Binary records to
-- ENGREC_OUT:
--   'C' kind(1) ram[16384]  then  'W' addr(2) val(1) ... 'R' val(1) ...  'E'
local A = dofile(os.getenv("BB_EMU") .. "/a52.lua")
local prog, cpu = A.prog, A.cpu
local st_pc = cpu.state["CURPC"]
local function hex(s) return tonumber(s, 16) end
local lbl = {}
for line in io.lines(os.getenv("ENGREC_LBL")) do
  local a, n = line:match("^al%s+(%x+)%s+%.(%S+)")
  if a then lbl[n] = hex(a) end
end
local seg = {}
do
  local on = false
  for line in io.lines(os.getenv("ENGREC_MAP")) do
    if line:match("^Segment list:") then on = true
    elseif on then
      local name, s, e = line:match("^(%S+)%s+(%x%x%x%x%x%x)%s+(%x%x%x%x%x%x)")
      if name then seg[name] = { hex(s), hex(e) } end
    end
  end
end
local E, C = seg.ENGINE, seg.COMMON
local every = tonumber(os.getenv("ENGREC_EVERY") or "20")
local stop = tonumber(os.getenv("END") or "20000")
local out = assert(io.open(os.getenv("ENGREC_OUT"), "wb"))
local rec, ncall, nrec, frames = false, 0, 0, 0
local RNDVAL = lbl.RNDVAL
local CUR_BANK = lbl.CUR_BANK
-- the same addresses are the game's own code in bank G: only bank N counts
local function in_n() return prog:read_u8(CUR_BANK) == 0 end
local function mine(pc)          -- the engine, RANDOM, and the triggers
  return (pc >= E[1] and pc <= E[2] and in_n()) or (pc >= C[1] and pc <= C[2])   -- it calls back
      or (pc >= 0xADB2 and pc <= 0xAEB2)
end
local function start(kind)
  local t = { "C", string.char(kind) }
  for a = 0, 0x3FFF do t[#t + 1] = string.char(prog:read_u8(a)) end
  out:write(table.concat(t))
  rec = true
  nrec = nrec + 1
end
_G.__e1 = prog:install_read_tap(lbl.ENG_AEB3 + 1, lbl.ENG_AEB3 + 1, "e1", function()
  if not in_n() then return end
  ncall = ncall + 1
  if not rec and ncall % every == 0 then start(0) end
end)
_G.__e2 = prog:install_read_tap(lbl.ENG_B239 + 1, lbl.ENG_B239 + 1, "e2", function()
  if not rec and in_n() then start(1) end
end)
_G.__ex = prog:install_read_tap(lbl.FAR_RET, lbl.FAR_RET, "ex", function()
  if rec then out:write("E"); rec = false end
end)
_G.__w = prog:install_write_tap(0x0000, 0xFFFF, "w", function(off, data)
  if not rec then return end
  if off == RNDVAL then out:write("R" .. string.char(data)) return end
  if (off < 0x4000 or (off >= 0xE800 and off <= 0xE80F)) and mine(st_pc.value) then
    out:write("W" .. string.char(off & 0xFF, off >> 8, data))
  end
end)
A.every_frame(function()
  frames = frames + 1
  if frames >= stop then
    out:close()
    print(string.format("ENGREC calls %d recorded %d", ncall, nrec))
    A.exit()
  end
end)
