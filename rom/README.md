# rom/

Put your own dump of Ballblazer (Atari 5200, Lucasfilm Games / Atari, 1984) here,
under any name. It is not in this repository and must never be committed
(`.gitignore` excludes everything in `rom/` except this file, and every
`.a52`/`.bin`).

`tools/romfile.py` finds it by its SHA-1 and refuses anything else:

| | |
|---|---|
| Size | 32768 bytes, a flat 32K cart |
| SHA-1 | `1dfd9cb5eb608590c84e14376291f8c02fb1ab93` |
| CRC32 | `DEF2A207` |

The file maps `$4000-$BFFF` (file offset 0 = `$4000`).
