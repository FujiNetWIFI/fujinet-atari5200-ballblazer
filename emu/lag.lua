-- lag.lua -- START on the title screen at a fixed frame; log the tick the
-- key went down and the tick the game answered (title -> pre-serve).
local A = dofile(os.getenv("BB_EMU") .. "/a52.lua")
local function tick() return A.rd(0x0221) + 256 * A.rd(0x0222) end
local frames, press_t, done = 0, nil, false
A.every_frame(function()
  frames = frames + 1
  if frames == 900 then A.key("start", true); press_t = tick() end
  if frames == 906 then A.key("start", false) end
  if press_t and not done and A.rd(0xA1) == 0x04 then
    print(string.format("LAG press %d answer %d delta %d", press_t, tick(), tick() - press_t))
    done = true
  end
  if frames == 1400 then
    if not done then print("LAG no answer") end
    A.exit()
  end
end)
