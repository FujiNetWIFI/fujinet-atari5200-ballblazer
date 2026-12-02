-- pumpstat.lua -- (dofile from rig.lua when PUMPSTAT=1) frames each pump
-- transaction takes, by kind, from launch to completion, as a histogram;
-- printed with the FINAL line.
local P = {}
local A = dofile(os.getenv("BB_EMU") .. "/a52.lua")
local ST = 0x0244              -- PUMP_ST (STAT + $28)
local names = { [1] = "W", [2] = "S", [3] = "R" }
local cur, t0, hist = 0, 0, { W = {}, S = {}, R = {} }
_G.__pst = A.prog:install_write_tap(ST, ST, "pst", function(off, data)
  local f = A.frame()
  if cur ~= 0 and names[cur] then
    local h = hist[names[cur]]
    local d = f - t0
    h[d] = (h[d] or 0) + 1
  end
  cur, t0 = data, f
end)
function P.report()
  for k, h in pairs(hist) do
    local ks = {}
    for d in pairs(h) do ks[#ks + 1] = d end
    table.sort(ks)
    local s = {}
    for _, d in ipairs(ks) do s[#s + 1] = d .. ":" .. h[d] end
    print("PUMP " .. k .. " " .. table.concat(s, " "))
  end
end
return P
