"""m6502.py -- a small NMOS 6502 interpreter (official opcodes, binary mode
only) for tools/engine_equiv.py: run a routine of the original ROM on a
recorded RAM image and see what it writes.

    cpu = CPU(read, write)          read(addr) -> byte, write(addr, byte)
    cpu.call(addr, sp=0xFF)         runs until it returns to the caller;
                                    returns the instruction count
"""


class CPU:
    def __init__(self, read, write):
        self.read, self.write = read, write
        self.a = self.x = self.y = 0
        self.sp = 0xFF
        self.p = 0x24
        self.pc = 0

    # ---- flags
    def fl(self, m):
        return 1 if self.p & m else 0

    def setf(self, m, v):
        if v:
            self.p |= m
        else:
            self.p &= ~m & 0xFF

    def nz(self, v):
        v &= 0xFF
        self.setf(0x80, v & 0x80)
        self.setf(0x02, v == 0)
        return v

    # ---- stack
    def push(self, v):
        self.write(0x100 + self.sp, v & 0xFF)
        self.sp = (self.sp - 1) & 0xFF

    def pull(self):
        self.sp = (self.sp + 1) & 0xFF
        return self.read(0x100 + self.sp)

    def rd16(self, a):
        return self.read(a) | (self.read((a + 1) & 0xFFFF) << 8)

    def rd16zp(self, z):
        return self.read(z & 0xFF) | (self.read((z + 1) & 0xFF) << 8)

    # ---- addressing: returns the effective address
    def ea(self, mode):
        pc = self.pc
        if mode == 'zp':
            self.pc += 1
            return self.read(pc)
        if mode == 'zpx':
            self.pc += 1
            return (self.read(pc) + self.x) & 0xFF
        if mode == 'zpy':
            self.pc += 1
            return (self.read(pc) + self.y) & 0xFF
        if mode == 'abs':
            self.pc += 2
            return self.rd16(pc)
        if mode == 'abx':
            self.pc += 2
            return (self.rd16(pc) + self.x) & 0xFFFF
        if mode == 'aby':
            self.pc += 2
            return (self.rd16(pc) + self.y) & 0xFFFF
        if mode == 'izx':
            self.pc += 1
            return self.rd16zp(self.read(pc) + self.x)
        if mode == 'izy':
            self.pc += 1
            return (self.rd16zp(self.read(pc)) + self.y) & 0xFFFF
        raise ValueError(mode)

    def operand(self, mode):
        if mode == 'imm':
            v = self.read(self.pc)
            self.pc += 1
            return v
        return self.read(self.ea(mode))

    def adc(self, v):
        if self.p & 0x08:
            raise RuntimeError("decimal mode at $%04X" % self.pc)
        r = self.a + v + self.fl(0x01)
        self.setf(0x40, (~(self.a ^ v) & (self.a ^ r)) & 0x80)
        self.setf(0x01, r > 0xFF)
        self.a = self.nz(r)

    def cmp(self, reg, v):
        r = reg - v
        self.setf(0x01, reg >= v)
        self.nz(r)

    def step(self):
        op = self.read(self.pc)
        self.pc = (self.pc + 1) & 0xFFFF
        ent = OPS.get(op)
        if ent is None:
            raise RuntimeError("opcode $%02X at $%04X" % (op, self.pc - 1))
        name, mode = ent
        getattr(self, 'op_' + name)(mode)

    def call(self, addr, sp=0xFF, limit=2000000):
        """JSR addr from a sentinel; run until the matching RTS."""
        self.sp = sp
        self.push(0xFF)          # return to $FFFF+1 = $0000: a sentinel
        self.push(0xFE)
        base = self.sp
        self.pc = addr
        n = 0
        while True:
            if self.pc == 0xFFFF and self.sp == (base + 2) & 0xFF:
                return n
            self.step()
            n += 1
            if n > limit:
                raise RuntimeError("runaway at $%04X" % self.pc)

    # ---- loads, stores, transfers
    def op_lda(self, m): self.a = self.nz(self.operand(m))
    def op_ldx(self, m): self.x = self.nz(self.operand(m))
    def op_ldy(self, m): self.y = self.nz(self.operand(m))
    def op_sta(self, m): self.write(self.ea(m), self.a)
    def op_stx(self, m): self.write(self.ea(m), self.x)
    def op_sty(self, m): self.write(self.ea(m), self.y)
    def op_tax(self, m): self.x = self.nz(self.a)
    def op_tay(self, m): self.y = self.nz(self.a)
    def op_txa(self, m): self.a = self.nz(self.x)
    def op_tya(self, m): self.a = self.nz(self.y)
    def op_tsx(self, m): self.x = self.nz(self.sp)
    def op_txs(self, m): self.sp = self.x
    def op_pha(self, m): self.push(self.a)
    def op_php(self, m): self.push(self.p | 0x30)
    def op_pla(self, m): self.a = self.nz(self.pull())
    def op_plp(self, m): self.p = (self.pull() & 0xEF) | 0x20

    # ---- arithmetic and logic
    def op_adc(self, m): self.adc(self.operand(m))
    def op_sbc(self, m): self.adc(self.operand(m) ^ 0xFF)
    def op_and(self, m): self.a = self.nz(self.a & self.operand(m))
    def op_ora(self, m): self.a = self.nz(self.a | self.operand(m))
    def op_eor(self, m): self.a = self.nz(self.a ^ self.operand(m))
    def op_cmp(self, m): self.cmp(self.a, self.operand(m))
    def op_cpx(self, m): self.cmp(self.x, self.operand(m))
    def op_cpy(self, m): self.cmp(self.y, self.operand(m))

    def op_bit(self, m):
        v = self.operand(m)
        self.setf(0x80, v & 0x80)
        self.setf(0x40, v & 0x40)
        self.setf(0x02, (self.a & v) == 0)

    def op_inx(self, m): self.x = self.nz(self.x + 1)
    def op_iny(self, m): self.y = self.nz(self.y + 1)
    def op_dex(self, m): self.x = self.nz(self.x - 1)
    def op_dey(self, m): self.y = self.nz(self.y - 1)

    def rmw(self, m, f):
        if m == 'acc':
            self.a = self.nz(f(self.a))
            return
        a = self.ea(m)
        v = self.read(a)
        self.write(a, v)         # the 6502's dummy write
        self.write(a, self.nz(f(v)))

    def op_inc(self, m): self.rmw(m, lambda v: v + 1)
    def op_dec(self, m): self.rmw(m, lambda v: v - 1)

    def op_asl(self, m):
        def f(v):
            self.setf(0x01, v & 0x80)
            return v << 1
        self.rmw(m, f)

    def op_lsr(self, m):
        def f(v):
            self.setf(0x01, v & 1)
            return v >> 1
        self.rmw(m, f)

    def op_rol(self, m):
        def f(v):
            c = self.fl(0x01)
            self.setf(0x01, v & 0x80)
            return (v << 1) | c
        self.rmw(m, f)

    def op_ror(self, m):
        def f(v):
            c = self.fl(0x01)
            self.setf(0x01, v & 1)
            return (v >> 1) | (c << 7)
        self.rmw(m, f)

    # ---- flow
    def branch(self, cond):
        off = self.read(self.pc)
        self.pc = (self.pc + 1) & 0xFFFF
        if cond:
            self.pc = (self.pc + (off - 256 if off & 0x80 else off)) & 0xFFFF

    def op_bpl(self, m): self.branch(not self.p & 0x80)
    def op_bmi(self, m): self.branch(self.p & 0x80)
    def op_bvc(self, m): self.branch(not self.p & 0x40)
    def op_bvs(self, m): self.branch(self.p & 0x40)
    def op_bcc(self, m): self.branch(not self.p & 0x01)
    def op_bcs(self, m): self.branch(self.p & 0x01)
    def op_bne(self, m): self.branch(not self.p & 0x02)
    def op_beq(self, m): self.branch(self.p & 0x02)

    def op_jmp(self, m):
        if m == 'abs':
            self.pc = self.rd16(self.pc)
        else:                    # (ind), with the page-wrap bug
            p = self.rd16(self.pc)
            lo = self.read(p)
            hi = self.read((p & 0xFF00) | ((p + 1) & 0xFF))
            self.pc = lo | (hi << 8)

    def op_jsr(self, m):
        t = self.rd16(self.pc)
        ret = (self.pc + 1) & 0xFFFF
        self.push(ret >> 8)
        self.push(ret)
        self.pc = t

    def op_rts(self, m):
        lo = self.pull()
        hi = self.pull()
        self.pc = ((lo | (hi << 8)) + 1) & 0xFFFF

    def op_rti(self, m):
        self.p = (self.pull() & 0xEF) | 0x20
        lo = self.pull()
        hi = self.pull()
        self.pc = lo | (hi << 8)

    def op_clc(self, m): self.setf(0x01, 0)
    def op_sec(self, m): self.setf(0x01, 1)
    def op_cli(self, m): self.setf(0x04, 0)
    def op_sei(self, m): self.setf(0x04, 1)
    def op_clv(self, m): self.setf(0x40, 0)
    def op_cld(self, m): self.setf(0x08, 0)
    def op_sed(self, m): self.setf(0x08, 1)
    def op_nop(self, m): pass

    def op_brk(self, m):
        raise RuntimeError("BRK at $%04X" % (self.pc - 1))


