#!/usr/bin/env python3
"""Fan control patch builder for OUR app_tx2 build.

Build: 311 552 B, sha256 6ff8c9e5eadc98fb2dfb2dbd0f5ef0eb5ee011de617b69421e2f8285af59fdff
Anchors derived offline (docs/scanner-fan-control.md). The mechanism is an
adaptation of Mutumbo's approach for a different layout - his patchset is a
private reference, not part of this repository.

What the patch does (one word + cave; the vendor process remains the only
writer of pwm and the only source of the law):
  - the law at 0x279c0 is NOT bypassed. The hook goes INSIDE it, at 0x27a3c -
    the first word after `csel w0,w2,w1,ge`, where w0 already holds the duty
    in percent (40..100) and w3 = 0xff for the following `mul`. This is a
    classic inline hook: the cave replays the stolen word (`mov w1, #0x851f`)
    as its own last one and returns to 0x27a40. Returning to 0x27a3c itself
    would return into our own `b CAVE` - an endless loop and a watchdog,
    which is what this file is reminding about. The original then scales
    duty*255/100 itself and calls the pwm writer itself: exactly one call
    per tick, the same code as on stock;
  - in the cave 0x46930 (168 B of zeros on the last r-x page of the PT_LOAD,
    mapped, executable, no links to it) a byte mode is read from the tail
    .bss:
      not armed  -> stolen word + return to 0x27a40: the original recomputes
                    stock byte for byte;
      armed('E')-> S=native duty,
                    target = W + (S-FLOOR)*(TOP-W)/(TOP-FLOOR),
                    target = min(target, TOP, S),
                    cur chases target (up STEP_UP, down STEP_DOWN),
                    w0=cur, stolen word, return to 0x27a40.
    That is, OUR law is a rescaled vendor answer: on its floor (S=FLOOR) we
    are quieter by FLOOR-W, and at S=TOP we land exactly on TOP. The algebra
    gives ours <= S for any W, so the patch cannot end up louder than stock,
    and ours=TOP in the same place stock has it - the overheat protection
    is not moved.
  - the state lives in .bss -> zeroed by exec(): after an app_tx2 restart and
    after a reboot the behaviour = the factory curve until the manager arms
    it via /proc/<pid>/mem. want/cur are in duty PERCENT (not pwm): they are
    scaled by the original code, so there is no 0..255 table of ours in the
    cave.

Why the hook is not on `bl #0x279c0` (0x27b54): the function returns zero in
w0 (`mov w0,#0` at 0x27a54), while writing pwm itself - calling it and
reading its answer is impossible. The only place where the native duty still
lies in a register is 0x27a3c.

The script writes NOTHING to the device. The patched file (--out) is a
ready-made for a future persist; for the RAM rehearsal it prints metadata
(--json).

Checks: exact sha/length/anchor words; every encoded word is decoded by
capstone and printed (a build error = a crash, not a silent bytecode drift).
"""
import argparse, base64, hashlib, json, re, struct

BIN_FACTORY_SHA = '6ff8c9e5eadc98fb2dfb2dbd0f5ef0eb5ee011de617b69421e2f8285af59fdff'
BIN_FACTORY_LEN = 311_552

# --- anchors of our build ---
CURVE = 0x279C0          # the vendor's law function (input: w0=CPU°C, w1=girder°C)
CURVE_CALL = 0x27B54     # the only bl CURVE in the 1-Gz thread (check only)
WRITER = 0x28C10         # /dev/hwmon/pwm1 writer (w0 = pwm 0..255)
HOOK_AT = 0x27A3C        # stolen word: w0 here = duty %, w3 = 0xff
# The return goes to the NEXT word, and the cave replays the stolen one
# (`mov w1, #0x851f`) itself: returning to HOOK_AT itself would return into
# our own `b CAVE`, i.e. an endless loop and a watchdog.
RET_AT = HOOK_AT + 4     # 0x27a40: movk w1,#0x51eb,lsl #16
CAVE = 0x46930           # zero gap up to the rw segment's off 0x469D8
CAVE_END = 0x469D8
STATE = 0x9CFB00         # tail of .bss (the rw PT_LOAD ends at 0x9CFBD8)
ARM_MAGIC = 0x45         # 'E' at STATE+0 -> manual control
STEP_UP = 16             # duty %/tick up: overheat beats silence, but no jerk
STEP_DOWN = 8            # duty %/tick down: the retreat to silence stays quiet
FLOOR = 40               # floor of the law; cross-checked with ANCHORS below
TOP = 100                # ceiling of the law; same place where ours == S

