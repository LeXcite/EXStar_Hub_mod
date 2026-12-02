# Roadmap

Standing work-plan document. Lifecycle: feature card → status
`planned → implementing → tested → shipped`. A closed feature collapses into one
line under **Done**; the implementation itself lives in the module's README and
in the matching document of this folder. The dated working journals that led
here are not published: the offsets, measurements and verdicts they produced
were moved into the module documents, which are the ones a rebuild has to
satisfy.

Porting knowledge: a community patchset (not published, not included in git).

## Rules (reminder, always in force)

- Never push to GitHub without live verification and an explicit "put it in git".
- Injection only: winmm proxy → host → modules; vendor files on disk
  are never patched; rollback = delete the added files; DllMain always TRUE;
  SEH around foreign pointers; no hardcoded addresses/RVAs —
  patterns/names only; a module stays silent when an anchor fails, it does not crash.
- Changes to QML walkers — only through `tools\dim_dryrun.c` (offline
  run over the DLL before launching the application).
- Vendor-update deadline procedure: first offline anchor validation
  (`zrc_lab`/`dim_dryrun` over the update files), then install.
- Deploy into Program Files only via `Start-Process -Verb RunAs`.
- Versioning is `MAJOR.MINOR.PATCH` (same for the manager and every
  module): MAJOR is bumped only on the owner's explicit decision and is
  `0` until the first proven release; MINOR = a new feature/capability;
  PATCH = a fix. Full rule in README § Versioning.

The scanner-side rules follow the same logic and are stated with the device
code: [scanner-fan-control.md](scanner-fan-control.md) §10.

## Shipped

| Module | Version | What it does |
|---|---|---|
| popup_dim | 1.2.8 | gray veil → frosted glass, dims the veils |
| marker_quality | 1.1.8 | marker disc by observation quality (latch-green) + a blue **outline** while the marker is in the scanner's view, which replaces the vendor's red flash. The outline is an entry on the marker's own `StateSet`, armed with `OVERRIDE_VALUES` and removed again when the marker leaves; the cue says so in `mod.log` instead of painting silently |
| wallpaper | 1.0.0 | custom app background (in-memory image swap) |
| laser50 | 1.1.0 | 25+25 laser lines (plane-id remap) + the `50 lines` caption. One switch, not two: the caption is only offered together with the lines it describes |
| gpu_gate | 1.0.0 | integrated GPUs pass the startup GPU check (one memory byte), armed inside `scanservice.exe` where that check runs |
| selective_mesh | 1.8.0 | eye-icon driven common-mesh selection: a hidden scan row does not enter the merge. Session state is an ini keyed by the scan uuid and shared across processes; the eye is watched through a meta-object connection, and the hooks work on an allowlist. Command arguments are read as pure memory - no Qt call inside the hook - with the `QStringList` layout measured against the shipped Qt (`tools/qlist_lab.c`); the map walk of a watched scene command is hard-bounded, so a non-map argument cannot spin the hub; a merge this module would leave empty runs as if all eyes were open, reading the merge's own scan list out of the caller's registers (`merge_list.h`, proven by `tools/merge_list_lab.c`) and accepting that register block on its content rather than on an assumed register name. The eye is the only interface: no roster file, no migration, and exclusions are dropped when the hub starts, so a fresh session shows every scan, like the vendor itself |
| ExStarModManager | 2.1.0 | one self-contained executable - bootstrap, host and every module embedded as `RCDATA` - whose card is the whole switch: `writeSiblingKeys()` recomputes `[host] sibling_all`/`sibling_modules` from the toggles on every install and remove, so `modules.ini` holds no second, hidden switch. Owner-drawn dark UI (GDI+ shapes, ClearType text, custom scrollbar, no native chrome) on three pages, sized to the screen DPI and to `--zoom`. *Settings > Diagnostics* is one switch that writes `[host] log` plus every installed module's `verbose` (off by default), next to *Save report*. The *Scanner* page is a live dashboard fed by one read-only ssh round trip per poll - link and quality (USB NCM first, then the access point), SoC and vendor dev-stat temperatures, the SQ52205 battery, fan duty and rpm, AP channel with local-whitelist state, uptime and userdata, and a session journal - and no value is ever written back. Since 2.1.0 the two controls that page left disabled are modules of their own, each running the documented CLI verb through a second copy of the same executable: the Network card (`--scanner-wifi restart|fix`) and **Silent Fan** (`--scanner-fan`), whose switch is the entire control surface - ON scales the vendor's own compiled control law down to a quiet idle duty and arms it in the running `app_tx2`, OFF is the stock machine, and a patched scanner re-arms itself at boot with no PC on the cable. The module changes one instruction word, a cave in the page's zero gap and three state bytes in `.bss`, so `pwm1` keeps exactly one writer running factory code; `patch` is the only step that touches flash and accepts nothing but the byte-exact factory build |

