"""The vendor's fan law: read out of the bytes, checked against the card.

The Silent Fan card draws "the stock law versus ours", so the stock side cannot
come from a recollection of one warm afternoon. It comes from 0x279c0 of the
factory app_tx2 - the only writer of /dev/hwmon/pwm1, and the function the
module's hook word diverts - whose body is short enough to state exactly: two
temperatures in as signed bytes, one straight ramp per temperature, the higher
one scaled to pwm.

    python tools/fan_curve_re.py [image]            print the curve as numbers
    python tools/fan_curve_re.py --check [image]    fail if src/manager.c
                                                    disagrees with the bytes

--check is the reason this file is in tools/: the card prints the law's own
constants (FAN_LAW_* in src/manager.c) on its axis labels, and a card that
describes firmware it no longer runs is worse than no card. The same rule the
patch follows - refuse a build you were not calibrated against - applied to a
drawing.

--check also settles the promise the card makes about OUR law. The module
rescales the duty above rather than replacing it, so two things have to hold for
every input, not only for the temperatures seen on one afternoon: ours never
asks for more than the vendor does, and ours reaches the vendor's plateau at the
vendor's own degree. Those are proved here over the whole range, with the
builder's own arithmetic (tools/fan_patch_build.py, the code that emits the
cave), so the proof is about the bytes that ship and not about a second
implementation of the idea.
"""
import hashlib
import re
import sys
from pathlib import Path

from capstone import CS_ARCH_ARM64, CS_MODE_ARM, Cs

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import fan_patch_build as build       # noqa: E402  the cave is the law's mirror

BIN_FACTORY_SHA = '6ff8c9e5eadc98fb2dfb2dbd0f5ef0eb5ee011de617b69421e2f8285af59fdff'
CURVE = 0x279C0          # the duty the law asks for, from two temperatures
CURVE_END = 0x27A5C      # its `ret`
HOOK_SITE = 0x27A3C      # INSIDE the law: the word after the max of the probes
HOOK_FACTORY = 0x5290A3E1    # mov w1, #0x851f: the first half of a 32-bit probe
WRITER = 0x28C10         # the vendor's own write to /dev/hwmon/pwm1
DEFAULT_IMAGE = Path(r'C:\Users\LeX\AppData\Local\Temp\app_tx2_orig')
MANAGER = HERE.parent / 'src' / 'manager.c'

# the shape of the two ramps, in the order the code reaches them:
#   cmp <probe>, #hi   the last degree of the ramp, above it the plateau
#   mov <duty>,  #top  the plateau
#   sub <probe>, #lo   the first degree of the ramp
#   mov <k>,     #step the duty each degree is worth
#   mov <duty>,  #floor what a cold machine is asked for
#   cmp <chk>,   #span how many degrees the ramp covers
RAMP = ['cmp', 'mov', 'sub', 'mov', 'mov', 'cmp']
RAMP_KEYS = ['hi', 'top', 'lo', 'step', 'floor', 'span']


def disasm(data, lo, hi):
    md = Cs(CS_ARCH_ARM64, CS_MODE_ARM)
    md.detail = True
    return list(md.disasm(data[lo:hi], lo))


def imm(word):
    return int(word.strip().lstrip('#'), 0)


def ramps(ins):
    """The two ramp blocks, as {'B': {...}, 'A': {...}} in arrival order.

    probe B (the second temperature, w1) is decided first, probe A
    (thermal_zone0, w0) second; each block is the six instructions above."""
    ops = []
    for i in ins:
        parts = [p.strip() for p in i.op_str.split(',')]
        if i.mnemonic in ('cmp', 'mov', 'sub') and parts[-1].startswith('#'):
            ops.append((i, i.mnemonic, parts[0], imm(parts[-1])))

    out, k = {}, 0
    for name in ('B', 'A'):
        block = ops[k:k + len(RAMP)]
        if [b[1] for b in block] != RAMP:
            raise SystemExit(f'ramp {name}: the law is not the shape this tool '
                             f'knows ({[b[1] for b in block]})')
        ramp = dict(zip(RAMP_KEYS, (b[3] for b in block)))
        ramp['probe'] = block[0][2]
        ramp['at'] = block[0][0].address
        # the plateau must begin where the ramp ends, or the branch below
        # would read a comparison that has nothing to do with a temperature
        if ramp['hi'] != ramp['lo'] + ramp['span'] - 1:
            raise SystemExit(f'ramp {name}: cmp #{ramp["hi"]} does not close '
                             f'the ramp starting at #{ramp["lo"]} of span '
                             f'{ramp["span"]}')
        out[name] = ramp
        k += len(RAMP)
    return out