# state: STATE+0 magic, +1 want (duty %), +2 cur (duty %)
ANCHORS = {              # vaddr == off in the first PT_LOAD of our PIE build
    CURVE_CALL:    0x97FFFF9B,   # bl #0x279c0
    CURVE:         0xA9BF7BFD,   # stp x29,x30,[sp,#-0x10]!
    CURVE + 0x10:  0x7100A43F,   # cmp w1,#41
    CURVE + 0x20:  0x528000C3,   # mov w3,#6
    CURVE + 0x40:  0x7100B01F,   # cmp w0,#44
    CURVE + 0x50:  0x52800143,   # mov w3,#10
    HOOK_AT:       0x5290A3E1,   # mov w1,#0x851f - w0 here = duty %, w3 = 0xff
    HOOK_AT + 8:   0x1B037C00,   # mul w0,w0,w3   - duty * 255
    HOOK_AT + 0x14: 0x94000470,  # bl #0x28c10    - the pwm writer stays with the vendor
}
STRINGS = {0x3ADC0: b'/dev/hwmon/pwm1', 0x3ADD0: b'/dev/hwmon/fan1_input'}

# condition codes (bcond/csel)
C_NE, C_HI, C_LT, C_LO = 0x1, 0x8, 0xB, 0x3


# ---------------------------------------------------------------- AArch64 encoders (32-bit data)
def enc_bl(addr, target):
    imm = (target - addr) // 4
    assert -(1 << 25) <= imm < (1 << 25)
    return 0x94000000 | (imm & 0x03FFFFFF)

def enc_b(addr, target):
    imm = (target - addr) // 4
    assert -(1 << 26) <= imm < (1 << 26)
    return 0x14000000 | (imm & 0x03FFFFFF)

def enc_bcond(addr, target, cond):
    imm = (target - addr) // 4
    assert -(1 << 18) <= imm < (1 << 18)
    return 0x54000000 | ((imm & 0x7FFFF) << 5) | cond

def enc_adrp(rd, addr, target):
    imm21 = ((target & ~0xFFF) - (addr & ~0xFFF)) >> 12
    assert -(1 << 20) <= imm21 < (1 << 20)
    u = imm21 & ((1 << 21) - 1)
    return 0x90000000 | ((u & 3) << 29) | (((u >> 2) & 0x7FFFF) << 5) | rd

def enc_ldrb(rt, rn, imm):                 # ldrb Rt, [Rn, #imm] (unsigned offset)
    assert 0 <= imm <= 0xFFF
    return 0x39400000 | (imm << 10) | (rn << 5) | rt

def enc_strb(rt, rn, imm):
    assert 0 <= imm <= 0xFFF
    return 0x39000000 | (imm << 10) | (rn << 5) | rt

def enc_add_imm(rd, rn, imm):              # add w..., #imm
    assert 0 <= imm <= 0xFFF
    return 0x11000000 | (imm << 10) | (rn << 5) | rd

def enc_sub_imm32(rd, rn, imm):            # sub w<rd>, w<rn>, #imm
    assert 0 <= imm <= 0xFFF
    return 0x51000000 | (imm << 10) | (rn << 5) | rd

def enc_sub_reg32(rd, rn, rm):             # sub w..., w..., w... (no flags)
    return 0x4B000000 | (rm << 16) | (rn << 5) | rd

def enc_add_reg(rd, rn, rm):               # add w<rd>, w<rn>, w<rm>
    return 0x0B000000 | (rm << 16) | (rn << 5) | rd

def enc_mul(rd, rn, rm):                   # mul w<rd>, w<rn>, w<rm> (madd, ra=xzr)
    return 0x1B007C00 | (rm << 16) | (rn << 5) | rd

def enc_cmp_reg(rn, rm):                   # cmp w<rn>, w<rm>  (subs wzr)
    return 0x6B00001F | (rm << 16) | (rn << 5)

def enc_cmp_imm(rn, imm):                  # cmp w<rn>, #imm
    assert 0 <= imm <= 0xFFF
    return 0x7100001F | (imm << 10) | (rn << 5)

def enc_csel(rd, rn, rm, cond):            # csel w..., w..., w..., <cond>
    return 0x1A800000 | (rm << 16) | (cond << 12) | (rn << 5) | rd