Retired: **fps 1.0.0** (2026-11-27, with manager 1.7.1). Live-verified on
2.0.0-45 and 2.1.0-10, it closes the 2.1.0-14 hub a few seconds into the scan
page; the bisect and the reason it could not be predicted offline are in
[vendor-update-2.1.0-14.md](research/vendor-update-2.1.0-14.md). Sources and
README are in the git history (manager ≤ 1.7.0).

Retired: **marker_inframe 1.1.0** (2026-11-27, with manager 1.8.0). Its cue -
an in-view marker that grows and gets a colored outline - is now drawn by
marker_quality 1.1.8 from the same signal, on the outline channel the vendor
never paints: two modules sharing one uniform, plus four detours on the
application's hottest GL path, bought a cue that hid the quality color. The
manager deletes a leftover `modules\marker_inframe.dll`, its ini and its
`modules.ini` section through the legacy list; the mechanism, the GL route it
used and its dead ends stay in
[marker-pipeline.md](research/marker-pipeline.md) (8.2-8.3).

Retired: **fitfill 1.1.0** (2026-11-27, with manager 1.7.2), at the owner's
request. The feature worked on 2.0.0-45, went half-dead on 2.1.0-10 when the
vendor moved *Zoom to Fit* onto a new pipeline, and 1.1.0's replacement anchor
fired on 2.1.0-14 without a confirmed visible effect - so the module was dropped
rather than kept as a maybe. The research (the vendor's fit pipeline, the dead
flag, the call site that replaced it) stays in
[zoom-fit-optimization.md](research/zoom-fit-optimization.md); sources and
README are in the git history (manager up to 1.7.1).

## Done

One line per closed batch. Everything a rebuild needs is in the linked document.

- **2026-11-14 · porting borrowed features** - `popup_dim`, `marker_quality`,
  `wallpaper` shipped and re-verified live across vendor updates.
  [marker-pipeline.md](research/marker-pipeline.md),
  [scanpage-qml-resources.md](research/scanpage-qml-resources.md).
- **2026-11-18 · GPU independence** - `gpu_gate`: the pattern anchor, the safety
  matrix and the AMD field case.
  [gpu-gate-amd-support.md](research/gpu-gate-amd-support.md).
- **2026-11-19 · scanner hub** - the device command surface, what each channel
  can and cannot answer, and the *Scanner* page it led to.
  [scanner-hub-module.md](research/scanner-hub-module.md).
- **2026-11-21 → 22 · manager UI** - the whole GUI rewritten owner-drawn in plain
  C/Win32 to an approved mockup, no framework dependency; the mockup is kept in
  the repo as the design authority (`scanner_ui_mockup.html`).
- **2026-11-23 · merge selection** - choosing which scans of a project enter the
  common mesh without deleting anything (`merge_select`, renamed
  `selective_mesh` later). [merge-common-mesh.md](research/merge-common-mesh.md).
- **2026-11-24 · eye-bound mesh selection** - the hub's own eye icons became the
  only interface for that choice.
  [modules/selective_mesh/ARCHITECTURE.md](../modules/selective_mesh/ARCHITECTURE.md).
