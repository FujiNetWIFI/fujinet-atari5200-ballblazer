# Ballblazer (Atari 5200) — FujiNet Netplay

Two-player Ballblazer (Lucasfilm Games, 1984) head to head over the network. Each player sits at their own Atari 5200 with a FujiNet cartridge. A small relay on fujinet.online matches them by name and is listed in the FujiNet Lobby.

| The lobby: waiting for an opponent | Matched |
|---|---|
| ![Lobby](docs/screenshots/lobby.png) | ![Matched](docs/screenshots/matched.png) |

*Two consoles, one game, at the same tick: the host (left) and the guest (right). The sim is identical; each console draws its own frames.*

| Host, tick 2000 | Guest, tick 2000 |
|---|---|
| ![Host](docs/screenshots/host-tick2000.png) | ![Guest](docs/screenshots/guest-tick2000.png) |

![The opponent walked out](docs/screenshots/opponent-left.png)

## Playing

1. Boot the game:
   - from the FujiNet Lobby: pick **Ballblazer**, then the server, or
   - from CONFIG: `TNFS://apps.irata.online/ATARI-5200/FUJINET/Ballblazer.a52`.
2. After the Lucasfilm intro, the game connects and lists the players who are waiting.
   - **Fire** (or **#**) challenges the one under the cursor; the stick moves it.
   - **\*** plays a local game on this console instead.
3. The player who was waiting is the **host** and plays the **top** view; the challenger plays the **bottom** view.
4. Both players use **controller 1** on their own console.
5. The host's keypad drives the title and options screens:
   - **#** opens the options and steps the game length (1-9 minutes);
   - **START** starts the game; **RESET** returns to the title.
6. Either player can **PAUSE**.

**Details:**
- A match is always human against human: the droid levels stay at HUMAN and the demo (0) never starts.
- Your name comes from the Lobby's username (`GUESTnn` if there is none).
- Input runs a fixed number of ticks behind, so both consoles see the same game: 15 (1/4 s) on fujinet.online for now. The relay sets it (`--delay`).
- If the opponent leaves you see OPPONENT LEFT, or CONNECTION LOST if their connection dropped. Press RESET on the keypad for a new match.
- With no FujiNet link or no server, the game says so and starts a local game with two controllers on this console.

## How it works

**The image.** Ballblazer is a full 32K cartridge, and in an image that talks to the FujiNet the cart's mailbox sits over `$B000-$B7FF` in every bank — where Ballblazer keeps its sound engine and music. So the netplay image is a 128K Super Cart:

| Bank | Contents |
|---|---|
| 3 (power-on) | the game, patched in place; the sound engine's old space holds the far-call thunks and the shared RANDOM code; the `FUJI` claim at `$BFE0` |
| 0 | a copy of the game with the netcode, the session screens and the sound engine (moved, reassembled from your ROM at build time) in the parts nothing reads while it is mapped; everything the display interrupts and ANTIC read stays byte-identical |
| 1, 2 | copies of bank 3 |

Bank switches run from RAM stubs in page 2. A VBI stub takes over the game's VBI: it pumps the network one mailbox step at a time, then runs the game's own VBI.

**The tick.** Ballblazer runs one logic frame per VBI and only renders in its main loop. One tick is one logic frame, 60 per second.
- Its first instruction calls the netcode's gate, which sends this console's input for tick T+10 and checks for the opponent's input for tick T.
- If it isn't there yet, the logic frame is dropped, the way the game drops one that overran. The picture keeps drawing.
- If it is, both records feed the game's own input routines, which read the gate's registers instead of the hardware.
- The view facing that steers the craft used to be committed by the display interrupts when a frame flipped; the gate commits a copy for the logic at a fixed lag.
- The game's reads of POKEY RANDOM go to a generator seeded by the server.

**Checks and recovery.** Every 64 ticks both consoles checksum their state. On a mismatch the host pushes its state to the guest; both continue from there.

**Patches.** `tools/patches.py` lists every byte changed in the original: 63 sites, all the same size as what they replace. Measurements and reasoning are in `PORTING.md` and `spikes/NOTES.md`.

## Building

You need cc65 (`ca65`, `ld65`, `da65`), Python 3 and your own dump of the cartridge in `rom/` (see `rom/README.md`). Nothing in this repository contains the ROM, and the moved sound engine's source is generated from your dump at build time.

```
make                       # build/bb_net.a52 (endpoint fujinet.online:9802)
make SRV_HOST=... SRV_PORT=...
make relay                 # server/c/bb-relay
```

Tests need the FujiNet MAME graft (`~/Workspace/mame-a5200`, from fujinet-firmware's `pico/atari-5200/emu/apply.sh`) and a fujinet-pc build (`FNPC_DIST`).

| Gate | What it proves |
|---|---|
| `make verify-org` | The 128K Super Cart wrapping alone plays frame for frame as the 32K |
| `make reloc` | The moved engine's generated source assembles to the original, byte for byte; every byte that moves with it is a declared reference |
| `make reloc-equiv` | 1,600+ calls of the moved engine, recorded in play, replayed on the original code: the same stores and sound writes, every call |
| `make hook` | Every patch is declared; the cart rules hold in every bank (no stores into cart space, hotspots read only from the mailbox code, bank switches only from RAM) |
| `make lag` | Input goes through the delay: START is answered exactly 14 ticks late in a 14-tick build |
| `make det` | 12,000 ticks of fuzzed play, clean vs. dropped frames and jitter: every tick's whole-state checksum is equal. Without the facing fix the same test fails, as it must |
| `make lobby` | The relay's FujiNet Lobby registration, keepalive and offline POST |
| `make rig` | Two MAMEs, two fujinet-pc, the relay, in a private network namespace, for 300 s under the cart guard: both at 60 ticks/s, 0 CRC mismatches, the sim identical tick for tick |
| `make m4` | A poked score on the guest is detected and healed by a push |
| `make peerleft` | OPPONENT LEFT and CONNECTION LOST |
| `make fullgame` | A fuzzed 1-minute game to GAME OVER over the relay, on both BIOSes, with the slow-bank-switch model of older cart firmware |
| `make wan` | The rig over an internet-like path to the relay (netem, 25 ± 4 ms each way; the cart link stays instant): 60 ticks/s with at most 1 dropped frame a minute. Needs a fujinet-pc with fujinet-firmware #2568 (`FNPC_DIST`): before it, Nagle holds it to 54 ticks/s |
| `make play` | Two playable MAME windows on this machine |
| `make ladder` | All of the gates, in order |

## The server

`server/c` is the relay, in C. It is vendored from the FujiNet Intellivision relay (through RealSports Football) and speaks its protocol v1: HELLO, a lobby list, JOIN by name, START (role, seed, delay), then INPUT/CRC/STATE frames forwarded verbatim.

- Port 9802.
- FujiNet Lobby appkey `0x2B` (43), platform `atari5200`.
- `server/bb-relay.service` runs it on fujinet.online.
- Every 128 ticks each console sends it a PING carrying link telemetry; it logs one `link NAME:` line per report (ticks/s, dropped frames, the gate's lead, PING round trip, how fast the cart answers). Any relay answers the PING with a PONG, so older relays are unaffected.

## Status

Every gate above passes in emulation (MAME, the 4-port and 2-port BIOS).

On real hardware (two 5200s over fujinet.online, 2026-12-01) the match stayed in sync throughout, but ran at 53-54 ticks/s and the music stuttered. The FujiNet's N: TCP client had Nagle on, so each input waited up to a round trip; fujinet-firmware #2568 turns it off. Until the carts run that firmware, the relay uses a 15-tick delay.

## Layout

| Path | Contents |
|---|---|
| `src/main.s` | The netcode, one assembly unit; `src/bb.cfg` places it in the banks |
| `src/bank.s` | The RAM stubs (far call, VBI stub) and the RANDOM stand-in both banks share |
| `src/boot.s` | From the intro to the session to the game's cold start; the game bank's thunks |
| `src/netcode/` | Mailbox, the in-game pump, session (lobby, START), lockstep, resync, CRC/image tables |
| `src/ui/text.s` | The session and notice screens (ANTIC mode 2, BIOS font) |
| `src/gen/simcells.inc` | The sim's RAM, from the profile (`tools/simcells.py`) |
| `tools/` | Image builder, patch table and audit, cart-rule checker, the engine relocator and its proofs, the M0 profile report, Lobby test, `play_local.sh` |
| `emu/`, `test/` | MAME Lua harnesses and the gates |
| `server/c/` | The relay |
