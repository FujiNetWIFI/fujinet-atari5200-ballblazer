-- vbistat.lua -- what the game's VBI body finds in its lock ($B4) each
-- frame: 0 runs the logic, negative drops it (still running), positive
-- defers it to the renderer. Also how many logic frames start.
local A = dofile(os.getenv("BB_EMU") .. "/a52.lua")
local prog = A.prog
local n, run, drop, defer, logic, frames = 0, 0, 0, 0, 0, 0
local stop = tonumber(os.getenv("END") or "3000")
local seen = false
_G.__vb = prog:install_read_tap(0x4CC1, 0x4CC1, "vb", function(off)
  n = n + 1
  local b4 = prog:read_u8(0xB4)
  if b4 == 0 then run = run + 1 elseif b4 >= 0x80 then drop = drop + 1 else defer = defer + 1 end
end)
_G.__lg = prog:install_read_tap(0x4CD7, 0x4CD7, "lg", function(off) logic = logic + 1 end)
_G.__lg2 = prog:install_read_tap(0x4CD8, 0x4CD8, "lg2", function(off) logic = logic + 1 end)
A.every_frame(function()
  frames = frames + 1
  if frames == 1000 then A.key("start", true) end
  if frames == 1010 then A.key("start", false) end
  if frames == stop then
    print(string.format("frames %d vbi-body %d run %d dropped %d deferred %d logic-entries %d",
      frames, n, run, drop, defer, logic))
    A.exit()
  end
end)
