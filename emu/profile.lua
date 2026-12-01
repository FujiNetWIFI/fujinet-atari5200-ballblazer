-- profile.lua -- M0: what stock Ballblazer touches, from where, in which
-- context; how long a logic frame takes; how the view facing commits.
--
-- Contexts (a stack, unwound by the stack pointer):
--   B  boot: before the game's init $4C00 first runs (BIOS, intro), any
--      context
--   S  main thread from $4C00 until the main loop $4C82 starts (init)
--   R  main thread in the main loop: the renderer
--   L  inside the logic frame $4CD6 (from the VBI or deferred from R)
--   V  VBI (NMI with NMIST bit 6), outside L
--   D  DLI (NMI with NMIST bit 7), render prep included
--   I  IRQ (expected never)
--
-- Output, one record per line (tools/m0_report.py reads it):
--   W addr ctx*n ...        RAM writes $0000-$3FFF (page 1 too)
--   WP addr ctx pc pc ...   up to 4 writer PCs per context
--   R addr ctx*n ...        RAM reads $0000-$3FFF (page 1 excluded)
--   RP addr ctx pc ...      up to 4 reader PCs for L reads of non-L cells
--   C ctx lo-hi ...         cart reads $4000-$BFFF by context, as ranges
--   CW pc addr n            stores into $4000-$BFFF
--   CHBASE v n / LMS addr n ANTIC's cart sources
--   TICK ...                logic frames: count, from VBI / from main,
--                           dropped VBIs, cycles per frame histogram
--   FACE ...                $11->$0C and $25->$20 commit lag (frames, ticks)
--   SPLOW sp ctx:pc         lowest stack byte written
--   A1 frame value          state timeline
local A = dofile(os.getenv("BB_EMU") .. "/a52.lua")
local secs = tonumber(os.getenv("PROF_SECS") or "900")
local seed = tonumber(os.getenv("PROF_SEED") or "4660")
local cpu, prog = A.cpu, A.prog
local st_pc = cpu.state["CURPC"]
local st_sp = cpu.state["SP"]
local CLOCK = 1789772.5

local W, WP, R, RP, C, CW = {}, {}, {}, {}, { B = {}, S = {}, R = {}, L = {}, V = {}, D = {}, I = {}, A = {} }, {}
local CHB, LMS = {}, {}
local stk, kind = {}, {}
local booted = false
local mainloop = false
local splow, splow_who = 0x1FF, ""
local nframe = 0

-- our own reads go through the taps too: keep them out of the map
local quiet = false
local function qrd(a) quiet = true; local v = A.rd(a); quiet = false; return v end