- **2026-11-27 · the card is the whole switch** (manager 1.8.0) - the sibling
  whitelist is derived from the toggles instead of hand-maintained, so any module
  alone and any combination works and OFF means OFF; a module's proven capability
  is a separate field (`siblingCapable`) from what a card shows. Retired fps,
  marker_inframe and fitfill in the same batch.
  [vendor-update-2.1.0-14.md](research/vendor-update-2.1.0-14.md).
- **2026-11-28 · one switch for the logs** (manager 2.0.0) - *Settings >
  Diagnostics* and *Save report*: extended logging is a click, not an ini edit.
- **2026-11-28 · scanner live dashboard** (manager 2.0.0) - one read-only ssh
  line per poll behind every number on the *Scanner* page, with the provenance of
  each value written down.
  [scanner-data-surface-2026-11-28.md](research/scanner-data-surface-2026-11-28.md).
- **2026-11-29 → 2026-12-02 · scanner control cards** (manager 2.1.0) - the two
  write controls: the access-point verbs (`--scanner-wifi`) and **Silent Fan** as
  a control-law module, measured on the device across a reboot.
  [scanner-wifi-channel-fix.md](scanner-wifi-channel-fix.md),
  [scanner-fan-control.md](scanner-fan-control.md).

## Release gates

Run all of these before a release; each one was written because the class of bug
it catches is invisible to the C compiler. Current state: build clean,
`src/manager.c` warning-free at `/W4`, every gate green.

| gate | command | catches |
|---|---|---|
| formats | `powershell -File tools/check_formats.ps1` | a printf-style call whose format does not match its arguments - a crash inside `USER32.dll` on the next click |
| EOL | `powershell -File tools/check_eol.ps1` | a CR where the scanner reads shell (`tools/fan/*` is LF by contract), mixed or doubled endings |
| /W4 | `powershell -File tools/check_w4.ps1` | dead code, unused parameters and locals, shadowing, unannotated varargs in the manager |
| fan bytes | `python tools/fan_patch_build.py` | derives every byte of the hook and the cave from the factory image by name and value and runs the ramp properties over all duties |
| fan embed | `python tools/fan_check_patch.py` | `fanpatch.sh` embedding something other than what the builder derives |
| fan law | `python tools/fan_curve_re.py --check` | the stock law and the rescaling the card draws drifting from the binary |
| fan promise | `powershell -File tools/fan_check_promise.ps1` | the four places that spell one boot promise (launcher marker, install path, helper name, staging name) disagreeing - silent at compile time and at boot |
| remote lines | `powershell -File tools/fan_check_commands.ps1 [-LocalOnly]` | a spliced remote one-liner that is over `SSH_CMD_CAP` or is not a valid shell line |
| blob | `cl /W4 /Fe:build\fanblob.exe tools\fan_blob_check.c && build\fanblob.exe` | the memhook blob's branches and slots |

Details, offsets and the measured numbers behind each:
[scanner-fan-control.md](scanner-fan-control.md) §7.

## Open items