def enc_mov_imm(rd, imm):                  # mov w<rd>, #imm  (movz, hw=0)
    assert 0 <= imm <= 0xFFFF
    return 0x52800000 | (imm << 5) | rd

def enc_mov_reg(rd, rm):                   # mov w<rd>, w<rm>  (orr of wzr)
    return 0x2A0003E0 | (rm << 16) | rd

def enc_udiv(rd, rn, rm):                  # udiv w<rd>, w<rn>, w<rm> (sf=0!)
    return 0x1AC00800 | (rm << 16) | (rn << 5) | rd


def ours_pct(stock, want):
    """Our duty in percent of the native S and the setpoint W - the cave's
    model in integers.

    At the floor of the law (S=FLOOR) - exactly W, at the ceiling (S=TOP) -
    exactly TOP, a straight line between. min(..., S) turns the property "we
    are not louder than stock" from an argument into a machine: even if the
    setpoint is set above FLOOR, the patch does not get dumber than the
    vendor, it just catches up with it. d is computed by unsigned rules, as
    in the cave: S outside [FLOOR, TOP] (which the law never outputs)
    saturates, and min(target, S) leaves us exactly the vendor's answer.
    Everything rounds down; the byte simulator checks this against every
    input.
    """
    d = (stock - FLOOR) & 0xFFFFFFFF
    if d > TOP - FLOOR:
        d = TOP - FLOOR
    t = want + d * (TOP - want) // (TOP - FLOOR)
    return min(t, TOP, stock)


