-- logictime.lua -- cycles from the game's VBI body ($4CC1) to the logic
-- frame's end ($4E2E), and from the VBI body to the gate's return ($4CDB),
-- as histograms in 1K-cycle buckets. Plus the dropped VBIs.
local A = dofile(os.getenv("BB_EMU") .. "/a52.lua")
local prog = A.prog
local CLK = 1789772.5
local t0, tg, hist, ghist, drops = nil, nil, {}, {}, 0
local frames, stop = 0, tonumber(os.getenv("END") or "3000")
local function now() return manager.machine.time:as_double() end
_G.__a = prog:install_read_tap(0x4CC1, 0x4CC1, "a", function()
  if prog:read_u8(0xB4) >= 0x80 then drops = drops + 1 end
  t0 = now()
end)
_G.__g = prog:install_read_tap(0x4CDB, 0x4CDB, "g", function()
  if t0 then local k = math.floor((now() - t0) * CLK / 1000); ghist[k] = (ghist[k] or 0) + 1 end
end)
_G.__e = prog:install_read_tap(0x4E2E, 0x4E2E, "e", function()
  if t0 then
    local k = math.floor((now() - t0) * CLK / 1000)
    hist[k] = (hist[k] or 0) + 1
    t0 = nil
  end
end)
local function show(name, h)
  local ks = {}
  for k in pairs(h) do ks[#ks + 1] = k end
  table.sort(ks)
  local s = {}
  for _, k in ipairs(ks) do s[#s + 1] = k .. "k:" .. h[k] end
  print(name .. " " .. table.concat(s, " "))
end
A.every_frame(function()
  frames = frames + 1
  if frames == 1000 then A.key("start", true) end
  if frames == 1010 then A.key("start", false) end
  if frames == stop then
    show("logic", hist); show("gate ", ghist); print("drops " .. drops); A.exit()
  end
end)
