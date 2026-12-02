# PORTING.md — what this port measured, decided and learned

This is the second Atari 5200 member of the FujiNet netplay family. It assumes the first one's notes and doesn't repeat them:
- `fujinet-atari5200-realsports-football/PORTING.md` (the mailbox rules, the pots rule, the Lobby's limits, the rig);
- the INTV and 2600 doctrine those point to.

What follows is only what was new here. The raw measurements are in `spikes/NOTES.md`.

## 1. A full 32K cartridge

- **There is no free mirror.** RealSports Football used 16K of a 32K window; Ballblazer fills `$4000-$BFFF` (96 bytes free).
- **The mailbox arena is in every bank.** A claimed image (ROM or Super Cart) gets `$B000-$B7FF` as the arena in every bank, and the firmware can't move it. Ballblazer keeps its sound engine and music there.
- **So: a 128K Super Cart, no firmware change.** The game stays in bank 3 (power-on, where the claim must be). Bank 0 holds the netcode and the moved engine.
- **Bank 0 must look like bank 3 wherever an interrupt or ANTIC can read while it is mapped.** That set was measured dynamically (`emu/profile.lua`: reads by context, with ANTIC's DMA told apart from the CPU's by the instruction's addressing mode) and statically (`tools/callgraph.py` from the four DLI entries). The two agreed exactly: `$4000-$4C00`, `$599B-$59B9`, `$5E2D-$5E4B`, `$7900-$95DA`. Everything else (logic, physics, droid AI, the intro, the main-thread renderer) is a hole for the netcode, about 19K.
- **The VBI stub maps the game bank before running the game's VBI,** so only the DLIs and ANTIC ever run with bank 0 mapped. The game's VBI code needs no copy.
- **Switch only from RAM**, as M.U.L.E. learned: on cart firmware before #2563 the cart serves stale bytes just after a switch. `emu/cartlag.lua` models it. CPU reads never come back stale. ANTIC's charset fetches can, right after a switch outside vertical blank: on old firmware that is one wrong pixel row of the score text for one frame.

## 2. Moving the sound engine

- **The block is `$AEB3-$B9AD`:** the engine body, the music, the init RAM clear, the field generator and three bytes it reads. The effect triggers below it (`$ADB2-$AEB2`) stay, because physics calls them about 20 times a frame. The moved engine calls back into them.
- **The source is generated from the user's ROM at build time** (`tools/relocate.py`, da65 with `tools/dis/engine.info`). It is the game's code, so it never goes in the repository.
- **Address pairs built from immediates are the trap.** da65 sees absolute operands but not `lda #$B4 / sta $13DD / lda #$73 / sta $13DC`. There are 7 such pairs inside the block, including a pushed return address `$AEC4`, and 5 in the triggers outside it. `relocate.IMM` lists them.
- **Proofs, three layers:**
  1. assembled at `$AEB3` the source is the original, byte for byte;
  2. assembled at another base, every changed byte is a declared reference (`tools/relocdiff.py`);
  3. calls recorded in play are replayed on the original code (`tools/m6502.py`, a small 6502 interpreter) and must store and write sound exactly the same (`tools/engine_equiv.py`).
- **The replay must translate the engine's pointer cells.** The music-stream pointer `$13DC`, the vector `$13DE` and `$FE` hold moved addresses by design.
- **The reference build** the plan called for (the engine left in place) cannot be built: with the engine where it was, bank 3 has no room for the thunks. The replay replaces it.

## 3. The logic runs in the VBI

- **One tick is one logic frame (`$4CD6`),** 60 a second, run by the VBI or, when the renderer holds its lock `$B4`, by the main thread right after.
- **The gate never waits.** When the opponent's input isn't there yet, it drops the logic frame exactly as the game drops one that overran: pop the return, `INC $B4`, return. No stalling inside an NMI, no nested-VBI stack growth, and the picture keeps drawing.
- **The view facing was the one render→logic leak.** The logic steers by `$0C`/`$20`, which the DLIs commit when a rendered frame flips: a time two consoles never agree on.
  - The logic now reads copies in the only two zero-page bytes nobody uses after init (`$E0`, `$F0`). The gate commits them 3 ticks after the logic asks for a new facing; stock commits 0-2 frames later, 2 most often.
  - The DLIs keep `$0C`/`$20` for the renderer, unchanged.
  - Their `DEC $B7` (the view-change whoosh) became `BIT $B7`, and the gate counts instead. A and the flags are dead there, so it's the same size with 2 cycles fewer, only on the rare commit path.
  - The droid AI reads `$0C,X`, which can't be patched in two bytes. Droids are off in a match.
- **`det-neg` proves the leak:** without the fix, the A/B test diverges within about 700 ticks.
- **The sound engine is sim state.** The state machine waits on it (`$13E0`), so its RANDOM reads go through the sim's generator too, and its RAM is in the CRC.
- **Leftover debug stores into cart space.** `$5E16`, `$62A8` and `$AAA6` each sweep all 128 pages `$40-$BF`. On a claimed cart they would hit the mailbox's register, TX and swap hotspots and the bank switches. They are now NOPs.

## 4. Inputs through the game's own routines

- **Synthetic registers.** Instead of writing the decoded cells, nine operand patches point the game's keypad and stick routines at RAM copies of IRQST, KBCODE, POT0-3 and TRIG0-1. Its debounce, its stick calibration and its activity counter run as stock, on the sim's values.
- **The keypad is multiplexed.** The game reads one controller's keypad per frame, alternately (`$C4`). A seat's key is fed on the tick that reads its controller.
  - A key pressed at T with an odd delay lands on the other controller's tick and waits one more. That is why the lag proof uses d = 14, not 15.
  - In a match the hardware keypad always scans controller 1.
- **MAME shares one keypad between both controllers**, so a stock key press counts twice there. Through the gate it counts once, as on hardware.

## 5. RAM

- **Page 2** (`$021C-$02FF`) is the only RAM the game never clears. It holds the RAM stubs, the STAT block and the session's result.
- **`$098A-$0AFF`** (cleared at init, then never touched) holds the rings and the queues. The tails `$xxC6-$xxFF` of the field-row pages `$1A-$2F` hold the frame buffer and the CRC records. ANTIC never fetches them and the CPU never touches them.
- **Avoid pages `$10-$19` and `$30-$3B`:** ANTIC reads all of them.
- **The game uses `$04` as its own variable.** That is the BIOS's attract counter, so our screens must clear it or the BIOS dims them.

## 6. Bugs this port hit

- **A quadratic CRC fold.** Re-locating the region for each region folded cost 28K cycles, enough to drop logic frames. Walk the regions in order. The logic runs in the visible frame, where the DLI kernels take most of each scanline: per-tick work costs about 3x its cycles, so the CRC is folded over 16 ticks (32 since; see section 7).
- **The pump starved its own reads.** "WRITE whenever anything is queued" with an INPUT every tick meant STATUS ran a third as often as WRITE. A WRITE is now always followed by a STATUS.
- **One mailbox step a frame was too slow.** A second step after the game's VBI body sends the input the gate just queued in the same frame. A reply that comes back in time buys a second transaction.
- **A LOBBY frame after START.** A LIST sent just before the match was answered after it, and the in-game parser misread the reply. It is now drained.
- **The gate clobbered the pump.** A VBI landing in the pump's second step ran a logic frame whose gate overwrote the scratch cells the parser was using. Frames were lost, then a desync, one run in three. Each side now saves what the other uses.
- **A ring smaller than the delay.** The local ring has 16 slots, so d = 16 wrote the slot it was about to read. d is clamped to 15.
- **Stale test images.** The Makefile didn't track variant flags. Each variant now has a flags stamp.

## 7. On real hardware: the tick rate

- **The first match on two real 5200s** (2026-12-01, over fujinet.online) stayed in sync throughout: 391 CRC pairs, 0 mismatches. But it ran at 53-54 ticks/s, and the music stuttered. The sound engine runs inside the logic frame, so every dropped frame holds the notes one frame longer.
- **Lockstep has a speed limit.** Tick T needs the peer's input for T, which the peer captured at its tick T-d; that tick needed ours from T-2d. So 2d ticks must cover a round trip of inputs: at most d/L ticks a frame, where L is the one-way path in frames, gate to gate. 54 of 60 at d = 10 puts L at about 11 frames (185 ms).
- **Nagle was most of L.** The firmware's N: TCP client never set `TCP_NODELAY`, so each 8-byte INPUT waited until the previous one was ACKed. fujinet-firmware #2568 turns it off. The relay already had it off.
- **`make wan` reproduces the match** in the rig. netem delays only the relay's port (25 ± 4 ms each way), so the cart link stays instant as on hardware. Run side by side, d = 10:

  | fujinet-pc | ticks/s | dropped frames/min | PING round trip |
  |---|---|---|---|
  | before #2568 | 53.3 / 54.4 | 332 / 398 | 7-9 frames |
  | #2568 | 59.96 / 59.93 | 0 / 1 | 5-6 frames |

  Before #2568, d = 15 gets to 59.7 ticks/s (15 dropped frames a minute): production uses that until the carts run the new firmware.
- **Lead centring didn't help, so it is not in.** Two consoles in lockstep share 2(d - L) ticks of slack, and they balance it on their own: a console that drops a frame gains a tick of lead. Centring (step back when the peer's lead is 3 more than ours, at most once in 64 ticks) only added drops: 17-22 a minute against 11.5 without, at 25 ± 8 ms.
- **The rig's timing needs a quiet machine.** On a host running CI at a load average of 190, fujinet-pc stalls long enough to fill the send queue: a transaction took 37 pump steps. The gate then drops frames with a lead of 5 or more. Judge `wan` only when the load is low.
- **The game's own drops.** With the network fixed, the rig still lost 4-6 frames a minute with no gate skip at all: logic frames that overran into the next VBI, so the game dropped one, as stock does when busy. A drop log (`DROPLOG=1`: every VBI with no gate since the last one, plus each logic frame's length) put them on the frames after the CRC's tick. There the last fold slice, the CRC record and its frame pushed the logic late into the visible frame, where the DLIs slow it. Mean 14.5K and 17.2K cycles, worst 28.5K of a 29.9K frame. Folding over 32 gates instead of 16 brought those to 9.3K and 8.3K (worst 25.9K), and the rig to 0 dropped frames a minute.
- **Telemetry.** Every 128 ticks each console sends the relay a PING whose payload reports the link: tick and frame clock, the gate's lead range, the last PING's round trip, transactions and how many finished by the next pump step, the cart's STATUS time, timeouts and slips. bb-relay logs it as `link NAME:` lines with ticks/s and drops. The cart time is measured once, in the session, spinning on 16 STATUS transactions in VCOUNT steps (MAME: 13-16 steps average, 1.7-2 ms). Any relay answers a PING with a PONG, so an old relay is unaffected.
- **`$FE/$FF` left the CRC.** The logic uses them only as scratch: the sound engine reloads its stream pointer from `$13DC`, and the math at `$A45A` writes them before reading. The netcode borrows them as `ZP_PTR`. When a VBI nests a whole logic frame inside the pump's second step, the pump then restores an older, dead value. Harmless to the sim, but in the CRC it could differ between consoles: a spurious mismatch and a resync. The rig's SIM samples caught it (2 of 69 differed under heavy drops).

## 8. Numbers

| What | Value |
|---|---|
| Tick | 1 logic frame (60 Hz) |
| Delay | d = 15 (250 ms) on fujinet.online until the carts run fujinet-firmware #2568, then set from their telemetry; the relay's `--delay` sets it, the ROM accepts 1-15 |
| Pipeline latency (rig, loopback) | about 3-4 ticks: the host sees the guest's input 6-7 ticks ahead with d = 10 |
| CRC | every 64 ticks over 432 bytes, folded over 32 gates |
| Resync image | 432 bytes (the sim's RAM, the generator, the facing counters) in 24-byte chunks; the guest held 21 frames in `make m4` |
| Moved engine | 2,811 bytes; 55 relocated operands, 12 immediate pairs |
| Netcode | about 8K in bank 0, 187 bytes of thunks in bank 3, 62 bytes shared, 132 bytes of RAM stubs |
| Stack | 44 bytes at the deepest (rig, cart guard) |