def build_cave():
    """The cave's program. Entry point 0x27a3c: w0 = law duty in %, w3 = 0xff.

    w3 is a LIVE register: the original sets it at 0x27a34 and reads it in
    `mul w0,w0,w3` at 0x27a44, so no cave instruction may write it (checked
    in verify_disasm). Free are x16/x17 (scratch AAPCS64) and w1/w2/w4/w5:
    w1 is overwritten by the first instruction after the return anyway, and
    w2/w4 are dead by this point. There are no nested calls - neither the
    stack nor x30 are touched, and it is still the vendor who calls the pwm
    writer, once per tick.

    Labels resolve in a second pass; every element is a function of the
    address, so that PC-relative instructions encode at their own place.
    """
    so = STATE & 0xFFF
    prog = [
        # state in the .bss tail: +0 magic, +1 want, +2 cur (both in percent)
        ('w', lambda a: enc_adrp(16, a, STATE),        'adrp x16, #STATE_PAGE'),
        ('w', lambda a: enc_ldrb(17, 16, so),          f'ldrb w17, [x16, #{so:#x}]'),
        ('w', lambda a: enc_cmp_imm(17, ARM_MAGIC),    f'cmp  w17, #{ARM_MAGIC:#x}'),
        ('l', lambda a, L: enc_bcond(a, L['stock'], C_NE), 'b.ne stock'),
        ('w', lambda a: enc_ldrb(1, 16, so + 1),       f'ldrb w1, [x16, #{so + 1:#x}]'),
        ('w', lambda a: enc_ldrb(2, 16, so + 2),       f'ldrb w2, [x16, #{so + 2:#x}]'),
        # target = W + (S - FLOOR) * (TOP - W) / (TOP - FLOOR)
        # d = S - FLOOR saturated to SPAN (unsigned, like in hardware): S
        # below the floor or above the law's ceiling -> d=SPAN, and
        # min(target, S) below returns exactly the vendor's answer. On a
        # garbage input we are not quieter than stock, but equal to stock.
        ('w', lambda a: enc_sub_imm32(4, 0, FLOOR),    f'sub  w4, w0, #{FLOOR}'),
        ('w', lambda a: enc_mov_imm(5, TOP - FLOOR),   f'mov  w5, #{TOP - FLOOR}'),
        ('w', lambda a: enc_cmp_reg(4, 5),             'cmp  w4, w5'),
        ('w', lambda a: enc_csel(4, 5, 4, C_HI),       'csel w4, w5, w4, hi'),
        ('w', lambda a: enc_mov_imm(5, TOP),           f'mov  w5, #{TOP}'),
        ('w', lambda a: enc_sub_reg32(5, 5, 1),        'sub  w5, w5, w1'),
        ('w', lambda a: enc_mul(4, 4, 5),              'mul  w4, w4, w5'),
        ('w', lambda a: enc_mov_imm(5, TOP - FLOOR),   f'mov  w5, #{TOP - FLOOR}'),
        ('w', lambda a: enc_udiv(4, 4, 5),             'udiv w4, w4, w5'),
        ('w', lambda a: enc_add_reg(4, 1, 4),          'add  w4, w1, w4'),
        # target = min(target, TOP): garbage over the ceiling does not pass
        ('w', lambda a: enc_mov_imm(5, TOP),           f'mov  w5, #{TOP}'),
        ('w', lambda a: enc_cmp_reg(4, 5),             'cmp  w4, w5'),
        ('w', lambda a: enc_csel(4, 5, 4, C_HI),       'csel w4, w5, w4, hi'),
        # target = min(target, S): quieter than stock or at it, never louder
        ('w', lambda a: enc_cmp_reg(4, 0),             'cmp  w4, w0'),
        ('w', lambda a: enc_csel(4, 0, 4, C_HI),       'csel w4, w0, w4, hi'),
        # ramp: up STEP_UP (overheat beats silence), down STEP_DOWN
        ('w', lambda a: enc_cmp_reg(4, 2),             'cmp  w4, w2'),
        ('l', lambda a, L: enc_bcond(a, L['down'], C_LT), 'b.lt down'),
        ('w', lambda a: enc_sub_reg32(5, 4, 2),        'sub  w5, w4, w2'),
        ('w', lambda a: enc_cmp_imm(5, STEP_UP),       f'cmp  w5, #{STEP_UP}'),
        ('w', lambda a: enc_add_imm(5, 2, STEP_UP),    f'add  w5, w2, #{STEP_UP}'),
        ('w', lambda a: enc_csel(2, 5, 4, C_HI),       'csel w2, w5, w4, hi'),
        ('l', lambda a, L: enc_b(a, L['done']),        'b    done'),
        ('lbl', 'down', None),
        ('w', lambda a: enc_sub_reg32(5, 2, 4),        'sub  w5, w2, w4'),
        ('w', lambda a: enc_cmp_imm(5, STEP_DOWN),     f'cmp  w5, #{STEP_DOWN}'),
        ('w', lambda a: enc_sub_imm32(5, 2, STEP_DOWN), f'sub  w5, w2, #{STEP_DOWN}'),
        ('w', lambda a: enc_csel(2, 5, 4, C_HI),       'csel w2, w5, w4, hi'),
        ('lbl', 'done', None),
        ('w', lambda a: enc_strb(2, 16, so + 2),       f'strb w2, [x16, #{so + 2:#x}]'),
        ('w', lambda a: enc_mov_reg(0, 2),             'mov  w0, w2'),
        ('l', lambda a, L: enc_b(a, L['tail']),        'b    tail'),
        ('lbl', 'stock', None),
        ('l', lambda a, L: enc_b(a, L['tail']),        'b    tail'),
        ('lbl', 'tail', None),
        # the stolen word 0x27a3c verbatim from the image (ANCHORS checked
        # before the patch): without it a return to 0x27a40 would have
        # dropped the magic constant /100
        ('w', lambda a: ANCHORS[HOOK_AT],              'mov  w1, #0x851f'),
        ('l', lambda a, L: enc_b(a, RET_AT),           'b    RET'),
    ]
    labels, addr = {}, CAVE
    for it in prog:
        if it[0] == 'lbl':
            labels[it[1]] = addr
        else:
            addr += 4
    out, words = bytearray(), []
    pc = CAVE
    for kind, f, note in prog:
        if kind == 'lbl':
            continue
        w = f(pc, labels) if kind == 'l' else f(pc)
        words.append((pc, w, note or ''))
        out += struct.pack('<I', w)
        pc += 4
    assert len(out) <= CAVE_END - CAVE, f'code did not fit in the cave: {len(out)} > {CAVE_END - CAVE}'
    return bytes(out), words


# --- byte simulator of the cave ----------------------------------------------
#
# ours_pct() is a model, the cave is machine code. So that the model does not
# become a legend, here is a tiny interpreter of exactly the A64 subset that
# the builder ever emits: it executes the very words that will land in the
# image, and on every (stock, want, cur) it must give the same number as
# ours_pct plus ramp. An unknown mnemonic - a crash, not a silent skip.
_CONDS = {
    'eq': lambda f: f['z'],
    'ne': lambda f: not f['z'],
    'hs': lambda f: f['c'],
    'lo': lambda f: not f['c'],
    'hi': lambda f: f['c'] and not f['z'],
    'ls': lambda f: not (f['c'] and not f['z']),
    'lt': lambda f: f['n'] != f['v'],
    'ge': lambda f: f['n'] == f['v'],
    'gt': lambda f: not f['z'] and f['n'] == f['v'],
    'le': lambda f: f['z'] or f['n'] != f['v'],
}

