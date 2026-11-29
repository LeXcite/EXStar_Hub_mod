# Roadmap

Standing work-plan document. Lifecycle: feature card → status
`planned → implementing → tested → shipped`. After a feature is closed, its card
collapses into one line under "Done" (details live in the module's README).
Porting knowledge: a community patchset (not published,
not included in git).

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

## Shipped

| Module | Version | What it does |
|---|---|---|
| popup_dim | 1.2.8 | gray veil → frosted glass, dims the veils |
| marker_quality | 1.1.8 | marker disc by observation quality (latch-green) + a blue **outline** while the marker is in the scanner's view, which replaces the vendor's red flash (the outline is an entry on the marker's own StateSet, armed with OVERRIDE_VALUES and removed again when the marker leaves; the cue says so in mod.log instead of painting silently) |
| wallpaper | 1.0.0 | custom app background (in-memory image swap) |
| laser50 | 1.1.0 | 25+25 laser lines (plane-id remap) + `50 lines` caption |
| gpu_gate | 1.0.0 | integrated GPUs pass the startup GPU check (one memory byte) |
| selective_mesh | 1.8.0 | eye-icon driven common-mesh selection (session ini keyed by scan uuid and shared across processes, meta-object eye watch, hook allowlists); 1.5.1+ reads command arguments as pure memory (no Qt calls in the hook), 1.5.2-1.5.5 use the `QStringList` layout measured against the shipped Qt (`tools/qlist_lab.c`); 1.5.6 reads nested command values and proved the viewport half has nothing to intercept (see 2026-11-25 below); 1.5.8 kept a hidden scan hidden on screen across the environment switch - that re-apply hangs the hub, so it is off by default since 1.6.1; 1.6.0 = renamed Selective Mesh; 1.6.2 = the map walk of a watched scene command is hard-bounded (it could spin forever on a non-map argument and hang the hub) - live-verified 2026-11-26; 1.7.0 = a merge this module would leave empty runs as if all eyes were open, reading the merge's own scan list out of the caller's registers (`merge_list.h`, proven by `tools/merge_list_lab.c`); 1.7.1 = that guard accepts the register block on its content, not on an assumed register name (the first live run falsified `rcx == self`); 1.7.2 = `RegCtx` field names match the measured block order - live-verified 2026-11-26 (all eyes hidden -> full mesh, one eye shown -> only visible scans); 1.8.0 = the eye is the only interface: folder/name identity, the `.map.txt` roster, the `merge-select.ini` migration and the vendor `QString` getters are gone, exclusions are dropped when the hub starts (a fresh session shows every scan, like the vendor itself) |
| ExStarModManager | 2.0.0 | manager: enabling modules, installing/updating payload, resizable window; 1.4.0 = redesigned owner-drawn dark UI (Interface/Scanner/Settings pages, custom dark scrollbar, no native chrome); 1.6.4+ never rewrites the sibling whitelist (one exception: 1.6.9 renames the `merge_select` token of a hand-made list, never adds one); 1.6.9 removes the legacy `merge_select` files and carries its settings to `selective_mesh`; 1.7.0 drops the Selective Mesh "Scan roster" / "Open folder" buttons and the roster window (the eye in the hub is the module's only interface); 1.7.1 retires fps and deletes a leftover `modules\fps.dll` + its `modules.ini` section through the legacy list; 1.7.2 does the same for fitfill; 1.8.0 = **the card is the whole switch**: `writeSiblingKeys()` recomputes `[host] sibling_all`/`sibling_modules` from the toggles on every install and remove, the dead `needsSiblings` field becomes `siblingCapable` (a proven capability, held only by `marker_quality`, `selective_mesh` and - since the fix below - `gpu_gate`), `migrateRenamedIds()` is dropped with the authoritative writer back in place, a leftover `marker_inframe` is deleted through the legacy list, and an unknown CLI option (the retired `--scale`) is reported instead of ignored; **2.0.0** (first MAJOR, the owner's call, built through unpublished internal 1.8.1 + 1.9.0) = the **Scanner** page is a live dashboard: one read-only ssh round trip per poll feeds cards for link/quality (USB NCM first, then AP), SoC + vendor dev-stat temperatures, the SQ52205 battery, fan duty/RPM, AP channel with local-whitelist state, uptime/userdata and a session activity log - no value is ever written back, control buttons (fan, Wi-Fi) render disabled until those modules arrive; plus 1.8.1's Settings > Diagnostics (one switch writes `[host] log` and every installed module's `verbose`, off by default), *Save report* (versions, inis, log tails) and the drawn GitHub mark + link in About, and the gpu_gate sibling-slot fix (its `siblingCapable` restored - see §13); six modules; **2.1.0** = the scanner page gains its two write modules, each one a documented CLI verb run through a second copy of the same exe: the Network card's **AP restart** / **Channels 36-48** (`--scanner-wifi restart|fix`) and **Smart Fan** (`--scanner-fan`), where the switch is the whole control surface - on runs a smooth memory-only loop in RAM (feed-forward line + PI trim on a filtered temperature, 20 PWM/s slew, a floor this fan can start from, an anti-stall rescue that restarts a fan it finds standing still), off leaves the vendor curve alone - plus **Calibrate fan**, which measures the fan that is actually fitted by repeated cold starts and leaves `KICK/MARG/FLOOR/RPM` in `/tmp/exstar_fan.cal` for the card's band to show as measured. Nothing on flash outside `/tmp`; a reboot restores the vendor curve. No duty sliders on the card, on purpose |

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

**fitfill 1.1.0** (2026-11-27, with manager 1.7.2), at the owner's request. The
feature worked on 2.0.0-45, went half-dead on 2.1.0-10 when the vendor moved
*Zoom to Fit* onto a new pipeline, and 1.1.0's replacement anchor fired on
2.1.0-14 without a confirmed visible effect - so the module was dropped rather
than kept as a maybe. The research (the vendor's fit pipeline, the dead flag, the
call site that replaced it) stays in
[zoom-fit-optimization.md](research/zoom-fit-optimization.md); sources and README
are in the git history (manager up to 1.7.1).

## Batch "porting borrowed features" (2026-11-14) — CLOSED

All five cards shipped 2026-11-17 and re-verified live on vendor update
2.1.0-10 on 2026-11-18 (manager 1.3.8/1.3.9). Cards kept below as the
historical record.

Knowledge source: a community patchset (`STATE.md`, a research
journal, `patches-history.md` — its patches are version-locked and died
in the update —
we port the logic, not the bytes). Work order: 1 → 2 → 3 → 4 → 5.

### 1. wallpaper — custom application background (module + button in the manager)

**Goal.** The user clicks "App background" in the manager, drops in any
jpg/png — the application gets its own background instead of the stock one. "Reset" — factory default.

**Known (verified 2026-11-14 on 2.x (file stamp 3.1.x)):** the image sits uncompressed in
`.rdata` of AppUi.dll, `FF D8 FF` @file offset 0x643F95, size 837,517 B,
1920×1080 baseline JPEG 24bpp. Resource name `MainBackground.jpg`
(the plain string is absent from the DLL — the reference lives inside the compressed qrc).

**Mechanism.** Manager: pick a file → convert to 1920×1080 JPEG → auto-
tune quality to fit the 837,517 B budget → write `modules\wallpaper.jpg`
(+ `.meta` with the original resolution). Module (a popup_dim extension or a
separate `wallpaper`): on `LdrRegisterDllNotification` for AppUi.dll
find the SOI…EOI block the same way the dry-run harness does and substitute
the bytes in memory under VirtualProtect; if there is no user file —
we do nothing. Budget: the new image ≤ the original (guaranteed by
the manager's converter).

**Verification.** dry-run mode (prints offset/size without launching) →
live run with a screenshot → "Reset" restores the factory look.

Status: ✅ done and verified live (2026-11-14): module `wallpaper`
v1.0.0 (`modules/wallpaper/`, README artifact written), dry-run
`tools\wp_dryrun.c` → `MATCH known-good`; live run: `slot +6572949
x 837517 B <- 55996 B image (ok)` + screenshot with the gradient; deleting
the file → the module declines, the stock background comes back; idles
in sibling processes (whitelist + gate `exe = hub`). Manager 1.3.1:
"Wallpaper" card with "Choose file…"/"Reset" buttons (GDI+ conversion,
quality 95→26 to fit the budget). `.meta` dropped — not needed. Remaining:
a human run-through of the manager GUI (install/choose file in one click).

### 2. fps — real FPS in ScanPage  **(retired 2026-11-27, see the status at the end)**

**Goal.** The stock "FPS: 80-90" figure is not truthful: it is capture-pipeline
statistics from the C++ model `real_time_info` (the string `FPS: %1` in AppCommon_E7.dll),
not the UI frame rate.

Knowledge from the community patchset. Its `displayFps` timer overrode the stock label;
later — a `QString::number` hook with fixed call-site RVAs; final form —
a single line `FPS: N` at the bottom right (right 62, bottom 56). The RVA approach
is version-locked, we do not repeat it.

**Implementation.** `modules/fps` (v1.0.0): at ScanPage_E7.dll map time,
unpack the qrc record anchored on `/// ScanPage_E7`, insert `Text { id: exFpsLabel }`
after the `id: root` line — a frame counter on
`Connections { target: window; function onFrameSwapped() }` (window is an
engine context property, confirmed: `window.openMessageBox` in the same file) + a 1 s Timer. Re-deflate level 9 must fit into the original
stream length (the next stream's boundary does not move), rawSize
is rewritten, the result is control-unpacked from the image and
compared byte for byte; if it does not match — the byte copy of the stream
is restored. Anchors are text-only.

**Verification.** Dry run `tools\replace_lab.exe <dll> "/// ScanPage_E7"
"id: root\r\n".bin <same text + snippet>.bin` (FITS: stock 22392, patched
22610 ≤ 22753) matched the live log byte for byte: `raw 137735->138526,
packed 22753<-22610 (ok)` (2.x (file stamp 3.1.x), 2026-11-14/17). As a side effect: the host's
ini parser learned to handle quotes (`color = "#8ecbff"`), otherwise `#` cut
the value as a comment.

Status: ✅ verified live (2026-11-17, user: "I can see the fps").
The qrc-editing machinery was extracted into `include\exstar_qrc.h` (shared with
laser50 [caption]). Into git — upon "put it in git".
**Retired 2026-11-27**: on vendor 2.1.0-14 the same insert, applied `(ok)` to a
resource that is byte-identical to the one it patched on 2.1.0-10, makes the hub
close itself a few seconds into the scan page. Bisected (only this module
reproduces it; the other eight survive alone and together). The readout is not
worth a hub that closes itself, so the module is gone; manager 1.7.1 deletes a
leftover `modules\fps.dll` through its legacy list, because the host enables
every DLL it finds.

### 3. laser50 — 25×25 laser lines + "50 lines" caption (merged with item 4)

**Goal.** Widen the line range: `(3,21,3,21)` → `(0,24,0,24)`;
the cloud includes all 25+25 lines.

Knowledge from the community patchset. `algorithmLzy.dll`, function `set_match_plane_id_vulkan`;
his was a static edit of values in the calling module's data, never
verified live, tied to a version.

**RE (2.x (file stamp 3.1.x), algorithmLzy 2.1.908.63).** The export
`?set_match_plane_id_vulkan@Sn3DAlgorithm@@YA?AW4RetVal@1@PEAXAEBH111@Z`
is unique (there is also `..._opencl`, imported by nobody); the body — logging and a
tail call to `FUN_1804b24b0`, which writes four ints to
`ctx+0x25534/38/3C/40`. The range is set by **the caller**: the only
importer in the directory — `SnAlgAppPlat.dll`, loaded dynamically (no
EXE links it) — the process host is identified via the module's log.

**Implementation.** `modules/laser50` (v1.1.0, caption merged in): a detour
via `host->hook` on the export (found by export NAME through the shared
`include\exstar_export.h`, no patterns/RVAs needed); on an exact
match of the arguments with `from_* = (3,21,3,21)` the original is called with
pointers to our copy `to_* = (0,24,0,24)`; other calls
(7-line mode) pass through transparently. strict + a log of the first N calls =
the verification trace. `needsSiblings=TRUE`: the module lives in the pipeline's
processes, the manager keeps the sibling whitelist in sync; the second
half [caption] (see item 4) lives in the UI process.

**Verification.** Offline: the export found exactly once, the value flow
confirmed by decompilation (Ghidra). Live (2026-11-17, scanner): log
`laser50: call N: (3,21,3,21) -> remap` + the user confirmed
"25×25 lines there". Rollback: `enabled=0`.

Status: ✅ verified live (v1.1.0 = lines + caption, 2.x (file stamp 3.1.x), 2026-11-17).
Into git — upon "put it in git".

### 4. captions — laser mode captions → MERGED with item 3 (laser50 v1.1.0)

There is no separate module anymore: the "50" caption is meaningless without 25×25 and
vice versa, so the feature was folded into `modules/laser50` as
the [caption] half (sub-switch `captions = 1` in laser50.ini).
The knowledge and lessons were moved into `modules/laser50/README.md`:

- **RE (2.x (file stamp 3.1.x)).** The qrc record `ScanSettingModelProviderLaser` in
  ScanPage_E7.dll (@file 0x98C90E): `qsTr("%1线").arg(
  $scanSettingModelLaser.crossLaserLineShowNum)` (=39) and its twin
  `parallelLaserLineShowNum` (=7); the Chinese characters are the translatable SOURCE
  (the .qm catalog yields "%1 lines" in EN).
- **Implementation.** Only the argument is edited: `.arg(...crossLaser...Num)`
  → `.arg(50)`; the catalog key stays intact → the UI language is preserved. Content gate:
  anchor×1 && pattern×cap_expected; re-deflate ≤ original length
  (9587 ≤ 9777).
- **Lesson from v1.0.0 (do not repeat).** Replacing the `qsTr("%1线")` literal itself
  breaks the catalog lookup and dumps raw text into all locales
  (the English UI showed the Russian "lines" caption). Rule: do not reword the
  translatable source — change only the value being formatted.
- **Verification.** Live (2026-11-17): `laser50: caption ... 1
  caption(s) rewritten (ok)` + screenshot `50 lines` / `7 lines`.

Status: ✅ verified live inside laser50 v1.1.0 (2026-11-17).

### 5. fitfill (retired 2026-11-27) — Zoom to Fit filling the whole frame

**Goal.** Ctrl+D / "Zoom to Fit" fills the frame by width/height,
a repeat press correctly re-fits.

Knowledge from the community patchset. The chain QML → `Sn3DCanvasView::fitView` →
`FitOperationAuto` — a false lead: the constants 3.5/0.25 had no effect on the
menu item (verified live). His final edit — the byte `01→00` in
`librenderkit.extensions.digit.dll` (file offset 0x171D68);
he never determined its semantics, and the offset is version-dependent.

**RE (2.x (file stamp 3.1.x)) — semantics found.** In the current file the same byte sits at the
same place (pattern `B2 01 48 8B C8 FF 15 96 FA 0C 00`, file↔RVA delta
0xC00, RVA 0x172967, inside `Sn3DCanvasView::init` @0x172070):
`mov r10b, 1` — an argument of the call to
`CustomizeManipulator::setIsZoomOptimization(bool)`, an export of
`librenderkit.dll` (`?setIsZoomOptimization@CustomizeManipulator@@QEAAX_N@Z`,
the import disassembled from the import table). The setter = `this[0x138] = flag`
(Ghidra). So the vendor turns on "zoom optimization" (a fixed camera
distance) when creating the view — when disabled, fit fits the model
entirely (which is exactly what the patchset author got with that byte).

**Implementation.** `modules/fitfill` (v1.0.0): a detour via `host->hook` on
the exported setter (found by export name, no RVAs needed),
forwards `force` from the ini (default 0 = mode off), a log of the first N
calls = the trace. Covers all call sites (not a single one), version-stable
by name. `needsSiblings=TRUE` (3D views are also rendered in
sibling processes).

**Risk.** The optimization mode is the vendor default; globally turning it
off may change how interactive zooming feels (it lived in the community patchset's final
edit, no complaints). Rollback `force = 1` / `enabled = 0`.

**Verification.** Live (2026-11-17): `fitfill: hooked ... forcing value 0`
+ `setIsZoomOptimization(1) -> forwarding 0` in the log; the user
confirmed: Ctrl+D fits the model into the frame.

Status: ✅ verified live (v1.0.0, 2026-11-17). Into git — upon "put it in
git".

**Retired 2026-11-27 (manager 1.7.2), owner's request.** Not by necessity: the
hook mechanism still worked end to end on 2.1.0-14 (both `setIsZoomOptimization`
and the `setEnableScanScale` call site patched and firing), but after the vendor
moved the fit pipeline on 2.1.0-10 nobody ever confirmed the visible re-fill, and
a module whose effect cannot be seen is not worth its hook. Everything learned
here stays in [zoom-fit-optimization.md](research/zoom-fit-optimization.md).

## Batch "GPU independence" (2026-11-18)

### 7. gpu_gate — integrated GPUs pass the startup check

Status: ✅ shipped 2026-11-19 (module `gpu_gate` v1.0.0, manager 1.3.9).
Mechanism, pattern anchor and safety matrix: `modules/gpu_gate/README.md`;
full startup-gate research: `docs/research/gpu-gate-amd-support.md`.
Verification: unique pattern hit + gate relaxed in both loading processes
on 2.1.0-10 (NVIDIA self-test 2026-11-19, vendor flow byte-identical:
`init_speckle gpu test result: 1` / hub `errorCode 1`); the relaxed AMD
branch is field-verified on 2.0.0-45 on a Radeon 780M. Final hardware
validation on the iGPU-only box (planned Radeon 780M PC) is scheduled for
that hardware - logs to check: `gate relaxed`, `gpu test result: 1`,
`[AMDJPEG] ... initialized` vs nvJPEG fallback.

Rejected inside this batch:
- Intel iGPU / Qualcomm Adreno unlock: would require forcing the vendor's
  second-stage "neither AMD nor NVIDIA" error into a fabricated success;
  scan quality on such devices unknown - refused without demand + research.
- VIRTUAL_GPU / CPU Vulkan unlock: same fabricated-success category; the
  speckle pipeline on a CPU Vulkan device is untested and pointlessly slow.

## Batch "scanner hub" (2026-11-19) — STARTING

A new **Scanner tab in the Mod Manager** for everything that talks to the
device itself (fan, home-network, live status, logs). Full research, the
vendor command surface, the feature matrix and a live-verification
checklist: [scanner-hub-module.md](research/scanner-hub-module.md).

### 8. Fan control — quiet the scanner (Smart Fan)

Status: **implemented and tested on the device 2026-11-29** (manager 2.1.0,
`--scanner-fan status|apply|stop|learn|restore|probe`). Every number below
comes from the scanner on the cable; the measurement log is
[fan-calibration-2026-11-29.md](research/fan-calibration-2026-11-29.md).

The collaborator's recipe was recovered by decompiling his r6.1 installer
(class `FanBinary`). His modes patch the on-disk `app_tx2` (writable rootfs +
reboot) — **not** our policy; ours is memory-only: everything lives in `/tmp`
and a reboot is the rollback.

- **The control law** (`--fan-curve pid`): a feed-forward line from
  `--fan-start` to `--fan-full` in deci-degrees, PI trim around it (integral
  authority capped at a fifth of the span, winding up only above the target),
  derivative damping, a 4-tick EMA on the temperature, a 20 PWM/s slew limit
  and a duty seeded from whatever the node holds, so attaching never moves
  the fan in one step. Measured: 4 PWM per 200 ms tick up and down through
  the whole range, against the vendor's steps of 25-77 PWM.
- **Why the loop never stops writing**: `app_tx2` writes its own duty to
  `/dev/hwmon/pwm1` about once a second and last writer wins. A duty on this
  node is a request that has to be repeated; the loop corrects a vendor write
  within one tick and the fan does not audibly move (the tachometer changes
  less than 5 % in 200 ms).
- **Why the floor is 72 and not 25**: starting this fan is a probability, not
  a duty — measured from a standstill it turned at 36 PWM in one run and sat
  still at 60 PWM in another. The old floor of 25 was below anything that
  turns it, so the fan stopped; the loop kept asking for 25 because the SoC
  was cool; the SoC heated until the ramp demanded ~100 and the fan started;
  it cooled, the ramp fell back to 25, the fan stopped. That cycle is the
  owner's "fan on, fan off, fan on", and no amount of smoothing fixes it —
  the floor itself was the bug.
- **The anti-stall rescue**: no rotation for 1 s → 0 duty for 0.5 s (a
  stalled fan's own driver has to see the power taken away before it tries
  again), then 200/255 written every 20 ms until the tachometer answers, back
  to the control law through the slew. Rescues are counted in
  `/tmp/exstar_fan.kicks` and the card turns its footer amber on a non-zero
  count. Verified live: a fan held stopped against the loop for 1.6 s was
  detected inside a second and brought back.
- **`learn` (the card's Calibrate fan button)**: stops the fan, then measures
  **every duty point as its own cold start** - the power is taken away, the
  duty is re-asserted every 40 ms so the node really holds it against
  `app_tx2`, and the point is judged on its last tachometer reading. That is
  what the device demanded: a fan held at a duty it cannot start at stops
  accepting duty (0 rpm at 66/255, then 0 rpm at 255/255, and it started again
  once the power had been removed), so walking the duty upward measures the
  lock, not the start. The bracket is narrowed by bisection, probed downward if
  the sweep never saw a stall, and then candidate duties are **cold-started
  until one starts the fan every time** - a single observation of a coin toss
  would give too low a floor. Result left in `/tmp/exstar_fan.cal` (`KICK`,
  `MARG`, `FLOOR`, `RPM`), which the card draws as a measured band and `apply`
  uses as its floor; the point being held is left in
  `/tmp/exstar_fan.cal.prog`, carried by telemetry as `FP=`, so the card shows
  the measurement in progress rather than a silent window for three minutes. A
  fan that ages or is replaced is measured, not assumed.
- `memhook`: the A64 in-process loop (hook + code cave) via `/proc/<pid>/mem`
  only, gated by the exact factory profile. The firmware on the bench
  (311 552 B, sha256 `6ff8c9e5…`) is outside that profile, so the gate
  refuses it and shell mode is what runs — by design, a refusal rather than a
  guess.
- `probe`: read-only profile report for deriving gates on new firmware.

User docs: [scanner-fan-control.md](scanner-fan-control.md). The card is a
**module switch, not a control panel**: on = our loop, off = vendor, plus
read-outs and Calibrate fan. No duty sliders — a duty knob is how the fan got
into trouble, and every parameter a retune needs is on the command line.
Idle and a four-core load were both run on the device with the loop attached:
no sample with the fan stopped, no step the ear can pick out.

### 8a. Scanner Wi-Fi visibility fix — `--scanner-wifi`

Status: **implemented CLI-side 2026-11-20/21**. One-click repair of
"phone does not see the scanner AP" (vendor regulatory table ships
5.8 GHz channels for KZ/RU/CN while local phones may not scan there —
real incident: AP on ch153). `status|restart|fix|rollback`: idempotent
narrowing of the device's own country row (channels ≤ 64), mandatory
factory backup under `%LOCALAPPDATA%\ExStarHubMods\scanner\`, AP
restart through the vendor's own init script, verified afterwards.
User docs: [scanner-wifi-channel-fix.md](scanner-wifi-channel-fix.md);
standalone equivalent `tools\scanner-wifi-fix.ps1`. The user's device
was fixed under a one-time approved exception; the tool keeps it
repairable after firmware updates. Since **manager 2.1.0** the Network
card exposes `restart` and `fix` as buttons behind a confirmation.

### 9. Home-network (STA) assistant + dashboard + log collector

Status: the **read-only dashboard shipped with manager 2.0.0** (live
verification in
[scanner-data-surface-2026-11-28.md](research/scanner-data-surface-2026-11-28.md)
§10) - the Scanner page now shows link/quality (USB NCM first, then AP),
temperatures, battery, fan, AP channel and a session journal over one
read-only ssh round trip. The **fan curve and Wi-Fi controls were added
to the card in manager 2.1.0** (roadmap items 8/8a), each running the
same CLI verb through a second copy of the exe - so the card and the
terminal share one behaviour. The remaining parts of the card - STA assistant, log
collector - are **no code**. Key facts (details in
[scanner-hub-module.md](research/scanner-hub-module.md)):

- the scanner's AP→STA capability is vendor firmware (key daemon +
  vendor AP daemon + vendor `WAPControl`/`APReboot`/`SelectWIFIChannel`/
  `SEGIP1..4` commands); a collaborator only added the missing
  PC-side entry points;
- **the stock hub does NOT see a STA scanner**: `TX2Plugin` dials a
  hardcoded `192.168.42.3` and its Wi-Fi UI makes the *PC* join the
  *scanner's* hotspot. The vendor's own model keeps the scanner address
  constant (`SEGIP`), i.e. STA is meant for networks where that address
  can be assigned — which is why a router with a wider mask makes it work
  with nothing patched anywhere.
- Dashboard is mostly a display problem: the hub already receives
  `temp`/`batteryPower`/`bCharge`/disk info plus `ZCPUTEMP`/`ZGIRDERTEMP`/
  `ZBATTERYCUR`/`ZBATTERYVTG`/`WIFIQUALITY` on the PC.
- Next input needed: netstat capture of hub→scanner ports during a Wi-Fi
  session (only for the PC-bridge option), and one live device pass over
  the verification checklist.

## Batch "manager UI" (2026-11-21 → 22) — CLOSED

Redesigned the whole manager GUI to the approved HTML mockup, shipped as
manager 1.4.0. Pure C/Win32: every page is owner-drawn (GDI+ shapes,
GDI ClearType text, double-buffered, per-frame alpha fades), the only
real child control is the app-folder EDIT.

* Pages: **Interface** (status tiles, module cards, live activity feed),
  **Scanner** (placeholder for item 9), **Settings** (folder, *Manager
  behavior*: journal toggle + zoom slider persisted in
  `%APPDATA%\ExStar\exstar_modmanager.ini`; journal log
  `%APPDATA%\ExStar\journal.log`; About; Restore stock).
* No icon fonts/tiles anywhere (typographic wordmark and card heads),
  no hover displacement (hover only warms border/shadow), custom dark
  overlay scroll thumb and no native scrollbar at any window height.
* Fixes found live: switch activation dead (`ReleaseCapture()` ran
  before the hit test and cleared the press state); a NULL deref in the
  preset band (redesign dropped child-window creation, so control
  descriptors were never seeded - now `uiSeedControls()`); worker-thread
  `MessageBoxW` could hang a job behind an invisible dialog (warnings
  now travel through the window queue and are shown by the UI thread).
* `src/manager.c` is pure ASCII: all UI glyphs (`× → « » µ …`) are
  `\uXXXX` escapes - the file cannot be mojibake'd by an editor or a
  build again (an earlier CP1251 round-trip had baked mojibake into the
  Laser title).
* CLI (`--install/--remove/--restore/--scanner-*`) behavior unchanged;
  version resources carry 1.4.0.

## Batch "merge selection" (2026-11-23) — CLOSED

Feature: choose which scans of a project participate in the **common
mesh** without deleting anything. Shipped as module `merge_select`
v1.0.0 + manager 1.5.0 (since 1.6.0 this module is named
`selective_mesh`, Selective Mesh - see the rename note at the end of the
next batch; the names below are what shipped at the time).

* Reverse-engineered the vendor selection: the whole product asks the
  single exported question `Sn3DFile!HandlePrjFile::isGenerateCloud`,
  imported only by `Sn3DMultiProjects.dll`; its common-mesh collection
  asks once per scan and a false answer takes the stock "no cloud"
  skip branch. Full evidence chain (call-site RVAs, folder-key design,
  community-patchset comparison):
  [merge-common-mesh.md](research/merge-common-mesh.md).
* The module is one export detour (no RVAs, no disk patches): folder
  path via the exported `getFolderPath()`, per-scan `included = 0`
  sections in a plain `merge-select.ini`, an auto-written
  `merge-select.map.txt` roster, answers steered **only** for
  Sn3DMultiProjects callers and **only** towards exclusion; every
  risky step SEH-guarded and fail-open.
* Verified 2026-11-23: module arms and hooks `isGenerateCloud` in the
  running hub (mod log); install made single-threaded after a startup
  race was caught in the self-test. Pending: one live multi-scan mesh
  run to confirm the excluded scan is gone from the merged result.

## Batch "eye-bound mesh selection" (2026-11-24) — CLOSED BOTH HALVES (2026-11-26)

Goal (user decision): the selection UI is the hub's own **eye icons** -
a hidden scan row must not enter the common mesh. No manager clicks, no
ini editing during work.

Status: the merge half is live and user-verified repeatedly (1.4.7, and
again with 1.5.6 on 2026-11-25): hidden eye rows are persisted as
`[uuid] included = 0` and both merge loops in `scanservice.exe` answer
`SKIP`, so the final mesh contains only the visible scans, on every press
and across restarts. The viewport half was closed out as "nothing to
intercept" on 2026-11-25 (1.5.6 evidence, see below) and then **solved
differently on 2026-11-26**: option C - re-issue the eyes after the
environment switch - is live-verified in 1.5.8, so a hidden scan now also
stays hidden on screen. Evidence:
[merge-common-mesh.md §§11-18](research/merge-common-mesh.md).

* Live diagnosis: the scan-page "Mesh" flow never queries
  `isGenerateCloud` (it applies visibility itself), a cached mesh is
  re-shown without any gate calls, and live gate objects return empty
  from *both* exported name getters. Full analysis:
  [merge-common-mesh.md §6](research/merge-common-mesh.md).
  **Corrected 1.4.6:** the Mesh flow does query the gate, but from the
  post-mesh collection in `scanservice.exe`
  (`getMeshData`, `ra=Sn3DMultiProjects+0x7E3BB`); the earlier negative
  reading came from runs without the module in that process.
* selective_mesh (then named merge_select) 1.1.x/1.2.0: identity now also read as the embedded
  QString the vendor itself uses in `getProjInfo` (`**self+0x18 → +8`),
  one-shot `idmap` fallback dump; caller probes mapped who drives the
  mesh path; **eye watch** finds `ProjectListControllerE7`'s
  QMetaObject at runtime (no RVAs), verifies method 8 =
  `setNodeVisible(QUuid, bool)`, records `uuid -> visible` - the exact
  signal the future gate will consume.
* Stability: the scanservice abort (vendor error `0x00000012`) was
  traced to running six modules inside sibling processes; reverted, and
  manager 1.6.1 refuses to enable sibling mode until modules are proven
  there one by one. `selective_mesh` needs the UI process only (the eye
  watch does; the gate half runs in the siblings).
* Shipped in 1.3.0/1.4.0: the gate reads the scan `QUuid` straight from
  the `HandlePrjFile` object (offset +0x38, the exact bytes the
  community patchset keys its uuid sections with). Live diagnosis on
  2026-11-24 showed the scan-page "Mesh Model" never reaches the gate
  from the UI process - that merge runs in the **fusion engine**
  (`Sn3DprocessManager.exe`), so eye toggles are now persisted by the
  hub into `merge-select.ini` (the same file, named
  `selective-mesh.ini` since 1.6.0) as `[uuid] included = 0/1` sections
  (1.4.0) and consulted by the gate in every process: hidden rows are
  left out of both the saved-project and the engine-built mesh, and
  the state survives restarts. `eye_gate = 0` restores stock
  behaviour.
* Sibling mode: only this module (then `merge_select`, now
  `selective_mesh`) is proven inside the sibling
  processes (it survived a full night there; the six-module config
  killed `scanservice.exe`). Since manager 1.6.4 the manager never
  rewrites `sibling_all`/`sibling_modules` at all - the proven pair
  `sibling_all = 1` / `sibling_modules = selective_mesh` is set by hand
  and left alone (manager 1.6.9 renames an existing `merge_select` token
  to the new id and nothing else), and every future sibling module needs
  its own live proof first.
  Manager 1.8.0 made the manager the writer again, with the safety moved into
  the module table: the pair is recomputed from the module cards on every
  install and remove, so a hand-written value is reported and replaced rather
  than preserved (card 10 below).
* 1.4.6 (gate finally live): three defects of the 1.4.3-1.4.5 chain were
  found and fixed - the detour compared `_ReturnAddress()` (the address
  inside the hand-built thunk, never inside the vendor image), so every
  call took the "outside the merge code" branch and no decision was ever
  applied; the thunk did not reserve the x64 shadow space before calling
  the C helper; and the wrapper capture now receives the caller's real
  return address. Hooks are restricted by `gate_exes`/`eyewatch_exes`
  (unmatched hosts keep an inert module) and the decision half runs
  under `__try/__except` after `scanservice.exe` died executing address
  1 with an earlier build.
* 1.4.7 (user-verified twice): the wrapper QUuid member is already the
  canonical struct order - converting it to wire order produced non-v4
  uuids (`F54E`/`6049`/`1D4D`), so neither the ini section nor the eye
  map could ever match. Live: `eye … -> hidden` writes
  `[uuid] included = 0`, and the next Mesh Model run logs
  `gate … excluded in .ini -> SKIP` for both merge loops
  (`ra=+0x7E3BB` collection, `ra=+0x83097` processing). The final mesh
  contained only the scan left visible; project folders untouched.
* 1.5.0 (viewport): the force-show is not a tree call at all. The scene
  is driven by **named commands** registered inside
  `sn3d.digit.scenecontrol.dll`; a hooked handler logged
  `SetModelsVisible names=[Project_2] reset=0 visible=0` and, with
  several projects open, `names=[Project_1111, Project_2, Project_1000]
  reset=1 visible=1` - "show every project again". The module locates
  that handler by anchoring on the command *name* in the plugin (no
  RVAs), reads the `QVariantMap` with the vendor's own container layout,
  and does not pass on a show-several-at-once request while one of the
  named models is hidden - so the viewport is never touched and nothing
  has to be re-hidden (no timers: that approach was rejected by the
  user). Hidden models are remembered by a hash of the model name, in
  RAM; the scene names models while the project tree uses QUuids, and
  the merge gate keeps using the `[uuid]` sections. Analysis:
  [merge-common-mesh.md §8](research/merge-common-mesh.md). Switches:
  `scene_watch` (log), `scene_filter` (act).
  **Those two log lines do not belong to an eye click or to a Mesh Model
  press** - see the 2026-11-25 entry; the filter built on them has never
  had anything to withhold.
* 1.5.1-1.5.6 (hardening the read path): the argument readers became
  pure memory inspection (1.5.0 handed a self-derived pointer to
  `QVariant::typeName`/`toBool` and the hub faulted in `Qt5Core.dll` at
  start-up - five dumps), the detour forwards all eight Microsoft x64
  slots instead of four (`SetCurrentEnv` keeps its map beyond the
  registers), the `QStringList` layout was measured against the shipped
  Qt with the shipping reader (`qt_read.h`, `tools/qlist_lab.c`,
  `tools/qlist_one.c`), and 1.5.6 walks nested values and reports the
  layout it used. No crash dump since.
* **2026-11-25, viewport closed out.** The live check (1.5.6, one
  project, three scans, eyes hidden, four presses) showed neither
  `SetModelsVisible` nor any model-naming command near a press: an eye
  click sends two `SetModelNodesVisible` (node keys of one model on one
  view), a press sends `SetCurrentEnv` twice around the merge, and the
  gate excluded both hidden scans every time. An offline enumeration of
  the plugin's registration blocks (`tools/scmd_enum.ps1`) lists **43
  commands**, of which exactly two touch model visibility and none keeps
  hidden models hidden; `keep_hide` turned out to be a
  cut-plane/`CutFaceSet` flag written to a private field, and what the
  scene says about visibility (`mainview_model_visible_change
  {cmd, view, show[], hide[]}`) is an outbound status report, not a
  switch. `onRecvSetCurrentEnv` even defers its own apply through
  `QTimer::singleShotImpl`. Conclusion: the scans coming back on screen
  are the vendor's environment redraw, not a request we can decline.
  Full evidence, ranges and reproduction recipe:
  [merge-common-mesh.md §§11-17](research/merge-common-mesh.md).
  The 1.5.6 source additionally walks a command map past an unreadable
  node (Qt's sentinel used to end the walk on the first one, which is
  what hid the keys behind `nodes=1 [type8 …]` in the log); it builds
  clean and is **not deployed** - it ships with whichever of A/C below is
  chosen, so `mod.log` and the installed dll keep agreeing meanwhile.
* **2026-11-26, viewport solved by option C - 1.5.7 then 1.5.8, both
  live.** The open choice of 2026-11-25 (A: keep the merge behaviour and
  drop the inert filter, C: re-issue the eyes through the controller's own
  slot) went to **C**. 1.5.7 called `setNodeVisible(uuid, false)` after
  the vendor's `SetCurrentEnv` handler returned; the live log proved it
  sent **nothing** - the node was already flagged hidden and an unchanged
  value produces no command anywhere between the model and the view (a
  real click always produces two `SetModelNodesVisible` within 0..16 ms).
  1.5.8 therefore *toggles*: show, then hide, through the same slot - the
  exact sequence a hand click performs - plus one deferred pass 300 ms
  later (`SetTimer(NULL, ...)` in the hub's own Qt thread) for the
  environment switch's `singleShot` redraw. Guards: it runs only on the
  thread that last entered the metacall, the borrowed controller pointer
  is passed through and never dereferenced (the vendor slot goes through a
  file-scope singleton), every vendor call is SEH-boxed, and it calls the
  *original* metacall so the .ini write is bypassed - only the final state
  is "hidden". Reported as user-verified on 2026-11-26; that report was
  later contradicted - the same viewport hold re-issued through the vendor
  slot hangs the hub (see 1.6.1 below), so the switch is off by default.
  Evidence: [merge-common-mesh.md §18](research/merge-common-mesh.md).
* **1.6.0 (2026-11-26): renamed Selective Mesh.** `merge_select` →
  `selective_mesh`, "Merge Selection" → "Selective Mesh", data files
  `merge-select.ini`/`.map.txt` → `selective-mesh.ini`/`.map.txt`.
  Behaviour is exactly 1.5.8. The rename is not cosmetic at the deploy
  layer: the host derives the module id from the DLL basename and defaults
  every `modules.ini` section to enabled, so a leftover `merge_select.dll`
  would hook the same gate twice - manager 1.6.9 therefore carries
  `merge_select` in `g_legacy[]` (deletes its dll/ini and section), copies
  its switch file to the new name first, renames the `merge_select` token
  of a hand-written `sibling_modules` list, and the module copies the
  user's selection file to the new name on first start (old file left as a
  backup). Module map for anyone reading the source cold:
  [ARCHITECTURE.md](../modules/selective_mesh/ARCHITECTURE.md).
* **1.6.1 (2026-11-26): `eye_reapply` defaults to 0.** The re-apply was
  shipped "verified" in 1.5.8 and it is not: with it on, the hub stopped
  responding after a Mesh Model press and Windows logged an Application
  Hang. The show/hide slot is a vendor metacall, and calling it while the
  post-process environment switch still owns the scene is what stalls the
  Qt thread; the show half also flashes every hidden scan on screen first.
  The user confirmed the same hang on a 1.5.7-era build, so it belongs to
  the re-apply design rather than to the 1.6.0 rename. Default off,
  everywhere (code, ini template, docs); the viewport may therefore show a
  hidden scan again after Mesh Model, while the merged mesh still excludes
  it (`eye_gate`, which never calls vendor code). Open design item: a
  re-apply that waits for scene quiescence instead.
* **1.6.2 (2026-11-26): the eye-click hang, found in a dump.** With 1.6.1
  deployed the hub still hung on eye clicks, so the module was disabled in
  `modules.ini` and the identical clicks produced no hang - ours, not the
  vendor's. A full-memory minidump of the hung process put a 100%-CPU
  thread at `readQName5()` called from `qmapDumpD()`, with the walk's own
  frame reading `sp = 1, cnt = 0` and a skip counter near 2^31: the map
  walk bounded its *pending stack* but not the number of nodes visited, so
  a non-map argument whose pointers refer back to itself is walked forever
  (no key ever parses, so the key limit never trips). The same guard
  compared `sizeof stack` in *bytes* (511) against a 64-element array, so a
  wider bogus graph would also have written over the saved registers and
  the return address. Three hard bounds now: 64 pending nodes (counted in
  elements), 256 visited nodes, and a root gate that starts a walk only
  when the root node carries a readable key. Diagnostic path only, all
  three fail open.
  Evidence: [merge-common-mesh.md §19](research/merge-common-mesh.md).

 * **2026-11-26: 1.6.2 live-verified by the user.** Eyes toggle without
   any hang, and the common mesh is built only from the scans whose eye is
   open - both halves of the module's purpose confirmed on the installed
   build (sha256 `D62DE7A2...E5FA`).
 * **1.7.0 (2026-11-26): "no eye open" no longer dead-ends the merge.**
   Hiding all three eyes and pressing Mesh Model reproduced the vendor's
   empty-input dead end: Processing stopped at ~80 %, page buttons dead,
   viewport still live, nothing lost. The receiving side
   (`PostProcess.dll!LaserMeshGenerateController::receiveProjectsData`,
   RVA `0xFF850`) skips its whole input loop when `meshList` is empty and
   leaves `hasSophyMesh` false, so the step is never reported done. The
   user's rule: if this module would hide *every* scan of a merge, that run
   must behave as if every eye were open. The scan set of the current merge
   is in the vendor's own registers at the hooked call (both senders keep
   the `QList` at `param_1+0x70` in `rdi`), so the thunk now also hands the
   helper the caller's saved registers, and `merge_list.h` reads that list
   as plain memory - no Qt call. The first version of that reader used the
   *string* header layout, and `tools/merge_list_lab.c` caught it against
   the shipped `Qt5Core.dll` (5.15.10): a `QList` header is `ref`, `alloc`,
   `begin`, `end`, slots at `+0x10`, count = `end - begin`. All lab checks
   pass, including a real `QStringList`, a container whose `begin` is 2,
   and the 11-candidate register scan accepting exactly one register. The
   guard only ever forces "include", the vendor's own cloud flag still
   decides, nothing is written back, and any doubt (list not found,
   unreadable item, id-less scan, mismatched `rcx`) means "do not
   interfere". Switch `all_hidden = 0` to keep the stock behaviour.
   **Built and lab-proven, not yet deployed** - needs the user's UAC click
   and a hub restart. Evidence:
   [merge-common-mesh.md §20](research/merge-common-mesh.md).
 * **1.7.1 (2026-11-26): the guard's precondition was wrong, and the hub
   said so.** 1.7.0 went live at 18:30 (`ah=1` in the armed line) and on
   the user's all-eyes-hidden press the guard refused to act three times
   per sender: its first check demanded the saved `rcx` equal `self`, and
   both rejected values (`0x…76E3BB`, `0x…773097`) are code addresses
   *inside the merge DLL*. Failing open, the merge stalled exactly as
   stock does, so nothing broke; but a rule of the form "register N equals
   X" is a claim about one compiler's allocation, not a fact. The
   acceptance rule is now self-validating - a candidate register is the
   list only when that list holds an item whose `+0x28` is this call's
   `self` - which is also what proves the `RegCtx` decode is aligned, and
   the lab runs it with `rcx` deliberately holding a code address. The
   first decision of every process additionally dumps the raw block, so
   the layout is measured on every vendor build instead of assumed.
 * **1.7.2 (2026-11-26): live-verified; names and records only.** With the
   fix installed the user confirmed the whole flow, and the log shows both
   verdicts from the same path: all three eyes hidden -> `all 3 scans of
   this merge are hidden - exclusions ignored, every scan goes in` and the
   merge finished (no 80 % stall); one eye shown -> `3 scans in the merge
   list (…, reg#9, self at #1, 0 unreadable) - at least one stays in` and
   only the visible scans merged. The block dump also corrected the last
   assumption: exactly one of the eleven slots reads as a list header
   (`hdrs=1`, so the decode is aligned), the list itself arrives in **`r9`**
   (not the `rdi` the decompiler's loop suggested), `self` is in **no**
   saved register, and the slot logged as `rcx` is the vendor's `rbx` -
   `RegCtx` had been laid out the other way round (the first pushed `rax`
   is at the *lowest* address). 1.7.2 renames those fields to match the
   measured order: no behaviour change.
 * **1.8.0 (2026-11-26): the eye becomes the only interface, and the
   manager loses two buttons.** The user's question - what are "Scan roster"
   and "Open folder" for? - was the right one. The product has no stock way
   to exclude a scan, so the eye-to-merge path *is* the feature; everything
   else dated from before the eye could be tied to a scan. Removed: the
   folder/name identity channels and the vendor string code they needed
   (`getFolderPath`, `getTXProjFullPath`, `QString::utf16`, `~QString`), the
   `idDump` object map, the `selective-mesh.map.txt` roster with its dedupe
   table, the `merge-select.ini` migration, and with them the roster window
   and `fbtnNames` in the manager (~500 lines, manager 1.7.0 - the card's
   file-button pair now belongs to the wallpaper module alone). Kept: the eye
   watch, the uuid binding, the all-hidden guard, the scene diagnostics.
   State is session-scoped, in line with how the product behaves (a
   re-opened project shows its scans again - observed 2026-11-24, not
   something the module can enforce). So
   `clearStaleEyeState()` drops every `[uuid]` section when the hub starts
   (hub process only - the siblings only read the file; `[Settings] enabled`
   is the user's own switch and stays), and showing an eye deletes its
   section. That also closes a real trap: 2.7 KB of sections from months of
   projects had piled up, some `included = 0` for scans that no longer exist,
   and a stale section outranked what the user could see on screen.
   The gate's decision is now pure memory inspection - master switch, uuid,
   session `.ini`, in-RAM eye map, guard. No vendor function is called there,
   which is the rule 1.5.0 taught the hard way.
   Deployed 21:17 (elevated `tools\deploy_module.ps1`, note `1.8.0_eye_only`,
   switches `verbose=1 eye_gate=1 scene_watch=1 all_hidden=1 scene_filter=0
   eye_reapply=0`): installed `selective_mesh.dll` sha256 `21EE0558...400E`,
   armed `v1.8.0` in `EXStar Hub.exe` (pid 27920) and `scanservice.exe`,
   gate hooked in both, every other host inert. The session reset ran on that
   first start and logged exactly the number measured before it: `dropped 41
   exclusion(s) a previous run left in ... - the eyes start open`. The now
   stale pre-1.8.0 header text in that file was removed with the file itself,
   so the next start writes the new one. Obsolete files deleted (backed up):
   `merge-select.ini` (pre-1.6.0 name, no reader since the migration went)
   and an orphan `marker-quality-lab.bin` from an old lab run; the
   community patchset's `mesh-selection.ini` was left alone. Module 1.8.0,
   manager 1.7.0.
   Known open question, recorded rather than papered over: a *project*
   re-open inside one run is not measured - if the vendor rebuilds the tree
   without emitting a show event per row, an exclusion made before the switch
   outlives the icon that produced it (the eye is open, the module still says
   hidden). Showing the eye or restarting the hub settles it; the `eye <uuid>
   -> VISIBLE` log line is what would prove the vendor resets it by itself.
 * **2026-11-26, pre-release sweep (same manager 1.7.0 build).** A last pass
   for leftovers found one thing a user could read wrong: the card for Zoom to
   Fit Fill showed `1.0.0` while `fitfill.c` and the arm log say `1.1.0` -
   corrected. Six defines nothing referenced are gone (`KNOWN_GOOD_PRODUCT`,
   `CKIND_NAV`, `IDC_STATUS`, `C_BADG`, `C_INK`, `LMARG`, `CD_GAPX`; the
   compile is the proof they were unreferenced), `WIN32_LEAN_AND_MEAN` stays
   because the headers read it themselves. Recorded rather than deleted on a
   release cut: thirteen `static` functions in `src/manager.c` that no code
   calls (`iniGetKeyS`, `cardHover`, `mkStatic`, `rr`, `textEllW`,
   `cardCollapsedH`, `a64Cmp`, `a64CmpR`, `a64SubR`, `a64AddR`, `a64MovR`,
   `fanGetLE64`, `fanMap2Va`) - the linker drops them, so they cost nothing
   at run time; they go out with the next UI change, where a rebuild is
   already under review anyway. The module itself has nothing left: no
   unreferenced define, no debug print, no TODO, ASCII only, and at `/W4`
   only the two C4057 annotation notices around `CreateThread` that every
   module here carries. Docs now name the borrowed source one way
   everywhere: community patchset, never a person, never a private base.
 * **2026-11-27, vendor 2.1.0-14 analysed offline: nothing has to change.**
   The new installer was read without running it, and the reader that made that
   possible is now in the tree: `tools\nsis_payload.py` (the setup is a forked
   NSIS build whose payload no archiver opens - records with a `u64` length
   whose bit 63 means deflated, `[u24 length][raw-deflate]` blocks, one record
   per file, so any single file is inflatable on its own). The reader is gated
   on ground truth, not on inference: `verify` against the installed 2.1.0-10
   tree reproduces **2992 of its 3020 files (2594 MB) by size and sha256**, the
   rest being our own injected files. Compare both payloads: 1779 named files,
   1073 identical, 703 of 710 binaries rebuilt, one new `cryptopp.dll`, nothing
   removed; of the 25 binaries the mods touch, 10 differ only in header and
   signature, 10 only in the guarded-call table plus the version resource
   (`.text` byte-identical), and 5 were really recompiled. Every compressed UI
   resource the mods read is identical at the same file offsets; the single qrc
   content change anywhere is two GLSL records in `librenderkit.dll` that are
   byte-identical after normalizing line endings. 73 anchor checks over the two
   builds: 73 equal, 0 differing. `EXStar Hub.exe` still reports the file stamp
   `3, 1, 49`, so the manager's compatibility gate is untouched, `Qt5Core.dll`
   is content-identical and still imports `WINMM.dll`, and the scanner OTA image
   `tx2_1.71_...img` is byte-identical, so the fan profile gate still describes
   the live device. Full report with the per-module table and the live
   checklist: [vendor-update-2.1.0-14.md](research/vendor-update-2.1.0-14.md).
   One residual risk is recorded honestly: the merge item layout (`self+0x18`,
   `item+0x28`, `item+0x38`) belongs to `Sn3DMultiProjects.dll`, which was
   recompiled, and an object layout is only provable against a live dump - that
   path is bounded, read-only and fails open to stock behaviour. Two dev tools
   were repaired on the way: `tools\wp_dryrun.c` (missing `windows.h`, and its
   known-good constant still pointed at the pre-2.1.0-10 JPEG slot) now reports
   `SOI @0x9974F3 slot=837517  MATCH known-good` on both payloads.
 * **2026-11-27, 2.1.0-14 installed: eight modules armed on the first start,
   fps retired, and an update turned out to delete the framework.**
   `verify` against the installed tree: 2993 of its 2997 files are payload
   records, and the 18 binaries that carry an anchor of this project are all
   size+sha256 identical to the payload, so the offline table describes what is
   really loaded. Then the two facts the offline pass could not see. (1) The
   setup **replaces the application directory**: `winmm.dll`, `winmm_real.dll`,
   `ExStarRec.dll`, `modules\`, `modules.ini` and `exstar_mods.state` were gone
   when it finished (the hub had already written its own `setting.ini` again).
   Nothing of the framework survives an update, so a Mod Manager run - and a
   copy of `modules\*.ini`, which holds the tuning - is part of updating.
   (2) **fps closed the hub.** The insert applied `(ok)` on a resource whose 70
   zlib records are byte-identical to the build it worked on, and 12-15 s later
   the process was gone, before the scan page finished instantiating. Bisected
   by flipping `modules.ini`: no module yes, all nine no, the half that contains
   fps no, the half without it yes; then one at a time - popup_dim yes, gpu_gate
   yes, marker_quality yes, marker_inframe yes, **fps no**. No WER record, no
   QML error line, nothing in `mod.log`: a silent exit, i.e. exactly the class of
   thing an offline anchor table cannot predict. Retired with manager 1.7.1,
   which carries `fps` in the legacy list so a leftover DLL cannot come back
   enabled by default.
   Everything else anchored on the first try, at the predicted addresses:
   gpu_gate `0x1AB6B5`, marker_quality stub `renderer+0x130320` with its
   `.rdata` slot at the *new* `0x28CAE0`, laser50 export remap, popup_dim
   `verified=5 restored=0 fault=0` per target, selective_mesh
   `hooked HandlePrjFile::isGenerateCloud` plus the armed eye watch, and
   **fitfill's own two hooks firing** - `scan scale forced to 1 at
   sn3d.digit.scenecontrol.dll+0xC4865` and
   `setIsZoomOptimization(1) -> forwarding 0` - which pays the log half of the
   open regression below. wallpaper correctly declined (its `wallpaper.jpg` is a
   user file and the update took it): stock background until *Choose file…* is
   used again. And the one assumption only a live merge can pay came back good:
   with two of three eyes hidden, the guard read the merge list in r9 with
   `self at #1, 0 unreadable`, the two hidden scans got `-> SKIP`, and the
   vendor reported `meshFinished` - so the `Sn3DMultiProjects` item layout
   (`self+0x18`, `item+0x28`, `item+0x38`) survived its recompilation and
   `merge_list.h` needs no fresh dump. That was also selective_mesh 1.8.0's
   first live run (eye click → shared ini → the merge caller's answer).
   Two modules left the set that same day: **fps**, forced by the vendor build,
   and **fitfill**, at the owner's request (its two hooks fired, but its visible
   effect had never been confirmed since 2.1.0-10 moved the fit pipeline) -
   manager 1.7.2 carries both in the legacy list, seven modules remain
   (Marker In-Frame left later the same day, cards 10 and 11 below: six).

## Batch "the card is the whole switch" (2026-11-27) - manager 1.8.0

### 10. Any module alone, any combination, and OFF meaning OFF

**Symptom.** The Marker Quality card said ON, its render side hooked and
logged in the hub, and no marker ever changed color: every sibling process
printed `host: skipping 'marker_quality' (not in sibling whitelist)`. The
scan side - the only place frame observations exist - was never loaded, so
the palette stayed empty while the UI said the module was enabled.

**Cause.** Two switches described one module. `[marker_quality] enabled` came
from the card; `[host] sibling_all`/`sibling_modules` had been hand-maintained
since 1.6.4, when a writer that trusted an unverified `needsSiblings` flag
re-armed a six-module configuration inside `scanservice.exe` (2026-11-24:
`0xc0000409` in ucrtbase, which the vendor surfaces as error `0x00000012` on
project open). That fix traded a loud failure for a quiet one, and
`needsSiblings` was dead code nothing read - with guessed values, because
popup_dim, laser50 and gpu_gate said TRUE without ever having run there.

**Implementation** (`writeSiblingKeys()` in `src\manager.c`):

* `siblingCapable` replaces `needsSiblings` and holds only what is proven:
  `marker_quality` (frames arrive only in `scanservice.exe`) and
  `selective_mesh` (the post-mesh data is built only there).
* On **every install and every remove** the manager rewrites `sibling_all` =
  "some enabled module is capable" and `sibling_modules` = exactly those
  modules. `modLive()` applies the host's own rule (`isModuleEnabled`: the DLL
  is present and `[id] enabled` does not say 0), so a card that is off - or
  whose payload was deleted by hand - is listed nowhere.
* `migrateRenamedIds()` is gone: renaming a token in a list that is rebuilt
  from the toggles anyway is meaningless.
* A changed pair is reported in the job notes (`Scan-service injection:
  <was> -> <now>`), so a hand-edited `modules.ini` is visible instead of
  silently winning. `[host] dev_all`/`dev_modules` are not touched - the host
  lets `dev_all` win, which stays the developer's override.

**Rule going forward.** The card is the only switch a user has, so any
combination of cards (one module, several, all) has to work without editing
`modules.ini`, and switching a card off has to leave nothing of that module in
any process. A module enters `sibling_modules` only after a proven run in that
process; the flag in the module table is the record of that proof.

### 11. marker_quality 1.1.0 → 1.1.1 - the outline carries "in view", Marker In-Frame retired

The ask: one module owns everything a marker shows when the scanner detects
it, and the size module goes. The disc keeps showing quality; the outline
shows the in-view state (blue for the first test), so quality stays readable
while the marker is still being scanned.

* Detection is unchanged: read back the disc uniform the vendor just wrote
  (`R >= 0.55, G <= 0.38, B <= 0.38` = the node is in `CURRENT_MARKER`).
* The output moves to `frontExternalColor`, which the vendor never writes at
  runtime ([marker-pipeline.md 8.3](research/marker-pipeline.md)), so no
  channel has to be fought for and no GL detour is needed at all. Measured
  2026-11-27 it is not resolvable by name on a marker, and section 12 records
  where it turned out to live and how it is written today.
* In view the highlight goes into an entry on the marker's own `StateSet`,
  made when the marker has none (`getOrCreateUniform`, `Type` copied from the
  disc uniform) and armed with `OVERRIDE_VALUES` - without that bit a
  `StateSet` loses to the vendor's one below it. Out of view the entry is
  removed, which hands the ring back to the vendor's channel with whatever
  value it holds then, so no "not in view" color had to be invented.
* Nothing about the channel is remembered from one frame to the next: the
  marker's own uniform map is read again each time, because the vendor
  replaces markers while it scans. An entry that holds a color this module
  never paints belongs to the vendor and is left alone, with a line in
  `mod.log` saying so.
* New ini knobs: `inframe` (0 = the stock look, colors keep working),
  `inframe_r`/`inframe_g`/`inframe_b` + `inframe_a`,
  `inframe_where = ring|disc` (the look can be A/B'd live, no rebuild),
  `inframe_create = 1` (make a channel when the scene has none),
  `hide_red = 1` (an in-view marker with no quality data yet shows a white
  disc instead of the vendor's red).
* `marker_inframe` retires with it: gone from `build.ps1` and the module
  table, `g_legacy[]` deletes its dll/ini/section on install, and the
  manager's `--scale` knob (that module's only slider) went with it - an
  unknown option is now reported instead of ignored.

**Status as of that round: manager and quality path live, the outline not yet
seen.** Measured on 2026-11-27 with 1.8.0 installed: the hub and
`scanservice.exe` both ran the sibling rule (`Scan-service injection:
selective_mesh -> marker_quality,selective_mesh`, no abort - the one combination
the 2026-11-24 crash was about), and a scan confirmed the quality colors
(`palette=1/54`, `qdisc` growing). `getUniform` resolved `frontExternalColor`
for no marker at all, and that is where section 12 starts.

### 12. marker_quality 1.1.2 → 1.1.8 - the three live rounds that found where the ring lives

1.1.1 shipped with the outline written into the channel it could resolve. It
could not resolve one, and the reason turned out to be the interesting part:
`StateSet::getUniform("frontExternalColor")` answers NULL for every marker,
while the ring still paints - the vendor's shader reads that uniform from a
`StateSet` *below* the marker, and the walk that finds it is not the API.

* **1.1.2 - 1.1.4** read the `StateSet`'s uniform map by hand, with the layout
  taken from `getUniform@StateSet@osg` (RVA `0x14e310`) instead of guessed: map
  at `StateSet + 0xb0`, header root at `header + 8`, `_Isnil` at `node + 0x19`,
  the key `std::string` at `node + 0x20`, the `Uniform*` at `node + 0x40`, the
  entry's override bits at `node + 0x48`. One round of this was lost to walking a
  `std::map` with the offsets of Qt's `QMap` - the module walks both, and the
  wrong pair produced a confident wrong conclusion.
* **Measured (1.1.5 / 1.1.6):** a marker's own map holds **only**
  `frontInnerColor`; `frontExternalColor` sits one `StateSet` below it and two
  different markers reach the **same** uniform, whose entry mask reads `0`. So
  the vendor's channel is read-only for this purpose - one write there outlines
  the whole field. The marker gets a channel of its own, and OSG lets a
  `StateSet` win against one below it only when its entry carries
  `OVERRIDE_VALUES` (`osg::State::pushUniformList`, RVA `0x18003b770`);
  `getOrCreateUniform` inserts with `1 & 6 == 0`, so the bit has to be armed by
  `addUniform(Uniform*, mask)`.
* **1.1.7** painted the first outline the owner saw - and lost it after a moment.
  The log explained it: `made=163` channels for 49 markers, `outline=207`. The
  module kept the pointer it had resolved, and the vendor replaces markers while
  it scans, so the writes went into objects the scene no longer drew. The cache
  is gone: the marker's own map is read again every frame.
* **1.1.8** removed the other remembered state. "The channels I made" was kept in
  a table so a vendor entry would never be mistaken for one of ours, but that
  table only shrinks when a marker is seen leaving the view - and under a scanner
  a marker is replaced, not taken out of view. `made=1025 live=1024` for 49
  markers, then the module's own guard switched the cue off while every counter
  still looked healthy. Ownership is now read from the object: an entry holding
  the highlight color can only have been painted by this module, and one holding
  anything else is left to the vendor. Out of view the entry is removed
  (`StateSet::removeUniform`), so the vendor's ring paints again with whatever it
  holds at that moment - no "not in view" color had to be invented.

**Status: live-verified by the owner 2026-11-28** on 1.1.8 (file stamp 3.1.49,
product 2.1.0-14): the blue outline shows on markers the scanner sees and the
quality colors are unaffected (`qdisc` and `outline` both growing, no refusal
lines). One path has still not fired in a run: `restored=0` in every heartbeat,
because a marker that leaves the field is replaced rather than re-drawn out of
view, so removing the entry is a safety net rather than the normal route.

**Shipped as v1.8.0** (2026-11-28). The tag points at the commit that built
`release\ExStarModManager_1.8.0.exe`; the GitHub release carries that binary and
`HOWTO-INSTALL.txt`, and both were downloaded back and hashed against the build
tree before this line was written - the hashes in the release notes are the
hashes of the artifacts.

### 13. gpu_gate did nothing on the real iGPU machine - fixed in manager 2.0.0

**Symptom.** The Radeon 780M field machine, card ON: the splash still stops at
the stock "requires NVIDIA GeForce RTX 3060 Laptop GPU / Vulkan 1.2" dialog and
quits. `mod.log` shows `gpu_gate v1.0.0 armed in pid=...` for the hub only; the
scanservice host line says either `skipping 'gpu_gate' (not in sibling
whitelist)` - or, with only gpu_gate's card enabled, `sibling_all` is 0 and
scanservice never wakes the host at all.

**Cause.** The byte this module flips belongs to a function that runs **only
inside `scanservice.exe`**: the hub publishes `checkCuda`, the wrapper plugin in
scanservice calls `Sn3DSpeckleNew::device_detect`, and the hub just consumes the
returned `errorCode`. Patching the hub's own copy of the DLL - the only place a
non-sibling module ever loads - is inert. Section 10's rewrite evaluated
`gpu_gate` together with popup_dim and laser50 as "said TRUE without ever
having run there", but for gpu_gate that verdict is false: its shipped
self-test (2026-11-19, gate relaxed at `0x1AB6B5` in **two** processes) ran it
inside scanservice successfully - on hand-written sibling keys
(`tools\mrsel11_run2.ps1` lists gpu_gate explicitly). In other words no
manager-written production configuration since 1.6.3 ever put gpu_gate where its
byte matters, and every green lab result sat on a hand-edited `modules.ini`.
The friend's older-version mod was unaffected because it acted directly in the
scan-service side of the old product instead of going through this whitelist.

**Fix** (shipped in manager 2.0.0): `siblingCapable` restored to TRUE for gpu_gate. The
safety question the flag also answers is settled by the same record: the module
has no hooks and no exported-name detours - one SEH-guarded byte write and one
worker thread - and it ran alone inside scanservice both on 2026-11-19 and
during the 2.1.0-14 live migration check, while the 2026-11-24 abort belongs to
hooking modules. Machines installed with 1.8.0 need one run of the new manager
(any install or remove rewrites the two keys), or a manual
`sibling_modules = ... ,gpu_gate`.

**Rule this writes into section 10's own rule.** "Enters `sibling_modules` only
after a proven run in that process" also binds *removals*: taking a flag away
has to require the same proof as granting one, because for a module whose work
happens in the sibling process a whitelist miss is not a missing feature - it
is a silent death of the whole module.

## Batch "one switch for the logs" (2026-11-28) - shipped in manager 2.0.0

**Ask (owner).** A Settings item for extended logging - off by default, switched
on and off from the window, "so nobody has to edit that switch by hand" - and a
proper GitHub icon with the project link in the About card.

### 14. Diagnostics: one switch writes both levels of the log

`[host] log` is the single truth for module logging: `host.c` gates every `ExLog`
call on `g_logging`, so with it at 0 nothing reaches
`%LOCALAPPDATA%\ExStarHubMods\mod.log` whatever a module asks for. The per-module
`verbose` key is the second tier (per-call detail: pattern hits, per-scan
decisions, the marker heartbeat). The new **Diagnostics** card on the Settings
page writes both - `[host] log` and every installed module's `verbose` - and
reads them back when the page is entered and on every `refreshChecks()`, so the
switch shows the files as they are even after a hand edit. The shipped default
is off: `[host] log = 0` and `verbose = 0` in all six module templates.

The flip is **not** applied by restarting anything. The status line says "takes
effect when EXStar Hub restarts" and nothing else happens: a manager that killed
the hub to apply a logging preference would be deciding when a scan may end. The
switch survives install, remove and *Restore stock*: install adds `[host] log`
only when the key is absent, and a module's ini template is written only when
that module's ini does not exist yet.

The control is not a third entry of `g_ctrls[]`: that array is sized by
`g_modCount`, and `g_ctrls[g_modCount + 2]` is `CTL_SLIDER(0, 0)`, the zoom
slider. It is a standalone `ExCtrl` with a sentinel index (`DSW_IDX -8`, next to
the journal's `-7`), so hover, press and paint treat it like any other control
without touching the module list.

The first build of this card **closed the manager on the first flip**: the
status text chose its format string with a ternary whose OFF branch had one
`%ls`, while the argument list started with the module count - `swprintf` read an
`int` as a pointer. One format string, one argument list, both branches covered;
the offline click test below is what closed it.

`iniSetKeyFile()` (the flat ini editor behind this switch) now changes the
**value only**: it keeps the line's indentation, the key and the padding that
lines the `=` signs up, and the comment behind the value. The earlier version
wrote `key = value`, which flattened `marker_quality.ini`'s
`verbose          = 1     ; 0 keeps quiet: ...` line and ate the comment - these
files are meant to stay readable by hand.

### 15. Save report: the file a bug report should carry

One click writes a UTF-8 (BOM) text file - Desktop first, then `%LOCALAPPDATA%`,
then `%WINDIR%`, each candidate opened for real instead of assumed writable - and
selects it in Explorer. It holds: manager, host and vendor versions, Windows
build, machine name, the application folder, the raw `modules.ini`, every
installed module's ini, the last 256 KB of `mod.log`, the last 64 KB of the
manager journal, and the project URL at the end. The host version is read back
from the newest `ExStarRec host <ver>` banner line in `mod.log` - the copy that
actually ran - not from the manager's own table.

Nothing beyond what the logs already hold: no scan data, no project names, no
account information. `UBR` is read as the `REG_DWORD` it is (a string query left
the line reading `26300.?`), and a build >= 22000 is reported as Windows 11,
because `ProductName` still says "Windows 10" there.

### 16. About: the GitHub mark is drawn, not pasted

The mark is the official simple-icons octocat path (24x24 viewBox, `M`/`C` only)
compiled into `src/ghpath.h` and filled through GDI+ `AddBeziers`, so it stays
crisp at any UI zoom and adds no bitmap to the single-file exe.
`tools/ghpath_lab.c` is the offline check - it parses the same literal and prints
the figure count, the segment count and the bounding box (one closed figure, 25
cubics, 24.000 x 23.498); it caught a literal that had silently lost four
spaces. The row answers even while a job has the rest of the page disabled,
because opening a browser writes nothing.

**Verified offline** (asInvoker test build against a copy of the install tree in
TEMP): both flips wrote `[host] log` and all six `verbose` keys in both
directions, `marker_quality.ini`'s padding and trailing comment survived, the
manager stayed up through both flips and the report, and the report came out as
one readable 273 KB text with every section. **Live check owed by the owner**:
switch ON, restart the hub, `mq:` lines appear in `mod.log`; switch OFF, restart,
silence.

## Batch "scanner live dashboard" (2026-11-28) - manager 2.0.0, CLOSED

The Scanner page stopped being a placeholder: it is now the read-only half of
roadmap item 9, laid out to an approved HTML mockup (`scanner_ui_mockup.html`,
kept in the repo as the design authority). One ssh shell line per poll
(`SCAN_TELE_CMD`: `echo KEY=$(cat node)` reads plus the tail of the vendor
log) costs the whole dashboard a single connection; USB NCM `192.168.40.3` is
tried first, then the AP `192.168.42.3`, and the last good transport is tried
first after that. The thread polls only while the page is visible (5 s healthy,
12 s after a failure), a double-click nudges an immediate probe, and the
Activity card journals state transitions. Nothing is ever written to the
scanner - the fan and Wi-Fi control modules that will add those buttons arrive
separately, so the buttons render disabled and say so.

* Provenance of every displayed value, the full read-only verification
  checklist and the live run-through:
  [scanner-data-surface-2026-11-28.md](research/scanner-data-surface-2026-11-28.md);
  two devices facts worth repeating: the `Shining3d-power` supply class entry
  is a kernel test stub and is never shown, and the vendor fan loop tops out
  near 14 200 rpm.
* Live-verified by the owner 2026-11-28 over USB NCM: 91 % link, 36.0 °C SoC,
  battery 83 % / 4.053 V / +0.18 A, fan 5 789 rpm @ duty 102, AP `ENABLED`
  ch 40 inside the local whitelist, journal transitions recorded; the AP
  address was down and the transport fallback showed exactly the planned
  per-attempt diagnostics (`usb rc=... | ap rc=...`).
* Pre-release pass: journal snapshot and telemetry publish moved fully under
  the critical section (the painter can no longer read a half-filled struct),
  card-plate/bar/KPI boilerplate deduplicated, dead fields removed; debug and
  release builds clean, GUI smoke pixel-identical to the verified layout.

**Shipped as v2.0.0** (2026-11-28) - the first MAJOR bump, the owner's call to
mark the new screen; the same code built internally as 1.8.1 (Diagnostics,
report, About mark, gpu_gate sibling fix) and 1.9.0 (dashboard), neither of
which was ever published. The tag points at the release commit; the GitHub
release carries `ExStarModManager_2.0.0.exe` and `HOWTO-INSTALL.txt`, and both
were downloaded back and hashed against the release-notes table before this
line was written (exe `bd5f25db..c73dbc9`, HOWTO `5b9e81b7..0b15f737`) - the
hashes in the release notes are the hashes of the artifacts.

## Batch "scanner control cards" (2026-11-29) - manager 2.1.0, built and passed on the device

The two controls the 2.0.0 dashboard left disabled now work: the Smart Fan
card drives the fan and the Network card drives the AP, each wired to the
documented CLI rather than a second, divergent code path.

* **One truth per verb.** Every control on the page - the fan switch, the
  Calibrate button, both AP buttons - spawns a second copy of this same exe
  with the exact `--scanner-fan` / `--scanner-wifi` arguments and reads its
  stdout back through an anonymous pipe. The GUI can therefore never claim
  something the command line would not do; the child writes its own
  pid-named askpass file, so the read-only poll thread is never disturbed.
* **The fan card was designed twice in one day, and the device decided.**
  The first shape was a control panel: AUTO / FIXED / OFF pills and DUTY /
  START / FULL sliders. It was built, driven through a fake-telemetry test
  build, and then measured against - and measurement removed it. The fan
  turned out to have no safe duty for a human to pick: it starts at a
  probability, not at a duty (see
  [fan-calibration-2026-11-29.md](research/fan-calibration-2026-11-29.md)),
  so a knob is exactly how the old `--fan-min 25` produced the "fan on, fan
  off" complaint the owner hears. The card is now a **module switch plus a
  read-out**: on runs the loop, off leaves the vendor curve alone, and the
  one action is Calibrate fan. Every parameter stayed on the command line,
  where a retune is a documented call rather than a slider position.
* **Control law.** `--fan-curve pid` is a feed-forward line between
  `--fan-start` and `--fan-full` in deci-degrees with PI trim, derivative
  damping, a 4-tick EMA on the temperature and a 20 PWM/s slew limit, seeded
  from the duty already on the node so attaching never moves the fan. The
  loop records `MODE HOLD MAX DUTY` in `/tmp/exstar_fan.mode`, and
  `SCAN_TELE_CMD` echoes `FL=` (our loop attached?) and `FM=` (that line),
  so the card shows the policy actually running - from this GUI, the CLI or
  another PC. `auto|fixed|off` remain for hand-tuning; `stop` removes the
  mode file.
* **The loop keeps the node, and rescues the fan.** `app_tx2` re-writes its
  own duty to `/dev/hwmon/pwm1` about once a second (last writer wins), so
  the loop writes every 200 ms instead of once. On top of the control law it
  watches the tachometer: no rotation for a second is a stall, and the
  rescue is 0 for half a second and then a strong duty re-asserted every
  20 ms (at 250 ms a stopped fan was measured not starting even at 255/255),
  returning through the slew. Rescues count in `/tmp/exstar_fan.kicks` and
  turn the card's footer amber.
* **`learn` / Calibrate fan.** Stops the fan and measures every duty point as
  its own cold start - bracket by bisection, probed downward if the sweep never
  saw a stall - then cold-starts candidate duties until one of them starts the
  fan every time, and leaves `KICK/MARG/FLOOR/RPM` in `/tmp/exstar_fan.cal`.
  The card's band and the loop's floor come from those numbers and are marked
  "measured"; until a machine is measured they come from the compiled constants
  and say so. The point being held is exported in
  `/tmp/exstar_fan.cal.prog`/`FP=` and shown in the card's band line, because
  the measurement runs about three minutes.
* **Safety held.** Polling is still strictly read-only; writes are the fan
  and Wi-Fi verbs, one action at a time, each behind a named confirmation
  (the AP buttons warn about the ~15 s Wi-Fi blip). RAM-only everywhere,
  reboot-restores, SSID/psk/serial never shown or logged, and no AP on/off
  switch by design (switching the AP off over the AP is unrecoverable in one
  click). Nothing fan-related is stored in the manager ini any more: the
  device's `/tmp/exstar_fan.{mode,state,cal,kicks}` are the only record, so
  two PCs cannot disagree and a reboot cannot leave a stale wish behind.
* **The tall-row layout**: the fan row grew to hold its band and button and
  the Thermal map now spreads its five rows to fill the height; the grid
  scrolls under its section label and stale hit-rectangles are cleared each
  frame so a click is always the pixel just drawn.
* **Live pass on the scanner (2026-11-29, USB NCM).** Idle plus a four-core
  load plus cooldown, 750 samples at 100 ms with the loop attached: zero
  samples with the fan stopped, the duty ramping 4 PWM per tick in both
  directions, and the only jumps in the trace are the vendor's own writes
  landing between two of our ticks. A fan held stopped against the loop for
  1.6 s was detected inside a second and restarted by the rescue.
  `--scanner-fan learn` ran end to end several times and each time the device
  corrected the test: the first version wrote each sweep point once, so the
  vendor overwrote it and the "measured curve" was the vendor's - points are
  now re-asserted every 40 ms and judged on their last reading; the next
  version walked the duty upward, so a point reached through a motor the
  previous point had locked read 0 rpm even at 255/255 - every point is a cold
  start now, and a sweep that sees no stall probes down instead of
  extrapolating. Confirmed floors across the corrected runs: 44, 47 and
  58/255, all below the compiled 72, which is what a machine that has never
  been measured runs on. The point being held was read off the device mid-run
  through the new `FP=` telemetry field.

**Manager 2.1.0** (MINOR: a new user-facing capability) - built, and the
live-device pass (fan module, calibration, stall rescue, AP restart, channel
fix rollback) is done; the tag is the owner's call.

## Open regressions

| Item | Since | Status |
|---|---|---|
| fitfill had no effect on 2.1.0-10 → **CLOSED by retirement** | vendor update 2.1.0-10 | diagnosed 2026-11-19: the flag it forces is dead code on the new fit pipeline (analysis: [zoom-fit-optimization.md §6](research/zoom-fit-optimization.md)); replacement anchor found the same day - the `setEnableScanScale(false)` call site in `sn3d.digit.scenecontrol.dll` ([§7](research/zoom-fit-optimization.md)), implemented in fitfill 1.1.0 (import-name-anchored in-memory byte patch). The module then retired with manager 1.7.2 (owner's request, 2026-11-27), so this row closes here: what was proven and what never was are both written up in [zoom-fit-optimization.md](research/zoom-fit-optimization.md). |
| selective_mesh labels a kept scan "scan id unreadable (fail-open)" | since the 1.4.x reason table | found while reading the 2.1.0-14 merge log (2026-11-27): `decideCloud()` starts `why` at `WHY_NOID` and only overwrites it when a scan is hidden, so a scan nobody ever hid is reported with the fail-open label - while the same line prints its uuid (`gate uuid=6D894BEF-…`). The verdict (`-> include`) is correct; only the word lies, and it makes a healthy log look like a degraded one. Fix is a fifth label ("no eye state") plus a module rebuild and redeploy - not worth a version bump on its own, take it with the next real change |
| manager window was fixed-size | before 1.3.10 | fixed in manager 1.3.10: `WS_OVERLAPPEDWINDOW` (resizable, minimize, maximize), `WM_SIZE` re-layout of width-dependent controls, `WM_GETMINMAXINFO` floor. Visually confirmed 2026-11-22 during the 1.4.0 UI redesign (any height re-flows the grid; the stock white scrollbar that surfaced at short heights is gone - the only scroll thumb is the custom dark overlay). |
| the outline's "leave the view" path has never fired in a live run | 1.1.8 | measured 2026-11-28: `restored=0` in every heartbeat of a real scan, because a marker under the scanner is replaced by a new node rather than re-drawn out of view, and the module only ever paints a marker that is in view. So `StateSet::removeUniform` (the hand-back that guarantees nothing stays lit) is a safety net whose trigger has not been observed. It cannot be forced from outside; it shows up the first time a marker is drawn out of view with the entry still on it |
| gpu_gate did nothing on the iGPU field machine (card ON, stock RTX 3060 dialog) | manager 1.8.0 | **CLOSED by manager 2.0.0**: batch 10 stripped `siblingCapable` from gpu_gate, but its target function runs only inside `scanservice.exe`, so the module stopped reaching the one process where its byte matters - no manager-written whitelist had ever included it since 1.6.3; the lab passes ran on hand-written keys. Flag restored; affected machines need one fresh manager run. Full write-up: batch "the card is the whole switch" §13 |
| `mod.log` says "ExStarRec host 1.2.0" while the product is 1.8.0 | since the first public snapshot | recorded 2026-11-28: `HOST_VERSION` in `src/host.c` is the host's own number and that file has not changed since the snapshot the public history starts at (8725cf2, manager 1.3.7), so no number is wrong - but a user reading the log has nothing to tell that apart from a stale build. With the next host change: stamp it with the product version, or make the banner line say which manager installed it |

## Rejected

- **6. English keyboard layout on the pre-start screen** (PrestartCheck.dll) —
  the user does not need it (decision 2026-11-14).
- Contour during supplemental scanning (the unstable setFrameMatrix chain, the patchset author
  himself rolled it back) — not taken without an explicit need.
- Bypassing the resolution check on import, forcing Mesh Editing's isEnabled
  (breaks the left panel), edition/terminology cosmetics.
- The hardware part of the TX2 (Wi-Fi/IP/MAC/buttons/web portal) — was
  out of the framework's scope; scope revised 2026-11-20/21: device
  tools now exist as manager CLI (`--scanner-wifi`, `--scanner-fan`),
  still injection/memory-only with reboot rollback, no vendor-file
  patching (the one country-table exception was a user-approved
  one-time repair).

## External circumstances

- **Vendor 2.1.0-14 is out and has been analysed offline (2026-11-27); installing
  it is the user's call.** Nothing in this repository has to change for it:
  73 anchor checks over both installer payloads came out equal, the file stamp
  the manager gates on is unchanged at `3, 1, 49`, and the injection anchor
  (`Qt5Core.dll` importing `winmm`) is a byte-identical file. Report, evidence
  commands and the live checklist:
  [research/vendor-update-2.1.0-14.md](research/vendor-update-2.1.0-14.md).
- **How to inspect a vendor update before installing it** (the step that used to
  read "unpack the update", which no archiver can actually do):

      python tools\nsis_payload.py index  "EXStar Hub_v<new>.exe" new.json
      python tools\nsis_payload.py verify old.json "<app dir>"   # gate the reader
      python tools\nsis_payload.py extract new.json AppUi.dll    out\

  `verify` against the installed tree is what makes the rest trustworthy; then
  run `tools\dim_dryrun.exe`, `tools\zrc_lab.exe` and `tools\wp_dryrun.exe` over
  the extracted DLLs (each takes the DLL file plus, where needed, the shipped
  `zlib1.dll`) and fix anchors offline before anything is installed.
- All batch anchors are pattern/name-based; breakage on update is ruled out
  by the architecture, only a silent patch skip is possible. The one class of
  assumption a file cannot prove is an object layout in a recompiled vendor
  binary - currently the merge item of `Sn3DMultiProjects.dll`
  (`selective_mesh`), which fails open to stock behaviour.
