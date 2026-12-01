-- sanity.lua -- a fuzzed game: does the sound play, does the view turn,
-- does anyone score? Counts AUDC writes with a volume, facing changes of
-- the render cells ($0C/$20) and the sim cells ($E0/$F0), the scores.
local A = dofile(os.getenv("BB_EMU") .. "/a52.lua")
local prog = A.prog
local stop = tonumber(os.getenv("END") or "6000")
local r = A.rng(tonumber(os.getenv("SEED") or "777"))
local aud, faceR, faceS, frames = 0, 0, 0, 0
local last = {}
_G.__aw = prog:install_write_tap(0xE801, 0xE807, "aud", function(off, data)
  if (off & 1) == 1 and (data & 0x0F) ~= 0 then aud = aud + 1 end
end)
local lasta1 = -1
A.every_frame(function()
  frames = frames + 1
  for _, a in ipairs({ 0x0C, 0x20, 0xE0, 0xF0 }) do
    local v = A.rd(a)
    if last[a] and last[a] ~= v then
      if a == 0x0C or a == 0x20 then faceR = faceR + 1 else faceS = faceS + 1 end
    end
    last[a] = v
  end
  local a1 = A.rd(0xA1)
  if a1 ~= lasta1 then
    print(string.format("frame %5d A1=%02X score %d-%d", frames, a1, A.rd(0x23DC), A.rd(0x33DC)))
    lasta1 = a1
  end
  if frames == 1000 then A.key("start", true) end
  if frames == 1010 then A.key("start", false) end
  if frames > 1200 then
    for p = 1, 2 do
      if r(15) == 0 then A.stick(p, r(0xE5), r(0xE5)) end
      if r(8) == 0 then A.fire(p, r(2) == 0) end
    end
  end
  if frames == stop then
    print(string.format("SANITY aud-writes %d render-facing-changes %d sim-facing-changes %d score %d-%d",
      aud, faceR, faceS, A.rd(0x23DC), A.rd(0x33DC)))
    A.exit()
  end
end)
