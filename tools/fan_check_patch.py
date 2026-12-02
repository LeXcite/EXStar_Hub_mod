#!/usr/bin/env python3
"""Gate: fanpatch.sh must embed exactly what fan_patch_build.py derives.

The device-side patcher (tools/fan/fanpatch.sh) carries the patch as literals -
the cave bytes, both hook words, the offsets, the two shas. Those literals and
the builder (tools/fan_patch_build.py, which derives them from the factory
image, re-disassembles every word and refuses a bad one) are two copies of the
same fact, and a C compiler - or a shell - never notices when they drift. This
is the check that they have not:

  * the embedded cave == build_cave() output, byte for byte (and build_cave()
    re-disassembles itself with capstone on import, including the "never write
    the base register" rule that caught the round-1 crash);
  * the embedded hook words decode to `mov w1, #0x851f` (factory) and
    `b #0x46930` (patched) at their offsets, targets recomputed here;
  * the cave's last two words are the stolen `mov w1, #0x851f` and a `b` to the
    word AFTER the hook: returning to the hooked address would return into our
    own branch, i.e. an endless loop, so this pair is the whole reason the hook
    is safe and it is checked here, not only in the builder;
  * offsets/sha/length equal the builder's constants;
  * if the factory image is present, a full patched image is rebuilt and its
    sha256 must equal the embedded PSHA - the end-to-end loop.

Run before every release that ships the patch:

    python tools/fan_check_patch.py [--bin C:\\...\\app_tx2]

Exit code 0 = every literal agrees with the builder.
"""
import argparse, base64, hashlib, os, re, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import fan_patch_build as bld