_M_IMM = re.compile(r'^(w|x)(\d+), #([0-9a-fx]+)$')
_M_LD = re.compile(r'^w(\d+), \[x(\d+), #([0-9a-fx]+)\]$')
_M_OP3 = re.compile(r'^(w|x)(\d+), (w|x)(\d+), (#)?(.+)$')
_M_CSEL = re.compile(r'^w(\d+), (w\d+|wzr), (w\d+|wzr), (\w+)$')


def _imm(tok):
    t = tok.strip().lstrip('#')
    return int(t, 16) if t[:2].lower() == '0x' else int(t)


def _reg(tok):
    tok = tok.strip()
    return int(tok[1:])


def _val(tok, r):
    """Value of a register operand: wzr/xzr is zero, not register number 0."""
    tok = tok.strip()
    if tok in ('wzr', 'xzr'):
        return 0
    return r[int(tok[1:])]


def _flags_sub(a, b):
    """SUBS/CMP flags on 32 bits: a - b."""
    a &= 0xFFFFFFFF
    b &= 0xFFFFFFFF
    r = (a - b) & 0xFFFFFFFF
    a32 = a - (1 << 32) if a >> 31 else a
    b32 = b - (1 << 32) if b >> 31 else b
    return {'n': bool(r >> 31), 'z': r == 0, 'c': a >= b,
            'v': not -(1 << 31) <= a32 - b32 < (1 << 31)}


def decode_cave(words):
    """{address: (mnemonic, op_str)} over the builder's words; capstone, not memory."""
    import capstone
    md = capstone.Cs(capstone.CS_ARCH_ARM64, capstone.CS_MODE_LITTLE_ENDIAN)
    at = {}
    for addr, word, _ in words:
        got = list(md.disasm(struct.pack('<I', word), addr))
        if len(got) != 1:
            raise SystemExit(f'{addr:#x}: word {word:#010x} is not one instruction')
        at[addr] = (got[0].mnemonic, got[0].op_str)
    return at


