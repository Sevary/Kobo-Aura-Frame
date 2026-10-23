# Plan: Shan Shui generated on the Kobo (`.adds/ShanShui`)

## Context

`.adds/landscape` works: it shows pre-rendered PNGs, with flipping and the two-row bar. The frames come from `ssi-render/render.mjs`, which runs LingDong's generator (`shan-shui-inf-LingDong/index.html`) in Node, renders the SVG with resvg and writes PNGs. The next step is a second app, **ShanShui**, that paints the landscape on the Kobo itself: an endless, never-repeating scroll with no PC render step.

The existing viewer (Nickel handling, input, bar, light, battery, flip) stays as it is. Only the frame source changes, from a folder of PNGs to a generator process.

**Finding that changes the handoff notes:** the PC *does* have an ARM compiler. STM32CubeCLT ships `arm-none-eabi-gcc` 14.3.1 (`C:\ST\STM32CubeCLT_1.22.0\GNU-tools-for-STM32\bin`) with a newlib multilib for `thumb/v7-a+fp/hard` and `thumb/v7-a+simd/hard` (Cortex-A8). Add our own `_start`, a small set of Linux syscalls (`svc #0`) and a linker script, and it builds **static Linux ARM binaries**. Newlib provides `printf`, `malloc` and `libm`. There is no host C compiler, Node or WSL on this PC, so reference checks run in the in-app browser.

Decision (from you): **port the generator to C.**

## Phase 0: scaffold the new app (done)

1. Create `.adds/ShanShui/` as a copy of the working viewer:
   - `run.sh`, `config.sh`, `input.sh`, `nickel.sh`
   - `bin/fbink`, `bin/fbdepth`, `bin/frontlight`, `lib/libfbink.so.1`
   - Leave out `doom`, `button_scan` and `include/`.
2. In the copy, rename everything that would collide with the old app:
   - `BASE=/mnt/onboard/.adds/ShanShui`.
   - `/tmp/landscape.*` → `/tmp/shanshui.*` (`run.sh`: `FIFO`, `PIDFILE`, `CLEANUP_MARK`, `DONE_MARK`, `FRAME_LIST`; `input.sh`: `TMP`).
   - User-visible texts "Landscape" → "Shan Shui" ("Starting Shan Shui...", the battery messages).
   - Until Phase 4 it still shows PNGs from its own `frames/` folder, so it runs on day one. `frames` is already git-ignored.
3. Create `.adds/nm/ShanShui.ini` with `Shan Shui` and `Shan Shui (log)`, in the same format as `.adds/nm/landscape.ini` but pointing to `/mnt/onboard/.adds/ShanShui/run.sh`. Test entries are added per phase.
4. Fix `.gitattributes`. Since the rename, the `.adds/nm/landscape` rule matches nothing, so the menu files may be checked out with CRLF. Replace it with `.adds/nm/*.ini text eol=lf`.
5. Update `HANDOFF.md`: there is an ARM compiler, and the new app exists.

## Phase 1: toolchain and a "hello" binary on the device (built; not yet run on the device)

As built: `selftest` checks the device's libm (15 values) and the PRNG (`prng.c`, already the real Phase 2 module) bit for bit against values taken from Chrome. It also allocates and fills 16 MB (not 64 MB: Nickel keeps running during the test), times `sin`/`cos` and the PRNG, and writes `test.pgm`. The PRNG port reproduces the browser's values in Python. Menu entries: `Shan Shui selftest` (`cmd_output`, under 10 s; writes `selftest.txt` and `test.pgm` to `.adds/ShanShui`, then shows everything except the passed checks) and `Shan Shui test image` (shows `test.pgm` with fbink).

Original plan:

New tracked source tree `src/shanshui/`, built by `tools/build-shanshui.sh` (bash, like `tools/make-frontlight.sh`) into `.adds/ShanShui/bin/shanshui`:

- Flags: `-mthumb -march=armv7-a+fp -mfloat-abi=hard -O2 -ffp-contract=off -static -nostartfiles -T kobo.ld`. Start with VFPv3 only; try `+simd` (NEON) later for speed. `-ffp-contract=off` keeps the PRNG bit-exact (no FMA).
- `sys/start.S`: `_start` reads argc/argv/envp from the stack, then calls newlib init and `main`.
- `sys/syscalls.c`: newlib stubs over EABI syscalls (`r7` = number):
  - files: `_read`, `_write`, `_open`, `_close`, `_lseek`, `_fstat`, `_isatty`
  - memory: `_sbrk` via `brk`
  - process: `_exit`, `_kill`, `_getpid`
  - time: `_gettimeofday`
  - extras: `rename`, `unlink`, `nanosleep`
- `sys/kobo.ld`: a single static ELF loaded at `0x10000`.
- `shanshui selftest` prints `sin`/`atan2`/`pow` values, timing and malloc of 64 MB, and writes a gradient `/tmp/shanshui-test.pgm`. FBInk's stb_image reads PNM, so PGM (P5) is the output format throughout: no PNG encoder needed.
- NickelMenu test entry `Shan Shui selftest` (`cmd_output`): runs it, then `fbink -g file=...`.

## Phase 2: port the generator to C, script block by script block

One C file per JS block, same function names, so the two can be read side by side:

| C file | JS (`index.html`) |
|---|---|
| `prng.c` | `Prng` (lines 1–60): `s = fmod(s*s, m)` in doubles, exactly like JS; `seed()` with `hash()` = base64 of `JSON.stringify(seed)` summed with `128^i` |
| `noise.c` | `Noise` (p5 Perlin, 88–204): lazy 4096-entry table filled on the first `noise()` call |
| `polytools.c` | `midPt`, `triangulate`, `shatter` (206–383) |
| `util.c` | `unNan`, `mapval`, `loopNoise`, `randChoice`, `normRand`, `wtrand`, `randGaussian`, `bezmh` (385–511) |
| `draw.c` | `poly`, `stroke`, `blob`, `div`, `texture` (485–742): they append to a **display list** instead of building SVG strings |
| `tree.c` | `tree01`–`tree08` (743–1726) |
| `mount.c` | `foot`, `mountain`, `flatMount`, `flatDec`, `distMount`, `rock` (1727–2524), `water` |
| `arch.c` | `Arch` and `Man` (2525–3700) |
| `plan.c` | `mountplanner`, `chunkloader` (y-sorted insert), pruning of chunks behind the view (as `render.mjs` does at `x - 3000`) |

Display list: per chunk, one arena with `struct shape { float *pts; int n; gray8 fill; float fill_a; gray8 stroke; float stroke_a; float width; }`. Colours are kept as numbers, not `rgba()` strings, but alpha is rounded like the JS `toFixed` calls. The chunk arena is freed when the chunk is pruned.

JS behaviour that must be copied on purpose (most mismatches will come from these):

- **Evaluation order of `Math.random()`.** JS evaluates arguments and array literals left to right; C doesn't guarantee it. Every expression with two or more `rnd()` calls gets explicit temporaries.
- `MEM.planmtx` is indexed by possibly negative integers, and unset entries are `undefined`: `+= 1` gives `NaN`, and `NaN == 0` is false. Use an offset array with NaN for "unset".
- `Math.round` (rounds .5 towards +∞) differs from C `round`. Copy `toFixed` rounding where a value feeds the output.
- Defaults for `undefined` arguments: an `args` struct per function with "set" flags, or default-filled initialisers.
- Seed: `render.mjs` does **not** run the page's background-texture script, which uses about 66k random numbers. Copy `render.mjs`, not the browser page.

## Phase 3: rasterizer (`raster.c`)