def reg_const(ins, before, reg):
    """The constant a register holds at `before`, walking back from it.

    A 32-bit constant arrives as `mov w1, #0x851f` plus
    `movk w1, #0x51eb, lsl #16`, so both halves are needed; the walk stops at
    a load or a computed write, because behind those the same name carries a
    different value."""
    val = 0
    for i in reversed(ins[:before]):
        parts = [p.strip() for p in i.op_str.split(',')]
        if parts[0] != reg:
            continue
        if i.mnemonic == 'mov':
            return val | imm(parts[1])
        if i.mnemonic == 'movk':
            shift = imm(parts[2].split('#')[-1]) if len(parts) > 2 else 0
            val |= imm(parts[1]) << shift
        elif i.mnemonic in ('mul', 'add', 'madd') or i.mnemonic.startswith('ld'):
            break
    raise SystemExit(f'{reg} is not a constant before {ins[before].address:#x}')


def scale(data, ins):
    """The duty -> pwm scale: a multiply by a constant and a division that
    capstone shows as a magic multiply. Both are verified, not assumed - the
    divide is replayed over every duty the law can ask for."""
    u = [i for i in ins if i.mnemonic == 'umull']
    if len(u) != 1:
        raise SystemExit('the duty-to-pwm scaling is not one magic multiply')
    ku = ins.index(u[0])
    muls = [i for i in ins[:ku] if i.mnemonic == 'mul']
    # the law multiplies by 6 and by 10 on the way to the duty; the scaling
    # multiply is the one the magic multiply consumes, i.e. the one right
    # before it - the other two are inside the ramps
    if not muls or ins.index(muls[-1]) != ku - 1:
        raise SystemExit('the magic multiply does not follow a single multiply')
    km = ins.index(muls[-1])
    duty_mul = reg_const(ins, km, muls[0].op_str.split(',')[-1].strip())
    magic = reg_const(ins, ku, u[0].op_str.split(',')[-1].strip())
    shifts = [i for i in ins[ku:] if i.mnemonic == 'lsr']
    if len(shifts) != 1:
        raise SystemExit('the magic multiply is not followed by one shift')
    bits = imm(shifts[0].op_str.split(',')[-1])

    # prove the magic divide before trusting the "100" it stands for
    for x in range(0, 100 * duty_mul + 1):
        if (x * magic) >> bits != x // 100:
            raise SystemExit(f'the magic at {u[0].address:#x} is not a divide by 100')
    return duty_mul, 100


def ours_law(build, law, idle):
    """The module's law, proved against the vendor's over the whole range.

    `ours_pct` is the builder's - the arithmetic the cave executes - so what is
    proved here is the thing that ships, not a second idea of it. Four
    properties, for every duty the vendor's law can name and every idle duty the
    module could be armed at:

      ours <= stock                     the switch can only ever ask for less air
      stock < floor:  ours == stock     below the floor there is nothing to scale
      stock == floor: ours == idle      the one degree the module owns outright
      stock >= top:   ours == top       parity is a degree, not a hope

    plus monotone over the duties the law can actually produce. It can produce
    none below the floor - each probe is clamped up to it before the max of the
    two is taken - which is why the line below the floor is a fail-safe (an
    unexpected duty passes through untouched) and not a step the machine could
    ever hear; monotonicity is therefore required from the floor up.

    The return is the widest gap at the idle duty the card arms with, which is
    the sentence the card's legend stands behind.
    """
    floor, top = law['A']['floor'], law['A']['top']
    worst = 0
    for w in range(0, floor + 1):
        prev = None
        for s in range(0, top + 1):
            o = build.ours_pct(s, w)
            if o > s:
                raise SystemExit(f'ours(w={w}) asks {o} where the vendor asks '
                                 f'{s}: the switch would outrun the law')
            if s < floor:
                if o != s:
                    raise SystemExit(f'ours(w={w}) changed a duty ({s}) below '
                                     f'the floor of {floor} it does not touch')
                continue
            if s == floor and o != w:
                raise SystemExit(f'ours(w={w}) gives {o} at the floor, not the '
                                 f'idle duty it is named for')
            if s >= top and o != top:
                raise SystemExit(f'ours(w={w}) gives {o} at the plateau: the '
                                 f'machine would sit below full speed while '
                                 f'the vendor asks for it')
            if prev is not None and o < prev:
                raise SystemExit(f'ours(w={w}) is not monotone at {s}')
            prev = o
            if w == idle:
                worst = max(worst, s - o)
    return worst