def sim_cave(at, mem, stock, pc=CAVE, max_steps=64):
    """One tick of the cave: w0 = stock, mem - the state bytes. Returns w0.

    mem is a dict address -> byte (exactly the three needed bytes + whatever
    strb touches). Any b outside the cave is a return into the vendor's
    original code.
    """
    r = [0] * 31
    r[0] = stock & 0xFFFFFFFF
    flags = {'n': False, 'z': False, 'c': False, 'v': False}
    for _ in range(max_steps):
        m, ops = at[pc]
        pc += 4                      # branches move pc themselves
        if m == 'adrp':
            mm = _M_IMM.match(ops)
            r[_reg('w' + mm.group(2))] = _imm(mm.group(3))
        elif m == 'ldrb':
            mm = _M_LD.match(ops)
            r[int(mm.group(1))] = mem.get(
                r[int(mm.group(2))] + _imm(mm.group(3)), 0) & 0xFF
        elif m == 'strb':
            mm = _M_LD.match(ops)
            mem[r[int(mm.group(2))] + _imm(mm.group(3))] = \
                r[int(mm.group(1))] & 0xFF
        elif m == 'mov':
            mm = _M_IMM.match(ops)
            if mm:
                r[int(mm.group(2))] = _imm(mm.group(3)) & 0xFFFFFFFF
            else:
                r[_reg(ops.split(',')[0])] = _val(ops.split(',')[1], r)
        elif m in ('sub', 'add', 'mul', 'udiv'):
            mm = _M_OP3.match(ops)
            if not mm:
                raise SystemExit(f'{pc:#x}: {m} {ops}: the simulator does not know this')
            rd, rn = int(mm.group(2)), int(mm.group(4))
            rhs = _imm(mm.group(6)) if mm.group(5) else _val(mm.group(6), r)
            a, b = r[rn], rhs
            v = {'sub': a - b, 'add': a + b, 'mul': a * b,
                 'udiv': 0 if b == 0 else a // b}[m]
            r[rd] = v & 0xFFFFFFFF
        elif m == 'cmp':
            rn = int(ops.split(',')[0].strip()[1:])
            t = ops.split(',')[1].strip()
            rhs = _imm(t) if t.startswith('#') else _val(t, r)
            flags = _flags_sub(r[rn], rhs)
        elif m == 'csel':
            mm = _M_CSEL.match(ops)
            if not mm:
                raise SystemExit(f'{pc:#x}: csel {ops}: cannot parse')
            rd, rn, rm, cond = int(mm.group(1)), _val(mm.group(2), r), \
                _val(mm.group(3), r), mm.group(4)
            if cond not in _CONDS:
                raise SystemExit(f'{pc:#x}: condition {cond} not parsed')
            r[rd] = rn if _CONDS[cond](flags) else rm
        elif m == 'b':
            tgt = _imm(ops)
            if tgt not in at:
                return r[0] & 0xFFFFFFFF      # return into the vendor's code
            pc = tgt
        elif m.startswith('b.'):
            cond = m[2:]
            if cond not in _CONDS:
                raise SystemExit(f'{pc:#x}: condition {cond} not parsed')
            if _CONDS[cond](flags):
                pc = _imm(ops)
        else:
            raise SystemExit(f'{pc:#x}: {m} not implemented in the simulator')
    raise SystemExit(f'the cave did not return within {max_steps} steps')


def ramp_next(cur, target):
    """The exact chase model: up STEP_UP, down STEP_DOWN."""
    if target > cur:
        return min(cur + STEP_UP, target)
    if target < cur:
        return max(cur - STEP_DOWN, target)
    return cur


def check_cave(cave, words, deep=False):
    """The cave's properties over the whole domain - on bytes, not the model.

      P0 disarmed: w0 passes byte for byte, state untouched;
      P1 armed: w0 == ramp_next(cur, ours_pct(stock, want)) and cur in
         memory matches w0 - i.e. the bytes do the model, not something
         resembling it;
      P2 convergence: from any cur the cave reaches ours_pct(S, W) and stands
         there, and nowhere goes past stock;
      P3 ceiling and floor: ours(S=TOP)=TOP in the same place where the law
         has 100 %, and ours(S=FLOOR)=W - the overheat protection is not
         moved, the silence is exactly that;
      P4 ours(S) is non-decreasing in S where the law ever is;
      P5 outside [FLOOR, TOP] (the law never outputs that) we are exactly stock.
    """
    at = decode_cave(words)
    runs = 0
    curs = list(range(0, 256)) if deep else (0, 25, 40, 50, 75, 100, 200, 255)
    wants = list(range(0, 101)) if deep else (0, 1, 20, 25, 39, 40, 41, 60,
                                              99, 100)
    for armed in (0, ARM_MAGIC):
        for stock in range(0, 256):
            for want in wants:
                for cur in curs:
                    mem = {STATE: armed, STATE + 1: want, STATE + 2: cur}
                    got = sim_cave(at, mem, stock)
                    runs += 1
                    if armed != ARM_MAGIC:
                        if got != stock or mem != {STATE: 0, STATE + 1: want,
                                                   STATE + 2: cur}:
                            raise SystemExit(
                                f'disarmed path broken: stock={stock} '
                                f'want={want} cur={cur} -> {got} {mem}')
                        continue
                    want_pct = ours_pct(stock, want)
                    exp = ramp_next(cur, want_pct)
                    if got != exp or mem.get(STATE + 2) != got:
                        raise SystemExit(
                            f'P1: stock={stock} want={want} cur={cur}: bytes '
                            f'give {got}, model {exp} (cur in memory '
                            f'{mem.get(STATE + 2)})')
    for want in range(0, FLOOR + 1):
        if ours_pct(FLOOR, want) != want:
            raise SystemExit(f'P3: floor S={FLOOR} gives {ours_pct(FLOOR, want)}, '
                             f'not {want}')
        if ours_pct(TOP, want) != TOP:
            raise SystemExit(f'P3: ceiling S={TOP} gives {ours_pct(TOP, want)}, '
                             f'not {TOP} - protection moved')
    for want in range(0, 101):
        prev = -1
        for s in range(0, 256):
            v = ours_pct(s, want)
            if v > min(s, TOP):
                raise SystemExit(f'P2: S={s} W={want} -> {v} louder than stock')
            if (s < FLOOR or s > TOP) and v != min(s, TOP):
                raise SystemExit(f'P5: S={s} W={want} outside the law, but we '
                                 f'are quieter than stock: {v} != {min(s, TOP)}')
            if FLOOR <= s <= TOP:
                # monotonicity only where the law ever is: below FLOOR the
                # answer is saturated (S below the floor is an accident, not
                # an operating mode)
                if v < prev:
                    raise SystemExit(f'P4: ours decreases at S={s} (W={want})')
                prev = v
            else:
                prev = -1
            # convergence from any real cur
            cur = min(s, TOP)
            for _ in range(40):
                cur = ramp_next(cur, v)
            if cur != v:
                raise SystemExit(f'P2: S={s} W={want} did not converge: {cur} != {v}')
    print(f'cave properties: {runs} byte runs, P0..P5 done')


def _norm_asm(s):
    """`#0x64` and `#100` are the same operand; to match a note with the disasm
    we normalise numbers to int, commas and extra spaces to one shape."""
    out = []
    for tok in s.replace(',', ' ').split():
        if tok.startswith('#'):
            try:
                out.append(str(int(tok[1:], 0)))
                continue
            except ValueError:
                pass        # the note is about a name, not a number: compare as is
        out.append(tok)
    return ' '.join(out)


def verify_disasm(words, cave):
    """The build does not count as built until capstone reads it back."""
    import capstone
    md = capstone.Cs(capstone.CS_ARCH_ARM64, capstone.CS_MODE_LITTLE_ENDIAN)
    got = list(md.disasm(cave, CAVE))
    if len(got) != len(words):
        raise SystemExit(f'disasm: {len(got)} instructions instead of {len(words)}')
    print(f'cave {CAVE:#x}: {len(cave)} B, {len(words)} instructions (limit '
          f'{(CAVE_END - CAVE) // 4}):')
    LABELED = ('stock', 'down', 'done', 'tail', 'RET', 'STATE_PAGE')
    for (addr, w, note), ins in zip(words, got):
        assert addr == ins.address and struct.pack('<I', w) == ins.bytes, \
            f'address/byte mismatch at {addr:#x}'
        # a note is a claim about the meaning of the word, not a signature:
        # we match it with what actually decoded (that is how a swapped
        # operand in cmp, which dropped the clamp the opposite way, was caught)
        if note.strip() and not any(l in note for l in LABELED):
            assert _norm_asm(note) == _norm_asm(f'{ins.mnemonic} {ins.op_str}'), \
                (f'{addr:#x}: intended "{note.strip()}", bytes are '
                 f'"{ins.mnemonic} {ins.op_str}"')
        print(f'  {addr:08x}: {ins.bytes.hex()}  {ins.mnemonic:8s} {ins.op_str}')
    # spot semantic checks over the disassembled text: the state load, the
    # magic split and both clamps live in these lines, and the udiv width in
    # them matters (a 64-bit udiv would read the high bits of x4)
    so = STATE & 0xFFF
    text = ' '.join(f'{i.mnemonic} {i.op_str}' for i in got)
    for must in (f'adrp x16, #{STATE & ~0xFFF:#x}',
                 f'ldrb w17, [x16, #{so:#x}]',
                 f'ldrb w1, [x16, #{so + 1:#x}]',
                 f'ldrb w2, [x16, #{so + 2:#x}]',
                 f'strb w2, [x16, #{so + 2:#x}]',
                 'cmp w17, #0x45', 'b.ne',
                 f'sub w4, w0, #{FLOOR:#x}',
                 f'mov w5, #{TOP - FLOOR:#x}', 'cmp w4, w5',
                 'csel w4, w5, w4, hi', 'sub w5, w5, w1',
                 'mul w4, w4, w5', 'udiv w4, w4, w5', 'add w4, w1, w4',
                 'csel w4, w0, w4, hi', 'mov w0, w2'):
        assert must in text, f'the disasm lacks {must!r}'
    assert 'eor' not in text, 'an eor grew in place of sub (wrong base opcode)'
    # the cave calls neither the vendor's curve nor the pwm writer: it only
    # changes the number in w0 and returns, and pwm is still written by the
    # original code
    for banned in ('bl ', 'bl\t', 'stp', 'ldp', 'sp', 'x30', 'w3'):
        assert banned not in text, f'the cave touches {banned!r}: {text}'
    # registers: we write only scratch and w0. w3 lives across the hook point
    # (0xff for `mul w0,w0,w3`), x30/sp are not needed at all, the adrp
    # base register is not overwritten
    writable = {'x0', 'w0', 'x16', 'x17', 'w17', 'w1', 'w2', 'w4', 'w5'}
    not_a_dest = ('b', 'bl', 'blr', 'br', 'ret', 'cbz', 'cbnz', 'tbz', 'tbnz',
                  'cmp', 'cmn', 'tst', 'str', 'strb', 'stp', 'stur')
    seen_adrp = False
    for i in got:
        dst = i.op_str.split(',')[0].strip()
        if i.mnemonic in not_a_dest or dst.startswith('#'):
            continue    # branches and comparisons do not write registers
        assert dst in writable, \
            f'{i.address:#x}: {i.mnemonic} {i.op_str} writes {dst} (not scratch)'
        if i.mnemonic == 'adrp' and dst == 'x16':
            seen_adrp = True
            continue
        if seen_adrp:
            assert dst not in ('x16', 'w16'), \
                f'{i.address:#x}: {i.mnemonic} {i.op_str} - clobbers the base x16'
    assert seen_adrp, 'no adrp x16: nothing to address the state with'


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--bin', default=r'C:\Users\LeX\AppData\Local\Temp\opencode\app_tx2')
    ap.add_argument('--out', help='patched image file (for a future persist)')
    ap.add_argument('--json', help='metadata for the rehearsal (cave/hook/state/addresses)')
    ap.add_argument('--table', action='store_true',
                    help='print ours(S) at several setpoints')
    ap.add_argument('--deep', action='store_true',
                    help='run the cave properties over the full cur/want domain')
    args = ap.parse_args()

    data = open(args.bin, 'rb').read()
    sha = hashlib.sha256(data).hexdigest()
    if len(data) != BIN_FACTORY_LEN or sha != BIN_FACTORY_SHA:
        raise SystemExit(f'INPUT IS NOT OUR FACTORY BUILD: len={len(data)} sha={sha}')
    for off, want in ANCHORS.items():
        got = struct.unpack_from('<I', data, off)[0]
        if got != want:
            raise SystemExit(f'anchor {off:#x}: {got:#010x} != {want:#010x}')
    for off, s in STRINGS.items():
        if data[off:off + len(s) + 1] != s + b'\x00':
            raise SystemExit(f'string {off:#x}: {data[off:off + len(s) + 1]!r}')
    gap = data[CAVE:CAVE_END]
    if any(gap):
        raise SystemExit(f'cave {CAVE:#x} is not zero')
    print(f'anchors ok: sha {sha[:12]}…, {len(ANCHORS)} words, cave {len(gap)} B zero')

    cave, words = build_cave()
    verify_disasm(words, cave)
    check_cave(cave, words)
    if args.table:
        print('\nS=native duty -> ours (integers, as in the cave):')
        for w in (0, 15, 20, 25, 30, FLOOR):
            row = [ours_pct(s, w) for s in range(FLOOR, TOP + 1, 5)]
            print(f'  W={w:3d}: ' + ' '.join(f'{v:3d}' for v in row) +
                  f'   (S={FLOOR}..{TOP} step 5)')

    hook = enc_b(HOOK_AT, CAVE)
    print(f'hook {HOOK_AT:#x}: {ANCHORS[HOOK_AT]:#010x} -> {hook:#010x} '
          f'(b {CAVE:#x}); the curve call site {CURVE_CALL:#x} untouched')

    patched = bytearray(data)
    patched[CAVE:CAVE + len(cave)] = cave
    patched[HOOK_AT:HOOK_AT + 4] = struct.pack('<I', hook)
    patched_sha = hashlib.sha256(bytes(patched)).hexdigest()
    if args.out:
        open(args.out, 'wb').write(bytes(patched))
        print(f'patched image: {args.out} sha {patched_sha}')

    if args.json:
        json.dump({
            'factory_sha': sha, 'factory_len': len(data),
            'cave_addr': CAVE, 'cave_b64': base64.b64encode(cave).decode(),
            'hook_addr': HOOK_AT, 'hook_word': hook,
            'hook_factory': ANCHORS[HOOK_AT],
            'state_addr': STATE, 'arm_magic': ARM_MAGIC,
            'step_up': STEP_UP, 'step_down': STEP_DOWN,
            'floor': FLOOR, 'top': TOP,
            'patched_sha': patched_sha if args.out else None,
        }, open(args.json, 'w'), indent=1)
        print(f'metadata: {args.json}')


if __name__ == '__main__':
    main()