-- ANTIC's DMA goes through the CPU's address space, so a tap sees it too.
-- A read is the CPU's only if the instruction at CURPC (its first byte)
-- could make it: its own bytes, or its operand's effective address.
local st_x, st_y = cpu.state["X"], cpu.state["Y"]
local ROM = {}
do
  local f = io.open(os.getenv("PROF_ROM") or "", "rb")
  if f then
    local d = f:read("a"); f:close()
    local base = 0x10000 - 0x4000 - #d   -- 32K at $4000 (bank 3 of 128K too)
    base = 0x4000 - (#d - 0x8000)
    for i = 1, #d do ROM[base + i - 1] = d:byte(i) end
  end
end
local function byte(a)
  local v = ROM[a]
  if v then return v end
  return qrd(a)
end
-- modes: 0 imp, 1 imm, 2 zp, 3 zpx, 4 zpy, 5 abs, 6 abx, 7 aby, 8 ind,
--        9 izx, 10 izy, 11 rel
local MODE = {}
for i = 0, 255 do
  local a, b = i & 0x1F, i
  local m = 0
  local c = i & 3
  local bbb = (i >> 2) & 7
  if c == 1 then
    m = ({ 9, 2, 1, 5, 10, 3, 7, 6 })[bbb + 1]
  elseif c == 2 or c == 0 or c == 3 then
    m = ({ 1, 2, 0, 5, 0, 3, 0, 6 })[bbb + 1]
    if c == 3 then m = ({ 9, 2, 1, 5, 10, 3, 7, 6 })[bbb + 1] end
  end
  MODE[i] = m
end
for _, op in ipairs({ 0x10, 0x30, 0x50, 0x70, 0x90, 0xB0, 0xD0, 0xF0 }) do MODE[op] = 11 end
for _, op in ipairs({ 0x00, 0x40, 0x60, 0x08, 0x28, 0x48, 0x68, 0x88, 0xA8, 0xC8, 0xE8,
                      0x18, 0x38, 0x58, 0x78, 0x98, 0xB8, 0xD8, 0xF8, 0x8A, 0x9A, 0xAA, 0xBA,
                      0xCA, 0xEA, 0x0A, 0x2A, 0x4A, 0x6A }) do MODE[op] = 0 end
MODE[0x20] = 5; MODE[0x4C] = 5; MODE[0x6C] = 8
MODE[0x96] = 4; MODE[0xB6] = 4; MODE[0x97] = 4; MODE[0xB7] = 4
MODE[0xBE] = 7; MODE[0xBF] = 7; MODE[0x9E] = 7; MODE[0x9F] = 7
MODE[0xA0] = 1; MODE[0xA2] = 1; MODE[0xC0] = 1; MODE[0xE0] = 1
local function is_cpu(a, pc)
  if a >= pc and a <= pc + 2 then return true end
  local op = byte(pc)
  local m = MODE[op]
  if m == 0 or m == 1 or m == 11 then return false end
  local lo = byte(pc + 1)
  if m == 2 then return a == lo end
  if m == 3 then return a == ((lo + st_x.value) & 0xFF) or a == lo end
  if m == 4 then return a == ((lo + st_y.value) & 0xFF) or a == lo end
  local w = lo | (byte(pc + 2) << 8)
  if m == 5 then return a == w end
  if m == 6 or m == 7 then
    local i = (m == 6) and st_x.value or st_y.value
    local e = (w + i) & 0xFFFF
    return a == e or a == ((w & 0xFF00) | (e & 0xFF))
  end
  if m == 8 then return a == w or a == ((w & 0xFF00) | ((w + 1) & 0xFF)) end
  if m == 9 then
    local z = (lo + st_x.value) & 0xFF
    if a == z or a == ((z + 1) & 0xFF) or a == lo then return true end
    local t = qrd(z) | (qrd((z + 1) & 0xFF) << 8)
    return a == t
  end
  if m == 10 then
    if a == lo or a == ((lo + 1) & 0xFF) then return true end
    local t = qrd(lo) | (qrd((lo + 1) & 0xFF) << 8)
    local e = (t + st_y.value) & 0xFFFF
    return a == e or a == ((t & 0xFF00) | (e & 0xFF))
  end
  return false
end

local function sp() return st_sp.value & 0xFF end
local function ctx()
  local s = sp()
  local n = #stk
  while n > 0 and s >= stk[n] do stk[n] = nil; kind[n] = nil; n = n - 1 end
  if not booted then return "B" end
  if n == 0 then return mainloop and "R" or "S" end
  return kind[n]
end
local function bump(t, a, k)
  local e = t[a]
  if not e then e = {}; t[a] = e end
  e[k] = (e[k] or 0) + 1
end
local function addpc(t, a, k, pc)
  local key = a * 256 + string.byte(k)
  local e = t[key]
  if not e then e = { a = a, k = k }; t[key] = e end
  if #e < 4 then
    for _, p in ipairs(e) do if p == pc then return end end
    e[#e + 1] = pc
  end
end

-- ---------------------------------------------------------------- contexts
_G.__pv = prog:install_read_tap(0xFFFA, 0xFFFF, "vec", function(off)
  if off == 0xFFFA then
    ctx()
    local nmist = qrd(0xD40F)
    stk[#stk + 1] = sp() + 3
    kind[#kind + 1] = (nmist & 0x80) ~= 0 and "D" or "V"
  elseif off == 0xFFFE then
    ctx(); stk[#stk + 1] = sp() + 3; kind[#kind + 1] = "I"
  end
end)

-- logic frames: the operand fetch at $4CD7 (INC $B6). Not $4CD6 itself:
-- the intro's VBI exits through RTI at $4CD5, whose dummy read hits $4CD6.
local tick_n, tick_vbi, tick_main, tick_t0 = 0, 0, 0, nil
local cyc_hist = {}
local vbi_n, vbi_drop, vbi_defer = 0, 0, 0
_G.__plog = prog:install_read_tap(0x4CD7, 0x4CD7, "logic", function(off)
  local c = ctx()
  if not booted or c == "L" then return end   -- the tap fires twice per fetch
  stk[#stk + 1] = sp() + 2; kind[#kind + 1] = "L"
  tick_n = tick_n + 1
  if c == "V" then tick_vbi = tick_vbi + 1 else tick_main = tick_main + 1 end
  tick_t0 = manager.machine.time:as_double()
end)
-- the logic frame ends with INC $B4 at $4E2D (L context, $B4 -> 0): its
-- operand fetch
_G.__pend = prog:install_read_tap(0x4E2E, 0x4E2E, "lend", function(off)
  if tick_t0 then
    local cyc = math.floor((manager.machine.time:as_double() - tick_t0) * CLOCK / 1000)
    cyc_hist[cyc] = (cyc_hist[cyc] or 0) + 1
    tick_t0 = nil
  end
end)
-- the game's VBI handler: what $B4 says on entry
_G.__pvbi = prog:install_read_tap(0x4CBB, 0x4CBB, "vbi", function(off)
  vbi_n = vbi_n + 1
  local b4 = qrd(0xB4)
  if b4 >= 0x80 then vbi_drop = vbi_drop + 1 elseif b4 > 0 then vbi_defer = vbi_defer + 1 end
end)
_G.__pinit = prog:install_read_tap(0x4C00, 0x4C00, "init", function(off)
  if not booted then booted = true; print(string.format("INIT frame %d", nframe)) end
  mainloop = false
end)
-- the main loop's LDA $B3 operand fetch
_G.__pml = prog:install_read_tap(0x4C83, 0x4C83, "mainloop", function(off)
  mainloop = true
end)

-- ---------------------------------------------------------------- RAM
_G.__pw = prog:install_write_tap(0x0000, 0x3FFF, "pw", function(off, data)
  local k = ctx()
  bump(W, off, k)
  addpc(WP, off, k, st_pc.value)
  if off >= 0x100 and off <= 0x1FF and booted and off < splow then
    splow, splow_who = off, string.format("%s:%04X", k, st_pc.value)
  end
end)
_G.__pr = prog:install_read_tap(0x0000, 0x3FFF, "pr", function(off)
  if quiet or (off >= 0x100 and off < 0x200) then return end
  local pc = st_pc.value
  if not is_cpu(off, pc) then bump(R, off, "A"); return end
  local k = ctx()
  bump(R, off, k)
  if k == "L" then addpc(RP, off, k, pc) end
end)

-- ---------------------------------------------------------------- cart
_G.__pc = prog:install_read_tap(0x4000, 0xBFFF, "pc", function(off)
  if quiet then return end
  if not is_cpu(off, st_pc.value) then C.A[off] = true; return end
  C[ctx()][off] = true
end)
_G.__pcw = prog:install_write_tap(0x4000, 0xBFFF, "pcw", function(off, data)
  local key = string.format("%04X %04X", st_pc.value, off & 0xFF00)
  CW[key] = (CW[key] or 0) + 1
end)
_G.__chb = prog:install_write_tap(0xD409, 0xD409, "chb", function(off, data)
  CHB[data] = (CHB[data] or 0) + 1
end)

-- display list walk, once a frame: record LMS targets in cart space
local function walk_dl()
  local dl = qrd(0x05) | (qrd(0x06) << 8)
  -- the game writes DLIST directly; read the hardware shadow we track
  dl = _G.__dlist or dl
  local pc, guard = dl, 0
  while guard < 300 do
    guard = guard + 1
    local ins = qrd(pc)
    local mode = ins & 0x0F
    if mode == 1 then
      if (ins & 0x40) ~= 0 then break end                  -- JVB
      pc = qrd(pc + 1) | (qrd(pc + 2) << 8)
    elseif mode >= 2 and (ins & 0x40) ~= 0 then
      local a = qrd(pc + 1) | (qrd(pc + 2) << 8)
      if a >= 0x4000 and a < 0xC000 then LMS[a] = (LMS[a] or 0) + 1 end
      pc = pc + 3
    else
      pc = pc + 1
    end
  end
end
_G.__dll = prog:install_write_tap(0xD402, 0xD403, "dll", function(off, data)
  local cur = _G.__dlist or 0
  if off == 0xD402 then _G.__dlist = (cur & 0xFF00) | data
  else _G.__dlist = (cur & 0x00FF) | (data << 8) end
end)

-- ---------------------------------------------------------------- facing
-- $11 (P0) and $25 (P1): what the logic wants; $0C/$20: what it steers by,
-- committed by the DLI when a render flips. Lag in frames and in ticks.
local face = { [0x11] = { tgt = 0x0C }, [0x25] = { tgt = 0x20 } }
local face_hist = {}
_G.__pfw = prog:install_write_tap(0x0C, 0x25, "face", function(off, data)
  local f = face[off]
  if f then
    if qrd(off) ~= data then f.pend = { v = data, fr = nframe, tk = tick_n } end
    return
  end
  for src, g in pairs(face) do
    if g.tgt == off and g.pend and g.pend.v == data then
      local key = string.format("%s %d %d", ctx(), nframe - g.pend.fr, tick_n - g.pend.tk)
      face_hist[key] = (face_hist[key] or 0) + 1
      g.pend = nil
    end
  end
end)

-- ---------------------------------------------------------------- driver
local r = A.rng(seed)
local keys = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "*", "#", "pause", "start", "reset" }
local held = nil
local stop = secs * 60
local lasta1 = -1

local function dump()
  local function addrs(t)
    local a = {}
    for k in pairs(t) do a[#a + 1] = k end
    table.sort(a)
    return a
  end
  local function kv(e)
    local s = {}
    for _, k in ipairs({ "B", "S", "R", "L", "V", "D", "I", "A" }) do
      if e[k] then s[#s + 1] = k .. "*" .. e[k] end
    end
    return table.concat(s, " ")
  end
  for _, a in ipairs(addrs(W)) do print(string.format("W %04X %s", a, kv(W[a]))) end
  for _, key in ipairs(addrs(WP)) do
    local e = WP[key]
    local s = {}
    for _, p in ipairs(e) do s[#s + 1] = string.format("%04X", p) end
    print(string.format("WP %04X %s %s", e.a, e.k, table.concat(s, " ")))
  end
  for _, a in ipairs(addrs(R)) do print(string.format("R %04X %s", a, kv(R[a]))) end
  for _, key in ipairs(addrs(RP)) do
    local e = RP[key]
    local w = W[e.a]
    if w and (w.R or w.V or w.D or w.S) then
      local s = {}
      for _, p in ipairs(e) do s[#s + 1] = string.format("%04X", p) end
      print(string.format("RP %04X %s %s", e.a, e.k, table.concat(s, " ")))
    end
  end
  for _, k in ipairs({ "B", "S", "R", "L", "V", "D", "I", "A" }) do
    local a = addrs(C[k])
    local s, lo, hi = {}, nil, nil
    for _, x in ipairs(a) do
      if lo and x == hi + 1 then hi = x
      else
        if lo then s[#s + 1] = string.format("%04X-%04X", lo, hi) end
        lo, hi = x, x
      end
    end
    if lo then s[#s + 1] = string.format("%04X-%04X", lo, hi) end
    print("C " .. k .. " " .. table.concat(s, " "))
  end
  for key, n in pairs(CW) do print(string.format("CW %s %d", key, n)) end
  for v, n in pairs(CHB) do print(string.format("CHBASE %02X %d", v, n)) end
  for a, n in pairs(LMS) do print(string.format("LMS %04X %d", a, n)) end
  print(string.format("TICK n %d vbi %d main %d vbis %d dropped %d deferred %d frames %d",
    tick_n, tick_vbi, tick_main, vbi_n, vbi_drop, vbi_defer, nframe))
  local cs = {}
  for c, n in pairs(cyc_hist) do cs[#cs + 1] = { c, n } end
  table.sort(cs, function(x, y) return x[1] < y[1] end)
  local s = {}
  for _, cn in ipairs(cs) do s[#s + 1] = string.format("%dk*%d", cn[1], cn[2]) end
  print("CYC " .. table.concat(s, " "))
  for key, n in pairs(face_hist) do print(string.format("FACE %s %d", key, n)) end
  print(string.format("SPLOW %02X %s", splow & 0xFF, splow_who))
end

A.every_frame(function()
  nframe = nframe + 1
  local a1 = qrd(0xA1)
  if a1 ~= lasta1 then
    print(string.format("A1 %d %02X t%d $12D7=%02X $12D9=%02X $23DE=%02X $33DE=%02X",
      nframe, a1, tick_n, qrd(0x12D7), qrd(0x12D9), qrd(0x23DE), qrd(0x33DE)))
    lasta1 = a1
  end
  if booted then walk_dl() end
  if nframe == 800 then A.key("start", true) end
  if nframe == 810 then A.key("start", false) end
  if nframe > 900 then
    if held and nframe >= held.until_f then A.key(held.k, false); held = nil end
    -- keys: rare, and rarer still for pause/reset, so games get played
    if not held and r(240) == 0 then
      local k = keys[r(#keys) + 1]
      if (k ~= "pause" and k ~= "reset") or r(4) == 0 then
        held = { k = k, until_f = nframe + 4 + r(6) }
        A.key(held.k, true)
      end
    end
    -- unpause / restart if parked
    if qrd(0xB9) ~= 0 and r(120) == 0 then A.key("pause", true); held = { k = "pause", until_f = nframe + 5 } end
    if (qrd(0xA1) & 0x0B) ~= 0 and r(300) == 0 and not held then
      A.key("start", true); held = { k = "start", until_f = nframe + 5 }
    end
    for p = 1, 2 do
      if r(20) == 0 then A.stick(p, r(0xE5), r(0xE5)) end
      if r(40) == 0 then A.stick(p) end
      if r(10) == 0 then A.fire(p, r(2) == 0) end
      if r(60) == 0 then A.top(p, r(3) == 0) end
    end
  end
  if nframe % 3600 == 0 then
    io.stderr:write(string.format("profile: %d s, %d ticks\n", nframe // 60, tick_n))
  end
  if nframe >= stop then dump(); A.exit() end
end)