| Item | Since | Status |
|---|---|---|
| selective_mesh labels a kept scan "scan id unreadable (fail-open)" | the 1.4.x reason table | `decideCloud()` starts `why` at `WHY_NOID` and only overwrites it when a scan is hidden, so a scan nobody ever hid is reported with the fail-open label - while the same line prints its uuid (`gate uuid=6D894BEF-…`). The verdict (`-> include`) is correct; only the word lies, and it makes a healthy log look like a degraded one. The fix is a fifth label ("no eye state") plus a module rebuild - not worth a version bump on its own, take it with the next real change |
| the outline's "leave the view" path has never fired in a live run | 1.1.8 | measured 2026-11-28: `restored=0` in every heartbeat of a real scan, because a marker under the scanner is replaced by a new node rather than re-drawn out of view, and the module only ever paints a marker that is in view. So `StateSet::removeUniform` (the hand-back that guarantees nothing stays lit) is a safety net whose trigger has not been observed. It cannot be forced from outside; it shows up the first time a marker is drawn out of view with the entry still on it |
| `mod.log` says "ExStarRec host 1.2.0" while the product is 2.1.0 | since the first public snapshot | `HOST_VERSION` in `src/host.c` is the host's own number and that file has not changed since the snapshot the public history starts at (8725cf2, manager 1.3.7), so no number is wrong - but a user reading the log has nothing to tell that apart from a stale build. With the next host change: stamp it with the product version, or make the banner line say which manager installed it |
| two owners of one fan node have not been booted together | 2.1.0 | the conflict rule in `S06exstar-fan` is proven in tmpfs cases and by reading the vendor's `rcS`, not by booting both payloads on flash. See [scanner-fan-control.md](scanner-fan-control.md) §12 for what else the device has not been put through |

## Rejected

- **English keyboard layout on the pre-start screen** (PrestartCheck.dll) -
  the user does not need it (decision 2026-11-14).
- Contour during supplemental scanning (the unstable `setFrameMatrix` chain, which
  the patchset author himself rolled back) - not taken without an explicit need.
- Bypassing the resolution check on import, forcing Mesh Editing's `isEnabled`
  (breaks the left panel), edition and terminology cosmetics.
- Redirecting `/dev/hwmon` away from the vendor so one loop owns the fan node: it
  works, and it is fail-closed - the one failure that matters (loop and guard both
  gone) leaves the fan at its last number until a reboot. Racing the vendor is
  fail-open, and at a 23-25 ms tick the step never reaches the rotor. The module
  ended up better than both, because it makes the vendor write our number.
  [scanner-fan-control.md](scanner-fan-control.md) §6.1.
- The hardware part of the TX2 (Wi-Fi/IP/MAC/buttons/web portal) was out of the
  framework's scope; scope revised 2026-11-20/21: device tools now exist as
  manager CLI (`--scanner-wifi`, `--scanner-fan`), still memory-only with reboot
  rollback apart from the two documented, gated writes (`patch`, `install`), with
  no vendor-file patching beyond the byte-exact factory gate.

## External circumstances

- **Vendor 2.1.0-14 has been analysed offline (2026-11-27); installing it is the
  user's call.** Nothing in this repository has to change for it: 73 anchor
  checks over both installer payloads came out equal, the file stamp the manager
  gates on is unchanged at `3, 1, 49`, and the injection anchor (`Qt5Core.dll`
  importing `winmm`) is a byte-identical file. Report, evidence commands and the
  live checklist: [research/vendor-update-2.1.0-14.md](research/vendor-update-2.1.0-14.md).
- **How to inspect a vendor update before installing it** (the step that used to
  read "unpack the update", which no archiver can actually do):

      python tools\nsis_payload.py index  "EXStar Hub_v<new>.exe" new.json
      python tools\nsis_payload.py verify old.json "<app dir>"   # gate the reader
      python tools\nsis_payload.py extract new.json AppUi.dll    out\

  `verify` against the installed tree is what makes the rest trustworthy; then
  run `tools\dim_dryrun.exe`, `tools\zrc_lab.exe` and `tools\wp_dryrun.exe` over
  the extracted DLLs (each takes the DLL file plus, where needed, the shipped
  `zlib1.dll`) and fix anchors offline before anything is installed.
- All anchors are pattern/name-based; breakage on update is ruled out by the
  architecture, only a silent patch skip is possible. The one class of assumption
  a file cannot prove is an object layout in a recompiled vendor binary -
  currently the merge item of `Sn3DMultiProjects.dll` (`selective_mesh`), which
  fails open to stock behaviour.
- On the scanner side the opposite holds and is deliberate: the fan tools gate on
  one exact `app_tx2` sha-256 and refuse every other build, because there a wrong
  assumption is a stopped fan rather than an unmodified app.
