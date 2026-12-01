-- hookcheck.lua -- the local-only build under the guard: a fuzzed game,
-- keys included (options, pause, reset), for END frames.
local A = dofile(os.getenv("BB_EMU") .. "/a52.lua")
local G = dofile(os.getenv("BB_EMU") .. "/guard.lua")
local L = dofile(os.getenv("BB_EMU") .. "/cartlag.lua")
local stop = tonumber(os.getenv("END") or "20000")
local r = A.rng(tonumber(os.getenv("SEED") or "4242"))
local keys = { "1", "2", "3", "#", "*", "pause", "start" }
local held, frames = nil, 0
A.every_frame(function()
  frames = frames + 1
  if frames == 1000 then A.key("start", true) end
  if frames == 1010 then A.key("start", false) end
  if frames > 1200 then
    if held and frames >= held.u then A.key(held.k, false); held = nil end
    if not held and r(400) == 0 then
      held = { k = keys[r(#keys) + 1], u = frames + 5 }
      A.key(held.k, true)
    end
    for p = 1, 2 do
      if r(15) == 0 then A.stick(p, r(0xE5), r(0xE5)) end
      if r(8) == 0 then A.fire(p, r(2) == 0) end
      if r(90) == 0 then A.top(p, r(2) == 0) end
    end
  end
  if frames == stop then
    print(string.format("HOOKCHECK guard %d cartlag %d splow %03X tick %d score %d-%d A1=%02X",
      G.count(), L.lagged(), G.splow(), A.rd(0x0221) + 256 * A.rd(0x0222), A.rd(0x23DC), A.rd(0x33DC), A.rd(0xA1)))
    A.exit()
  end
end)
