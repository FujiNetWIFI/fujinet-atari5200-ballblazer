#!/usr/bin/env python3
"""romfile.py -- find the Ballblazer dump in rom/ by SHA-1.

    romfile.py OUT      copy it to OUT (build/bb32.bin)

Any file name works; only the content is checked.
"""
import hashlib, os, sys

SHA1 = '1dfd9cb5eb608590c84e14376291f8c02fb1ab93'
ROMDIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'rom')


def find():
    for name in sorted(os.listdir(ROMDIR)):
        path = os.path.join(ROMDIR, name)
        if not os.path.isfile(path) or os.path.getsize(path) != 32768:
            continue
        data = open(path, 'rb').read()
        if hashlib.sha1(data).hexdigest() == SHA1:
            return data
    sys.exit("romfile: no 32K file in rom/ has SHA-1 " + SHA1 +
             " (Ballblazer, Atari 5200); see rom/README.md")


if __name__ == '__main__':
    data = find()
    with open(sys.argv[1], 'wb') as f:
        f.write(data)