- Canvas 1024×758 8-bit grey, white background. View `x .. x+VW`, `VH = 700`, scale `758/700` (as in `render.mjs`).
- Filled polylines: implicitly closed, nonzero rule, anti-aliased by signed-area coverage accumulation (font-rs style) over the shape's bounding box, then alpha-composited in painter's order.
- Strokes (`stroke-width` > 0): each segment expanded to a quad, plus a join polygon at each vertex, rasterized like fills. Butt caps and miter joins are approximated; the widths are 1–3 px, so it is invisible.
- Grey from RGB by luminance. All colours are grey except a few tints, as in the current `greyscale()` step.
- `shanshui frame --seed S --x X --out file.pgm` renders one frame and prints the generation and raster times.

## Phase 4: plug the generator into `.adds/ShanShui/run.sh`

- `shanshui serve --seed S --step STEP --dir /tmp/shanshui --keep KEEP --fifo /tmp/shanshui.fifo`, started with `nice` after `fb_setup`. The pre-flight runs `shanshui selftest -q` before Nickel is stopped.
- Protocol, kept small:
  - The generator writes `F <n> <path>` lines into the viewer's existing event FIFO (fd 4, the one `input.sh` writes `T`/`P`/`L` to; lines are below `PIPE_BUF`, so writes are atomic).
  - It always renders one frame ahead, then waits for `next` on its own command FIFO.
  - It keeps the last `KEEP` frames in `/tmp/shanshui` (tmpfs, about 0.8 MB each) and deletes older ones.
- `run.sh` changes:
  - `next_frame` shows the frame that's ready and sends `next`. If it isn't ready yet, the `F` event shows it on arrival.
  - Left tap: show `n-1` from `/tmp/shanshui` if it is still kept.
  - Before the first frame: "Painting…" via fbink.
  - `cleanup` and the watchdog stop the generator before Nickel is restarted.
  - The frame-folder code (`FRAME_LIST`, `png_size`) goes away.
- `config.sh`: `SEED` (empty = time-based, so a new landscape each start), `STEP=200`, `KEEP=10`. `MAX_FRAMES=0` means endless.
- FLIP to portrait scales the landscape frames as today. Native portrait frames (a 758×1024 view) can come later as a generator option.

## Phase 5 (later, after it runs)

- Resume: save the PRNG state, noise table, `MEM` bounds, `planmtx` window and position to `.adds/ShanShui/state`; on start, continue the same scroll.
- Speed: NEON, fixed-point coverage, rasterizing only the newly visible strip and shifting the rest.
- Remove the test entries from `ShanShui.ini`.

## Verification

- **Phase 0:** `Shan Shui` from NickelMenu behaves exactly like `Landscape` (with frames copied to `.adds/ShanShui/frames`). Both apps run independently, and `log.txt` goes to the ShanShui folder.
- **Phase 1:** the `Shan Shui selftest` menu entry prints sane `libm` values and shows the gradient. This proves the ELF loads, VFP, newlib and file I/O work.
- **Phase 2:** `shanshui trace --seed 1 --x 0` on the device (via a `cmd_output` entry, output in the log) prints the first 10 PRNG values, then per chunk: tag, x, y, shape count and point count.
  - Reference: `tools/reference.html`. A Python step embeds the generator scripts from `index.html` the same way `render.mjs` cuts them (up to `<script id="downloader">`). The page prints the same trace, opened in the in-app browser.
  - The PRNG values and the chunk plan must match exactly. Shape counts must match unless a `libm` last-bit difference flips a branch; investigate any mismatch.
- **Phase 3:** `shanshui frame --seed 1 --x 0` on the device, PGM copied off over USB. `reference.html` renders the same viewBox to a 1024×758 PNG via canvas; compare them side by side. The log records the generation and raster times per frame (target: well under `INTERVAL`, 20 s).
- **Phase 4:** a full run with `log`: frames advance every 20 s, previous/next, bar, flip, exit by X and power, Nickel back afterwards. Log the generator's `VmRSS` every 10 frames over a long run to check that memory stays flat.
