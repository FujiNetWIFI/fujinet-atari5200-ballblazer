# M0 measurements (stock Ballblazer, MAME a5200, 15 min fuzzed, `make profile`)

**Frame structure**
- 53,258 logic frames in 54,000 frames. Every one ran from the VBI; none was dropped or deferred.
- Logic cost: p50 4K cycles, max 8K, against 29.9K in a frame.
- Lowest stack byte: `$01E6`, in a DLI.

**Logic reads render-written cells only at:**
- `$0C`/`$20`: the facing, committed by the DLIs at `$9286`/`$94CD`;
- `$B7`: DEC in the DLIs at `$9288`/`$94CF`; read and cleared by the logic at `$4DF5`/`$4DFB`;
- `$B4`: the lock;
- `$B6`: seeded from RANDOM by the first VBI, `$4CB4`.

`$23D8/9` and `$33D8/9` are written by the logic and the renderer, but the logic never reads them, so they stay out of the CRC.

**Facing data flow**
1. The logic sets `$11`/`$25`.
2. The renderer copies the facing into `$0F`/`$23` (`$5E2A`/`$62BC`).
3. At a flip the DLI sets `$10`/`$24` from `$0F`/`$23`. If `$11` differs from `$0C`, it also sets `$0C := $11` and decrements `$B7`.

The commit lags the `$11` change by 0 frames 27 times, 1 frame 31 times and 2 frames 108 times, so k = 2.

**Zero page free during play:** `$E0` and `$F0`.
- `$F0` is written only by the field generator at init.
- `$C9`/`$CA` belong to the options screen and `$CC` to the droid AI.

**RAM free after boot**
- `$0208-$02FF` (page 2 is never cleared).
- `$098A-$0AFF`: cleared at init, then never touched.
- `$xxC6-$xxFF` in pages `$1A-$2F` and `$3C-$3F`: ANTIC never reads past about `$99` there, and the CPU stays within `$A8-$C5`.
- Avoid pages `$10-$19` and `$30-$3B`: ANTIC reads all of them.

**Cart**
- **N-identical set** (DLI reads plus ANTIC), about 10.5K: `$4000-$4BFF`, `$599B-$59B9`, `$5E2D-$5E4B`, `$7900-$95DA`.
- **ANTIC** reads only the charset `$4000-$43FF` (CHBASE `$40`) and the status text `$56D9`.
- **The three stores into cart space** (`$5E16`, `$62A8`, `$AAA6`) each hit all 128 pages `$40-$BF`.
- **The intro** (boot) reads only `$BC7E-$BF79`, `$4CD0-$4CD6` and the header, never the relocation block.

**Options**
- `*` from the title enters options (`$A1=$02`) and decrements the cursor `$12D7`: 2 → 1 → 0 → 2.
- Cursor 0 is `$23DE` (P0 droid), 1 is `$33DE` (P1 droid), 2 is `$12D9` (minutes). `#` increments the field under the cursor.
- MAME counts each press twice, because it shares one keypad across both controllers.

**The relocation block** is `$AEB3-$B9AD`: the engine, the music, the init code, and the 3 data bytes the field generator reads.
- Calls into it: `$4E2A`, `$4C3D`, `$4D8A`, `$4F1D` (JMP), `$4C1E`, `$56D3`.
- Immediate address pairs, in the triggers: `$ADBF/$ADC4`, `$ADCC/$ADD1`, `$ADD9/$ADDE`, `$ADE6/$ADEB`, `$ADF0/$ADF5`.
- Immediate address pairs, inside the block: `$B271/$B274` (pushes `$AEC4`), `$B2CF/$B2D4`, `$B2DC/$B2E1`, `$B2ED/$B2F2`, `$B2FA/$B2FF`, `$B307/$B30C`, `$B31F/$B324` (vector `$B270`).
- The moved code calls out to `$ADF9`, at `$B328`.

`verify-org`: an unclaimed 128K holding four copies of stock plays frame-equal to the 32K.