OPS = {}


def _ops():
    grp = {
        'lda': {0xA9: 'imm', 0xA5: 'zp', 0xB5: 'zpx', 0xAD: 'abs', 0xBD: 'abx', 0xB9: 'aby', 0xA1: 'izx', 0xB1: 'izy'},
        'ldx': {0xA2: 'imm', 0xA6: 'zp', 0xB6: 'zpy', 0xAE: 'abs', 0xBE: 'aby'},
        'ldy': {0xA0: 'imm', 0xA4: 'zp', 0xB4: 'zpx', 0xAC: 'abs', 0xBC: 'abx'},
        'sta': {0x85: 'zp', 0x95: 'zpx', 0x8D: 'abs', 0x9D: 'abx', 0x99: 'aby', 0x81: 'izx', 0x91: 'izy'},
        'stx': {0x86: 'zp', 0x96: 'zpy', 0x8E: 'abs'},
        'sty': {0x84: 'zp', 0x94: 'zpx', 0x8C: 'abs'},
        'adc': {0x69: 'imm', 0x65: 'zp', 0x75: 'zpx', 0x6D: 'abs', 0x7D: 'abx', 0x79: 'aby', 0x61: 'izx', 0x71: 'izy'},
        'sbc': {0xE9: 'imm', 0xE5: 'zp', 0xF5: 'zpx', 0xED: 'abs', 0xFD: 'abx', 0xF9: 'aby', 0xE1: 'izx', 0xF1: 'izy'},
        'and': {0x29: 'imm', 0x25: 'zp', 0x35: 'zpx', 0x2D: 'abs', 0x3D: 'abx', 0x39: 'aby', 0x21: 'izx', 0x31: 'izy'},
        'ora': {0x09: 'imm', 0x05: 'zp', 0x15: 'zpx', 0x0D: 'abs', 0x1D: 'abx', 0x19: 'aby', 0x01: 'izx', 0x11: 'izy'},
        'eor': {0x49: 'imm', 0x45: 'zp', 0x55: 'zpx', 0x4D: 'abs', 0x5D: 'abx', 0x59: 'aby', 0x41: 'izx', 0x51: 'izy'},
        'cmp': {0xC9: 'imm', 0xC5: 'zp', 0xD5: 'zpx', 0xCD: 'abs', 0xDD: 'abx', 0xD9: 'aby', 0xC1: 'izx', 0xD1: 'izy'},
        'cpx': {0xE0: 'imm', 0xE4: 'zp', 0xEC: 'abs'},
        'cpy': {0xC0: 'imm', 0xC4: 'zp', 0xCC: 'abs'},
        'bit': {0x24: 'zp', 0x2C: 'abs'},
        'inc': {0xE6: 'zp', 0xF6: 'zpx', 0xEE: 'abs', 0xFE: 'abx'},
        'dec': {0xC6: 'zp', 0xD6: 'zpx', 0xCE: 'abs', 0xDE: 'abx'},
        'asl': {0x0A: 'acc', 0x06: 'zp', 0x16: 'zpx', 0x0E: 'abs', 0x1E: 'abx'},
        'lsr': {0x4A: 'acc', 0x46: 'zp', 0x56: 'zpx', 0x4E: 'abs', 0x5E: 'abx'},
        'rol': {0x2A: 'acc', 0x26: 'zp', 0x36: 'zpx', 0x2E: 'abs', 0x3E: 'abx'},
        'ror': {0x6A: 'acc', 0x66: 'zp', 0x76: 'zpx', 0x6E: 'abs', 0x7E: 'abx'},
        'jmp': {0x4C: 'abs', 0x6C: 'ind'},
        'jsr': {0x20: 'abs'},
    }
    for name, d in grp.items():
        for op, mode in d.items():
            OPS[op] = (name, mode)
    for op, name in {0x10: 'bpl', 0x30: 'bmi', 0x50: 'bvc', 0x70: 'bvs', 0x90: 'bcc', 0xB0: 'bcs',
                     0xD0: 'bne', 0xF0: 'beq', 0x60: 'rts', 0x40: 'rti', 0x18: 'clc', 0x38: 'sec',
                     0x58: 'cli', 0x78: 'sei', 0xB8: 'clv', 0xD8: 'cld', 0xF8: 'sed', 0xEA: 'nop',
                     0x00: 'brk', 0xAA: 'tax', 0xA8: 'tay', 0x8A: 'txa', 0x98: 'tya', 0xBA: 'tsx',
                     0x9A: 'txs', 0x48: 'pha', 0x08: 'php', 0x68: 'pla', 0x28: 'plp', 0xE8: 'inx',
                     0xC8: 'iny', 0xCA: 'dex', 0x88: 'dey'}.items():
        OPS[op] = (name, None)


_ops()