def check(image, manager):
    data = image.read_bytes()
    sha = hashlib.sha256(data).hexdigest()
    if sha != BIN_FACTORY_SHA:
        raise SystemExit(f'{image} is not the factory build this card is '
                         f'calibrated against: {sha}')
    ins = disasm(data, CURVE, CURVE_END + 4)
    law = ramps(ins)
    duty_mul, duty_div = scale(data, ins)

    if build.HOOK_AT != HOOK_SITE or not CURVE <= HOOK_SITE <= CURVE_END:
        raise SystemExit(f'the builder hooks {build.HOOK_AT:#x}, which is not '
                         f'the word this tool describes ({HOOK_SITE:#x})')
    hooks = int.from_bytes(data[HOOK_SITE:HOOK_SITE + 4], 'little')
    if hooks != build.ANCHORS[build.HOOK_AT]:
        raise SystemExit(f'the word at {HOOK_SITE:#x} is {hooks:#010x}, not the '
                         f'{build.ANCHORS[build.HOOK_AT]:#010x} the builder '
                         f'steals: another firmware, another law')
    bl = [i for i in ins if i.mnemonic == 'bl']
    if len(bl) != 1:
        raise SystemExit('the law does not end in exactly one call: '
                         f'{[i.address for i in bl]}')
    writer = imm(bl[0].op_str)
    text = manager.read_text(encoding='utf-8')
    got = {k: int(v) for k, v in re.findall(
        r'#define\s+(FAN_LAW_\w+|FAN_IDLE_\w+|FANP_STEP_\w+)\s+(\d+)', text)}
    idle_default = got.get('FAN_IDLE_DEFAULT')
    idle_min = got.get('FAN_IDLE_MIN')
    worst = ours_law(build, law, idle_default)

    want = {
        'FAN_LAW_A_LO':   law['A']['lo'],
        'FAN_LAW_A_SPAN': law['A']['span'],
        'FAN_LAW_A_STEP': law['A']['step'],
        'FAN_LAW_B_LO':   law['B']['lo'],
        'FAN_LAW_B_SPAN': law['B']['span'],
        'FAN_LAW_B_STEP': law['B']['step'],
        'FAN_LAW_FLOOR':  law['A']['floor'],
        'FAN_LAW_TOP':    law['A']['top'],
        'FAN_LAW_SCALE':  duty_mul,
        # ours is the vendor's duty rescaled, so the two numbers the cave moves
        # by are checked against the cave, and the idle duty the card arms at
        # against the band the card promises
        'FANP_STEP_UP':    build.STEP_UP,
        'FANP_STEP_DOWN':  build.STEP_DOWN,
    }
    stolen = ('the word the builder steals' if hooks == HOOK_FACTORY
              else 'NOT the word the builder steals')
    back = ('the word after the hook: the stolen one is replayed once'
            if build.RET_AT == build.HOOK_AT + 4
            else 'NOT the word after the hook: the cave would loop into itself')
    pwm = ('the vendor pwm writer' if writer == WRITER else 'NOT the pwm writer')
    print(f'image   {len(data)} bytes  sha256 {sha[:16]}...  (the factory one)')
    print(f'law     probe A {law["A"]["probe"]} at {law["A"]["at"]:#x}, '
          f'probe B {law["B"]["probe"]} at {law["B"]["at"]:#x}')
    print(f'scale   duty * {duty_mul} / {duty_div}  (the magic divide verified '
          f'over every duty)')
    print(f'hook    {hooks:#010x} at {HOOK_SITE:#x}, inside the law after the '
          f'max of the probes ({stolen})')
    print(f'return  {build.RET_AT:#x}  ({back})')
    print(f'writer  bl {writer:#x}  ({pwm})')
    print(f'ours    never above the vendor and equal to it at '
          f'{law["A"]["top"]} %; at the idle duty {idle_default} the widest gap '
          f'is {worst} % of duty')
    if not idle_min or not idle_default or idle_min >= idle_default \
            or idle_default >= law['A']['floor']:
        raise SystemExit(f'the idle duty band {idle_min}..{idle_default} is '
                         f'not inside 1..{law["A"]["floor"]}: below the floor '
                         f'this fan was measured to start, or above it there '
                         f'is nothing to scale')

    fail = 0
    for name, value in want.items():
        have = got.get(name)
        ok = have == value
        fail |= not ok
        print(f'  {"ok   " if ok else "FAIL "}{name:16} = {value}'
              f'{"" if ok else f"  but src/manager.c says {have}"}')
    if fail:
        print('the card would draw a law this binary does not contain')
    return 1 if fail else 0


def main(argv):
    do_check = '--check' in argv
    args = [a for a in argv if not a.startswith('--')]
    image = Path(args[0]) if args else DEFAULT_IMAGE
    if do_check:
        return check(image, MANAGER)

    data = image.read_bytes()
    print(f'image {len(data)} bytes  sha256 {hashlib.sha256(data).hexdigest()[:16]}...')
    ins = disasm(data, CURVE, CURVE_END + 4)
    for i in ins:
        print(f'  {i.address:#07x}  {i.bytes.hex():<8} {i.mnemonic} {i.op_str}')
    for name, r in ramps(ins).items():
        duty = [r['floor'] if t < r['lo'] else
                (r['top'] if t >= r['lo'] + r['span']
                 else r['floor'] + r['step'] * (t - r['lo']))
                for t in range(25, 50)]
        print(f'\nprobe {name} ({r["probe"]}): floor {r["floor"]} % below '
              f'{r["lo"]} C, +{r["step"]} % a degree to {r["hi"]} C, '
              f'{r["top"]} % above')
        print('  ' + '  '.join(f'{t}:{d}' for t, d in zip(range(25, 50), duty)))
    print(f'\nscale   duty * {scale(data, ins)[0]} / 100 -> pwm')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