def sh_lits(path):
    """the VAR=value lines fanpatch.sh declares, as text"""
    txt = open(path, 'r', newline='').read()
    if '\r' in txt:
        raise SystemExit(f'FAIL: {path} carries CR - build.ps1 refuses CR-carrying RCDATA anyway')
    lits = {}
    for k in ('FSHA', 'PSHA', 'FLEN', 'CAVE_OFF', 'CAVE_LEN', 'CAVE_B64',
              'HOOK_OFF', 'HOOK_LEN', 'HOOK_FACT_B64', 'HOOK_PAT_B64', 'STATE_OFF',
              'MAGIC', 'IDLE_MIN', 'FLOOR', 'GAP_LEN',
              'OLD_HOOK_OFF', 'OLD_PAT_HEX', 'OLD_FACT_B64'):
        m = re.search(rf'^{k}=(\S+)', txt, re.M)
        if not m:
            raise SystemExit(f'FAIL: {k} not found in {path}')
        lits[k] = m.group(1)
    return lits

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--patch-sh', default=os.path.join(HERE, 'fan', 'fanpatch.sh'))
    ap.add_argument('--bin', default=r'C:\Users\LeX\AppData\Local\Temp\opencode\app_tx2')
    args = ap.parse_args()

    L = sh_lits(args.patch_sh)
    bad = []
    def eq(what, got, want):
        ok = got == want
        print(f"  {'ok  ' if ok else 'FAIL'}  {what}: {got}" + ('' if ok else f'  != {want}'))
        if not ok:
            bad.append(what)

    print(f'gate: {args.patch_sh} against fan_patch_build.py')

    # constants
    eq('FSHA', L['FSHA'], bld.BIN_FACTORY_SHA)
    eq('FLEN', int(L['FLEN']), bld.BIN_FACTORY_LEN)
    eq('CAVE_OFF', int(L['CAVE_OFF']), bld.CAVE)
    eq('HOOK_OFF', int(L['HOOK_OFF']), bld.HOOK_AT)
    eq('STATE_OFF', int(L['STATE_OFF']), bld.STATE)

    # hook words, recomputed at their own addresses
    hf = base64.b64decode(L['HOOK_FACT_B64'])
    hp = base64.b64decode(L['HOOK_PAT_B64'])
    eq('HOOK_FACT_B64 decodes to', struct.unpack('<I', hf)[0], bld.ANCHORS[bld.HOOK_AT])
    eq('HOOK_PAT_B64 decodes to', struct.unpack('<I', hp)[0], bld.enc_b(bld.HOOK_AT, bld.CAVE))
    eq('HOOK_LEN', int(L['HOOK_LEN']), 4)

    # the cave body, built and re-disassembled here, byte for byte
    cave, words = bld.build_cave()
    bld.verify_disasm(words, cave)   # capstone readback + the base-register rule
    emb = base64.b64decode(L['CAVE_B64'])
    eq('CAVE_LEN', int(L['CAVE_LEN']), len(cave))
    eq('CAVE_B64 == build_cave()', emb.hex(), cave.hex())
    eq('cave ends with the passthrough b RET',
       struct.unpack('<I', cave[-4:])[0], bld.enc_b(bld.CAVE + len(cave) - 4, bld.RET_AT))
    eq('cave replays the stolen word before that b',
       struct.unpack('<I', cave[-8:-4])[0], bld.ANCHORS[bld.HOOK_AT])
    eq('RET_AT is the word after the hook (a b to the hook is a loop)',
       bld.RET_AT, bld.HOOK_AT + 4)

    # the C side carries the same numbers; a drift there arms the wrong bytes
    csrc = os.path.join(os.path.dirname(HERE), 'src', 'manager.c')
    ctxt = open(csrc, 'r', newline='').read()
    def cdef(name):
        m = re.search(rf'#define\s+{name}\s+(\S+)', ctxt)
        if not m:
            raise SystemExit(f'FAIL: {name} not found in src/manager.c')
        return int(re.sub(r'[UuLl]+$', '', m.group(1)), 0)
    eq('manager.c FANP_HOOK_OFF', cdef('FANP_HOOK_OFF'), bld.HOOK_AT)
    eq('manager.c FANP_STATE_OFF', cdef('FANP_STATE_OFF'), bld.STATE)
    eq('manager.c FANP_HOOK_W0', cdef('FANP_HOOK_W0'), bld.ANCHORS[bld.HOOK_AT])
    eq('manager.c FANP_HOOK_W1', cdef('FANP_HOOK_W1'),
       bld.enc_b(bld.HOOK_AT, bld.CAVE))

    # The magic and the band, C and sh both spelling them: the boot-side
    # rearm enforces this band with no human to ask, and the C arm enforces
    # the same one from the other side. A drift would let the boot arm a
    # duty a PC would refuse (or the reverse), which is exactly the kind of
    # difference nobody sees until a fan does not start.
    eq('MAGIC == manager.c FANP_MAGIC', int(L['MAGIC']), cdef('FANP_MAGIC'))
    eq('IDLE_MIN == manager.c FAN_IDLE_MIN', int(L['IDLE_MIN']), cdef('FAN_IDLE_MIN'))
    eq('FLOOR == manager.c FAN_LAW_FLOOR', int(L['FLOOR']), cdef('FAN_LAW_FLOOR'))

    # The PREVIOUS scheme at the curve's call site: `live` recognises that
    # shape and puts it back before writing anything of its own, and these
    # are the only two words that carry the recognition. Derived from the
    # same anchors the takeover itself trusts, not transcribed.
    eq('OLD_HOOK_OFF == builder CURVE_CALL',
       int(L['OLD_HOOK_OFF']), bld.CURVE_CALL)
    # OLD_PAT_HEX is byte-order text (what od prints and the script compares),
    # so it decodes as bytes, not as a number: 777b0014 is the word 0x14007b77
    eq('OLD_PAT_HEX is b <cave> at the old call site',
       struct.unpack('<I', bytes.fromhex(L['OLD_PAT_HEX']))[0],
       bld.enc_b(bld.CURVE_CALL, bld.CAVE))
    eq('OLD_FACT_B64 decodes to the factory word at the old call site',
       struct.unpack('<I', base64.b64decode(L['OLD_FACT_B64']))[0],
       bld.ANCHORS[bld.CURVE_CALL])
    eq('GAP_LEN == the zero gap the builder knows (CAVE..CAVE_END)',
       int(L['GAP_LEN']), bld.CAVE_END - bld.CAVE)

    # The poll asks for the same two addresses as shell literals, and a literal
    # there is a hand-typed decimal: one transposed digit (162876 for 162364)
    # reads some other instruction, the card calls a factory binary "another
    # build", and the armed/disarmed state it prints is a guess. These three
    # lines are why the poll's numbers are not allowed to be typed by hand and
    # left alone; the message spells the wrong number out, because the failure
    # is invisible on the card and only visible here.
    def lit(pattern, what, want):
        m = re.search(pattern, ctxt)
        got = int(m.group(1)) if m else -1
        eq(what, got, want)
    lit(r'#define\s+FAN_M2\s+"\+(\d+)\)\)"',
        'manager.c FAN_M2 (the poll reads the hook word here)', bld.HOOK_AT)
    lit(r'#define\s+FAN_M3\s+"\+(\d+)\)\)"',
        'manager.c FAN_M3 (the poll reads magic/want/cur here)', bld.STATE)
    lit(r'FM1=\$\(h=\$\(od -An -tx1 -j (\d+)',
        'manager.c FM1 asks the file at the hook word', bld.HOOK_AT)
    for word, name in (('bd7b0014', 'ours'), ('e1a39052', 'factory')):
        eq(f'manager.c FM1 compares {name}',
           word if word in ctxt else '', word)

    # end-to-end, if the factory image is at hand
    if os.path.isfile(args.bin):
        data = open(args.bin, 'rb').read()
        if hashlib.sha256(data).hexdigest() != bld.BIN_FACTORY_SHA or len(data) != bld.BIN_FACTORY_LEN:
            print('  FAIL  --bin is not the factory image (refusing to derive a patched sha from it)')
            bad.append('bin')
        else:
            patched = bytearray(data)
            patched[bld.CAVE:bld.CAVE + len(cave)] = cave
            patched[bld.HOOK_AT:bld.HOOK_AT + 4] = struct.pack('<I', bld.enc_b(bld.HOOK_AT, bld.CAVE))
            eq('PSHA == sha(patched image)',
               hashlib.sha256(bytes(patched)).hexdigest(), L['PSHA'])
    else:
        print(f'  --   factory image not found at --bin, end-to-end sha not checked')

    if bad:
        raise SystemExit(f'FAIL: {len(bad)} mismatch(es): {", ".join(bad)}')
    print('PASS: fanpatch.sh embeds exactly what the builder derives')

if __name__ == '__main__':
    main()
