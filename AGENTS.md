# pattern — orientation for another LLM (or a newcomer)

**What it is:** an FFGL 2.1 **source** for Resolume Arena/Avenue that draws a
tracker's pattern editor and lets the music write it: a row cursor on the
tracker's own clock, and an onset detector per channel that writes notes into
the pattern from the host's 64-bin spectrum. C++17 + GLSL 4.10, CMake,
universal macOS `.bundle` and a Windows `.dll`. MIT. Intended home
`github.com/stoatworks-labs/pattern`; built and released 2026-09-24 as v0.1.0;
v0.1.1 (2026-09-25) replaced the Detected tempo detector, which locked to half
the tempo on programme material (see "The detected tempo, v0.1.1").
v0.2.0 (2026-10-11) added **Tempo Out**
(issue #5) — the detected tempo pushed into Resolume's composition tempo over
OSC, a confirmed / live / lost state for the detector, Default BPM / When Lost,
and Hide Screen (see "Tempo Out"). v0.2.1 (issue #5 again, released
2026-10-12) makes Tempo Out follow a change of music in seconds, as one message, and
stops it from sending nothing (see "Tempo Out, v0.2.1"). **v0.2.2** adds five
Arena-native presets (see "Arena-native presets") and the fixes under
"Resolume's habits, found for v0.2.2" in the traps. On macOS Resolume has only
driven it through its REST API (v0.2.2's presets, in Arena 7.29); v0.2.2 on
Windows: Arena 7.27.1 on win-lab (Mesa llvmpipe) loaded it with every control as declared and listed and recalled all 5 presets exactly; the gate passed 9 checks and failed none (2 skipped).

`CLAUDE.md` is the command reference. This file is the *why*: the idea, every
number in the harness and where its tolerance comes from, the negative
controls, the mutation test, the traps this build actually hit, what is
verified and what is assumed, and the decisions taken without asking.

---

## The one idea

**Run the tracker backwards.** A Protracker-style tracker plays a pattern of 64
rows at a rate set by Speed (ticks a row) and BPM (a tick is 2.5 / BPM s).
FFGL gives a plugin no audio output, only the spectrum of what is playing. So
the row cursor runs on the real tracker clock — four rows to a beat at the
default speed of 6, rate-locked to the host's BPM — and an onset in a channel's
band writes a note into that channel on the current row. Its pitch is the
band's peak bin through the bin law, its volume a `Cxx` effect from the onset's
strength, its sample number the channel number. After row `3F` the cursor wraps
and the next pass overwrites the last.

Everything else follows from that rather than being arranged: the cursor steps
on the beat because it runs on a clock; a busy passage fills every row and a
sparse one leaves dots because nothing is written that was not heard; an
arrangement change shows as old notes being replaced because the ring clears a
row as it enters it.

---

## Shape of the code

    source/tracker/Bands.*    bins to hertz under a law, hertz to tracker notes,
                              the 64 bins split into channels. Pure functions.
    source/tracker/Tracker.*  the row clock (anchor + base in double), the ring,
                              the spectral-flux onset detector primed on frame
                              one, the tempo detector (three standardised
                              registers, a pulse scored with its grouping and
                              subdivision), the VU meters. No GL, no host, no
                              time of its own.
    source/Screen.*           the picture as a grid of 6x8 cells (glyph, fg, bg)
                              plus the VU rectangles; the integer origin and
                              scale for an output size.
    source/Shaders.cpp        one triangle; pixel -> cell by integer arithmetic;
                              a glyph bit from the font texture; a palette entry.
    source/Render.*           the two textures (R8 font, RGBA8UI screen) and the
                              draw into the host's FBO. Three palettes.
    source/GLState.h          HostGLState (v0.2.2): the host's GL state saved on
                              entry to Renderer::InitGL, Clear and Draw and put
                              back from the destructor; blend, depth, scissor,
                              cull off and no unpack buffer meanwhile.
    source/Pattern.*          the plugin: parameters, the host's clock, beat info
                              and sample rate, Advance / AdvanceUnlessRepeat /
                              BuildScreen / LayoutFor, StepTempoSend,
                              GetParameterDisplay.
    source/ArenaPresets.*     the fleet kit's preset installer, vendored: writes
                              Resolume's preset folder, once per process, only
                              inside Arena or Avenue.
    presets/arena.json        the five Arena presets, by hand (no Preset control);
    presets/arena/            the XML the kit builds from it, committed, compiled
                              in by cmake/ArenaPresets.cmake;
    presets/arena-schema.json Arena's own names, ranges and choice values,
                              harvested from a running Arena.
    source/OscSend.*          Tempo Out: the OSC message, one non-blocking UDP
                              socket to 127.0.0.1 (Winsock or BSD), and
                              TempoSender, the pure policy of when to send.
    source/Controls.h         parameter ids, 0..1 to engineering units.
    source/{Clock,Diag,Font}  carried from graticule via needle. Since v0.2.2
                              Clock keeps an offset from the frame its unit is
                              voted (the switch is not a seek), and Diag makes
                              its folder with mkdir(2), not a shell.
    tools/pntest/main.mm      the harness: the checks, --out, --pipe, --bench,
                              synthetic spectra, drum grooves rendered as audio
                              (Groove), a WAV reader with a 2048-point FFT,
                              --tempo-wav, macroblock's spectrum file, the cue
                              script.
    tools/sweep.py            no control is silently dead, at two rasters.
    tools/verify.sh           all of it. Bash: the pipe step reads PIPESTATUS.
    demo/                     the browser demo: plugin.js (the shaders spliced in
                              verbatim, the CPU half ported), tools/check_shaders.py.

---

## Every number in the harness

The tracker checks open no GL context: they read `Tracker`'s published state
through the plugin's own `Advance` (since v0.2.2 `ProcessOpenGL` calls it through
`AdvanceUnlessRepeat`, which `--redraw` and `--hostclock` drive), and write the
spectrum with `SetParamElementValue`, which is what a host calls. `--grid` and,
since v0.2.2, `--glstate` are the checks that read pixels; verify.sh's repeat-draws
step compares whole `--pipe` takes.

| Check | The number | Where it comes from |
| --- | --- | --- |
| `--timing` | **0** wrong frames over six ten-minute runs (36,000 at 60 fps, 30,000 at 50, 18,000 at 30) | Expected rows = `floor( 2 i BPM / ( 5 Speed fps ) )` in int64, exactly, from the row period `Speed x 2.5 / BPM`; with swing 1/4 the odd row starts when `8 i BPM >= ( 8 P + 5 ) x 5 Speed fps`. The host clock is sent in milliseconds from frame 29,940,000 (499,000,000 ms, the fleet's measured magnitude) and from frame 0. The plugin's 1e-6-row allowance in the floor is the host's representation error with a margin: at 5e5 s a double resolves 6e-11 s = 5e-10 row; at 30, 50 or 60 fps no frame that is not ON a row boundary is closer than 1/1800 row to one (the phase's fractional part is a multiple of 1/(5 Speed fps)). The BPMs are integers delivered by `SetBeatInfo`, or the Manual control at 0.5 = 130 exactly, because `60 + 140 x 0.4642857f` is 124.999998 and a period 2e-8 off drifts 1e-4 row in ten minutes. |
| `--timing` tempo change | **0** row jumps over a minute across 125 -> 90 -> 180 BPM | The rows-elapsed counter never goes backwards and never advances more than one per frame: the re-anchor carries the phase across. |
| `--onset` | **1** cell written, the right one, for every channel at 4 and 8 channels under both laws; **1** for a burst held 8 frames across a row boundary | Exact integers on the pattern's cells. The burst fills the channel's band as the plugin reports it (`BandEdge`), so the check does not transcribe the split. |
| `--prime` | **0** false notes in the first second, from a clock at 40 s and at 499,000,000 ms; a real onset at 1.5 s heard | Stationary noise 0.3 per bin, +-5 % per frame from an integer hash. Its per-band flux is about 2.5 % of the band's level; the seeded floor is 12.5 % of the level times the threshold ratio 4.24, a margin of about 20. |
| `--pitch` | **0** of 64 bins differ from the predicted note under Linear and Log, folded and unfolded; **3** in range under Linear, **19** under Log; monotone; 96 kHz moves bin 1 from C-3 to C#3 | The harness computes the frequency from the law's formula as written in Bands.h's comment (not by calling it) and the note by `round( 69 + 12 log2( f / 440 ) ) - 48`. The two transcriptions agree bit for bit; a disagreement in the rounding of a frequency that sits exactly between two semitones would show here, and none does. |
| `--ring` | **3 of 3** pass-0-only rows cleared; both-pass rows carry pass 1; untouched rows empty; with Keep on, 3 of 3 survive; a jump of 520 rows clears all | Exact on cells. Onsets are placed on the first frame the plugin reports the cursor on a target row. |
| `--detected` | within **+-1 BPM by 4.00 s** at 120/60 fps, 100/50, 150/60, 120/24 fps, holding for 12 s; the row clock at 120.02 over a host saying 77 | The detector reads from three seconds of envelope (300 samples at 100 Hz), once a second, and publishes a reading only when the one before agrees within 2 %, so 4.00 s is its first opportunity. +-1 BPM is the spec's allowance. |
| `--groove` | **45 of 45** grooves within **+-1 BPM at the right metrical level by 4.00 s**, holding to 16 s, worst error after settling **0.26 BPM**; true beat's share of its family's best **>= 0.737**, double time's **<= 0.672**; the row clock at 124.84 and the header `BPM 125*` over a host saying 77 | Backbeat, kick-heavy backbeat, syncopated kick and syncopated pluck at 80, 90, 100, 110, 125, 140, 150, 160, 170 BPM; the video's house groove at 115..135; backbeat at 24, 30, 50 fps and house at 30 fps. Audio rendered in the harness (biquad-filtered integer-hash noise, swept sines) and read through the same 2048-point FFT as `--wav`, at 48 kHz, so leakage, window smear and frame-grid jitter are in the input. The 4.00 s is the first publication (above). The shares are the two sides of the level ratio 0.70; they are fixture-measured, not derived, and the binding cases are the syncopated pluck at 170 (true beat 0.737) and at 80 (double time 0.672). |
| `--follow` | the house groove at 124, then house 128, backbeat 128, syncopated kick 140, syncopated pluck 100 or kick-heavy 90 by a cut, a 3 s gap or an 8 s crossfade, 30 and 60 fps: every change sent; a cut sent **4.00 s** after it, median and worst; every cut **one** message; **0** sends after a change that are not the new tempo (+-1 BPM) over all 30; **0** false sends in 72 runs of lock-then-noise | The 5 s ceiling is the brief's (v0.2.0: 6, worst 8). +-1 BPM is the spec's allowance, and every new groove reads at its nominal level, so the nominal tempo is the target. One message is exact: a correction 8 s later counts against it (the 30 fps crossfades have one; they are printed, not asserted). The latency is what the fake Resolume received, so the 1 s send interval is in it. |
| `--send`, v0.2.1 | the backbeat at 128, 30 fps: **1** send in 60 s; the job goes to whoever has a tempo in all three hand-overs (B sends 128.1 at 6.00 s; 128.0 at 16.98 s, 2 s after A's music stops; over A's Default 110); the status row `HOLD` before the lock and from **26.03 s** after a beat at 124 turns into noise at 20 s, OK last at 26.02; no 124 after a 3 s silence under Default; after NOT TAKEN a 0.4 move reaches Resolume (120.1); an operator's 126 set in a break survives the same beat coming back (`OVERRIDDEN`) | HOLD within 8 s of the change: TempoCurrent's 3 s after the last agreeing publication, which the six-second window still makes for a few seconds. Exact everywhere else. |
| `--tempo-wav` (verify.sh, when the backend checkout is present) | the release video's soundtrack: **44 of 44** readings from 4 s within +-1 of 125 at 30 fps and at 60 fps (124.50..125.04) | A real file, 48 s, 48 kHz, the track v0.1.0 read as 62 and 100 at 30 fps. |
| `--grid` blocks | **0** of up to 57,600 s x s blocks not one colour | The shader divides `( pixel - origin )` by an integer scale and then by the cell size, all in integers on non-negative operands, so a colour boundary can only fall on a multiple of the scale from the origin. No tolerance: byte equality within a block. |
| `--grid` outside | **0** of up to 172,800 pixels outside the screen not the background, +-1 code value | Every palette entry is a multiple of 1/15 or 1/3, so its 8-bit value is a whole number with room to spare (0.6666667 x 255 = 170.00001); +-1 is the float-to-unorm allowance and nothing else. |
| `--grid` glyphs | **0** of 576 (or 336, 192, 768) probed cell pixels differ from the font table, with 144 (or so) of them lit | Up to a dozen cells the layout says are wholly on the raster, on the cursor row, the row above it, the counter row, and then any row when those are cropped off; `litExpected > 0` so a run of blank cells cannot pass by having nothing to draw. Same +-1 as above. |
| `--grid` Auto | scale = min( 1280 / 288, 720 / 200 ) = **3**; origin `( 1280 - 288 x 3 ) / 2`, an integer | Integer arithmetic on the CPU, read back through `LayoutFor`. |
| `--grid` resize | 256 cells identical after 640x360 -> 320x180 mid-run | The pattern is CPU state; the screen texture is re-uploaded every frame. Cheap, and it records the property the addendum asks for. |
| `--redraw` (v0.2.2) | **0** of 1,200 frames differ (house 124 and syncopated pluck 128, Detected, 60 fps, 4 and 8 channels) and **0** of 1,000 (house 124, Host tempo, 50 fps, 8 channels) between a plugin drawn once an instant and one drawn three times; the same notes written (354, 575, 639); a clock stopped for 30 draws hears a burst from the 21st draw (**1** note) | Exact equality of everything the picture is made from: every cell, the rows, the meters, the detected tempo. Two plugins fed the same rendered groove (20 s, through the FFT) on Resolume's ms clock from 499,000,000 ms, each draw as `ProcessOpenGL` makes it (SetTime, `TickClock`, `AdvanceUnlessRepeat`). The stopped clock is `kMaxRepeats` (8) in a row and then a counted draw. |
| `--hostclock` (v0.2.2) | the unit measured as milliseconds; every frame's reading steps by one frame, the switch included (worst **2.0 ms** off 16.7; allowed 50); after 2.5 s **21** rows (+-1), pattern **0**, **0** jumps; a loop point 1 s back reads **1.000000** s; **0** false notes from loud noise at the start; a metronome's first tempo at **4.00 s**, 119.97, then 120.02 | SetTime in ms from 499,000,000, the unit NOT forced, the first 12 frames paced to the wall clock so the vote measures rather than is told. The 50 ms is the paced frames' sleep jitter, not the clock's. 3 s is the detector's envelope: a tempo before it is the ring filled by one frame. |
| `--diag` (v0.2.2) | the process's first constructor **0.049 ms**, the worst of the next 50 0.023 ms (allowed 2); **0** folders made by 51 constructors; InitGL's `diag::init` makes a folder three levels deep through a path with a quote, and logs into it | The 2 ms bound is far under a shell's fork and exec (v0.2.1's `mkdir -p` was 3.5 ms at the first InitGL) and far above what building the parameter table costs. Must run on its own: the log opens once per process. |
| `--glstate` (v0.2.2) | InitGL **succeeds** under a dirtied host state (its own line); **0** things not put back after InitGL and **0** over 90 draws, GL errors included; **0** bytes of the picture differ from the default state's, **0** pixels left undrawn; at 640x360 and 320x180, Hide Screen off and on | Exact: every captured item read back with `glGet*` against what was set, and the frame compared byte for byte. The dirtied state: draw and read framebuffers, viewport, blend, scissor box, cull with the host's winding, depth, colour mask, clear colour, program, VAO, textures on units 0, 1 and 3 with 3 active, an unpack buffer and unpack alignment, row length and skips. |
| repeat draws (verify.sh, v0.2.2) | 900 frames at 560x200 with `--repeat 1` and `--repeat 3`: the same `shasum`, at `--host-bpm 124 --fps 50` with 8 channels and with Tempo Source Detected at 60 fps, `--audio house` | Byte equality through the real `ProcessOpenGL` and the shader. 560x200 holds the whole 8-channel screen at Scale 1 (546 x 200); see the traps. |
| sweep | every control changes >= 1 subpixel at 640x360 and 320x180 | No tolerance; see the traps for the four contexts it needs. |
| `--bench` | not asserted | No threshold is worth asserting on somebody else's GPU. |

**Negative controls, all shipped and all run by `verify.sh`:**

| Check | Perturbation | Result |
| --- | --- | --- |
| `--timing` | the phase in float at the host's magnitude (`TrackerDebug::floatPhase`) | 2,400 of 36,000 frames wrong, first at frame 7 |
| `--onset` | a detector that fires on level rather than change: no memory of the last frame and no rising-edge test (`levelDetector`) | the held burst writes 2 cells |
| `--prime` | the detector starts from zero on frame one (`noPrime`) | 4 false notes in the first second |
| `--pitch` | every pitch read one semitone sharp (`detuneSemitones = 1`) | 64 of 64 bins differ |
| `--ring` | a new pass never clears a row (`noClear`) | 0 of 3 cleared |
| `--detected` | the detected lag scaled by 1.1 (`lagBias`) | reads 109.08, never within +-1 |
| `--groove` | v0.1.0's detector (`legacyTempo`: the raw summed flux, the best lag, a half at 70 %) | fails 15 of 45 grooves: 160.4 for 80, 180.5 for 90, 200.2 for 100, 62.1 for the video's groove at 125 (30 fps) |
| `--grid` | a fractional scale of 1.5 in the shader's pixel-to-cell step (`debugFractionalScale`) | 576 glyph pixels off the table |
| `--grid` Hide Screen | a frame the plugin never cleared (GL torn down first, so the harness's magenta sentinel stays) | 230,400 sentinel pixels |
| `--send` | no hysteresis (`TempoSender::Debug::noHysteresis`) | the steady 120 sent 54 times in 60 s, where the check allows 1 |
| `--send` | Tempo Out trusts every publication (`TrackerDebug::unconfirmedTempo`) | 72 noise runs send 82 tempos, where the check allows 0 |
| `--osc` | the plain float, `,f 120` (`debugPlainFloat`) — Resolume reads it as normalised and sets 500 | 44 bytes, tags `,f`: fails the byte check |
| `--follow` | v0.2.0's confirmation (`TrackerDebug::noFastRelock` + `averageThree`) | a cut takes 6.00 s median (worst 8); 4 of 10 cuts are more than one message; 5 sends after a change are not the new tempo (125.0, 127.1 ... on the way to 128) |
| `--follow` | the fast re-lock on the six-second window's thresholds, R 0.2 and 2 % (`laxFastRelock`) | 18 false sends in 72 lock-then-noise runs (69.5 .. 133.5) |
| `--send` | v0.2.0's mean of three (`averageThree`) | the backbeat at 128, 30 fps, sent 14 times in 60 s (127.8 / 128.4 by turns) |
| `--send` | v0.2.0's ownership (`TempoSender::Debug::keepOwnership`) | B never sends in any of the three hand-overs (NotOwner throughout) |
| `--send` | v0.2.0's status row (`PatternPlugin::debugSenderOnlyStatus`, with `keepOwnership`) | "124.1 OK" to the end of the run, never HOLD; "120.0 OK" for Default BPM |
| `--send` | v0.2.0's revival (`staleRevival`) | 124.2 sent at 33.00 s, as the sound comes back |
| `--send` | v0.2.0's hysteresis (`lastSentOnly`) | Resolume stays at 100 after OSC Input goes on |
| `--send` | the hand ignored (`ignoreHand`) | 120.4 sent over the operator's 126 |
| `--redraw` (v0.2.2) | every draw steps the tracker, as up to v0.2.1 (`PatternPlugin::debugNoRepeatGuard`) | Detected at 60 fps: 739 of 1,200 frames differ, first at 4.00 s (the first tempo publication), notes 354 once and 353 three times; Host at 50 fps: 975 of 1,000, first at 0.50 s, notes 639 and 643 |
| `--hostclock` (v0.2.2) | the reading steps across the two clocks on the frame the unit is voted, as up to v0.2.1 (`Clock::debugStepAcross`) | a step of 499,000.0 s; 4,324,688 rows after 2.5 s, pattern 67,573 (v0.2.1's code: 3 false notes in the first second) |
| `--diag` (v0.2.2) | v0.2.1's `std::system( "mkdir -p '<folder>'" )`, run by the harness, not the plugin | the folder with a quote in its path is not made |
| `--glstate` (v0.2.2) | the state left as the draw left it (`Renderer::debugLeakGLState`) | 12 things changed after InitGL, 1,530 over 90 draws (v0.2.1's code: InitGL failed under the dirtied state; 990 left changed over 90 draws, 689,305 bytes of the picture off) |

None of the perturbations is reachable from a parameter.

**Mutation test, run on the committed tree (2026-09-24).** One character of the
shipped GLSL: in `main`, the top-down pixel `uSize.y - 1 - int( gl_FragCoord.y )`
became `uSize.y - int( gl_FragCoord.y )`, a one-row shift. `--grid` failed 36
assertions: every probed-glyph comparison (the cells are one row off the
table), every outside-the-screen comparison (70 pixels of the top row of the
screen now read as outside), and the block-uniformity comparisons at Scale 2, 3
and 4 (5,450 of 51,840 blocks at Scale 2, 640x360) — at Scale 1 every block is
one pixel and a whole-pixel shift keeps it uniform, which is why the grid check
has three classes and not one. `--timing`, `--onset`, `--prime`, `--pitch`,
`--ring` and `--detected` correctly did not fail: there is no shader in them.
Reverted with `git checkout -- source/Shaders.cpp` on a committed file, and
`git diff --stat` read empty before the rebuild; `--grid` then passed again.

## Would this hold on another rasteriser, at another raster?

- `--timing`, `--onset`, `--prime`, `--pitch`, `--ring`, `--detected`, `--groove`,
  `--names`, `--font`: **yes, by construction** — no GL context exists while they run. The
  raster does not enter. The one floating-point question in them, the row
  floor at a host time of 5e5 s, is argued above from the double's resolution
  and the frame grid's coarseness, and holds on any IEEE machine.
- `--grid` blocks: **yes** — integer arithmetic in the shader on non-negative
  operands; GLSL 4.10 integer division is exact. Both rasters run it, at
  Scale 1 through 4 and Auto (which is 1 at both), with the screen wider than
  the raster at the larger scales (a negative origin, a cropped screen).
- `--grid` outside and glyphs: **yes** — a `texelFetch` from an RGBA8UI texture
  is exact, a `texelFetch` from an R8 texture compared with 0.5 is exact for
  values of 0 and 255, and a palette constant written to an RGBA8 target lands
  within the unorm rounding allowance the GL spec permits; every palette entry
  was chosen to sit at least 1e-5 of a code value from a rounding tie.
- `--groove` and `--tempo-wav` depend on the platform's `sin`, `exp`, `pow` and
  `log2` (the rendered audio, the FFT, the prior) rather than on a raster. Two
  IEEE machines with different libms could move a reading by a few ULPs; the
  margins that could flip a decision are 0.03 of a share either side of the
  level ratio and 0.74 BPM of the +-1 allowance, far above that. The universal
  pntest's x86_64 slice under Rosetta printed every `--groove` line identical
  to the arm64 run (2026-09-25).
- `--grid` also passes under `PNTEST_RENDERER=software` (Apple Software
  Renderer, forced through `kCGLRendererGenericFloatID`), which `verify.sh` runs
  since v0.1.1.
- `--redraw`, `--hostclock` and `--diag` (v0.2.2): **yes, by construction** — no
  GL context. `--redraw` asks only that two runs of the same arithmetic agree;
  `--hostclock`'s 50 ms allowance is the paced frames' sleep, not a raster.
- `--glstate` (v0.2.2): state restoration is API, not raster; the picture is
  compared at 640x360 and 320x180, and `verify.sh` runs it on this Mac's GPU and
  on the software renderer. The repeat-draws step runs only at 560x200, on the
  GPU: it asks for byte equality between two takes of one renderer, which a
  deterministic rasteriser's rounding cannot break.
- What has NOT been proved: any of this on a GPU other than this Mac's, or on
  llvmpipe (the Windows Arena gate renders there, but measures controls, not
  the grid).
- Where the raster could matter and does not: `LayoutFor` at 320x180 with 8
  channels gives a screen of 546 x 200 at Scale 1, wider than the raster, so
  the origin is negative and the left and right of the screen are cropped. The
  block check handles a block cut by the raster's edge by judging the part
  that is there, and the probe list skips cells that are not wholly on the
  raster — which is the fix recorded in the traps.

---

## The traps

Ordered by how much time they cost. The v0.2.2 ones are Resolume's habits: each
was a real defect up to v0.2.1, and each has a check that fails on v0.2.1's code.

**The switch onto the host's clock was a 499,000 s seek (v0.2.2).** `Clock`
runs on the wall clock until four frames agree on the host's unit, then reads
the host's time. On that frame the reading went from a fraction of a second to
Resolume's raw ~499,000 s, and the tracker did what it does with a forward jump
of more than a pattern: cleared it, put the cursor and POS/PAT wherever
499,000 s divided by a row put them (4,324,688 rows in 2.5 s, pattern 67,573),
snapped every onset floor to that one frame's flux (3 false notes from loud
noise at the start, exactly what `--prime` forbids) and filled the tempo
detector's ring with one frame's value. **The switch must carry an offset**:
the reading carries on by that frame's own host step and keeps
`raw * scale + mOffset` from then on, so the host's rate, loops and seeks still
come through and nothing else does. No other check saw it, because every other
check forces the unit and a forced clock never switches; `--hostclock` leaves
the unit to the vote and paces its first 12 frames to the wall clock so the
vote can measure.

**Every draw stepped the tracker (v0.2.2).** Resolume draws each instant two or
more times (preview, output, thumbnails) at one SetTime. The meters and floors
are functions of time and did not care, but two things did: the repeat read no
change since the draw before it and became the frame the onset detector's
rising-edge test compared the next one with, so an attack the FFT's window
smears over three 50 fps frames fired again, or early; and a tempo published on
the first draw re-anchored the row clock on the second, a frame early, so notes
landed a row away. `AdvanceUnlessRepeat` skips a host step under
`kRepeatSeconds` (0.0005 s, in raw units until the unit is known: a repeat is
exactly 0 in either), up to `kMaxRepeats` (8) in a row; more is a stopped
clock and that draw counts.

**One-frame synthetic bursts at 60 fps cannot show a repeat-draw defect
(v0.2.2).** The re-fire needs a flux that stays up past the 50 ms refractory,
and a burst that is there for one frame never does. It takes audio whose
attacks the FFT spreads over several frames (`--audio house`, the release
video's groove through the harness's FFT, or `--wav`), or Tempo Source
Detected, where the early re-anchor shows. `--redraw` and verify.sh's
repeat-draws step use both.

**A small `--pipe` raster hides it (v0.2.2).** At 160x90 the eight-channel
screen (546 x 200 at Scale 1) is cropped to a window that can miss the very
notes in question, so the two takes can hash the same on broken code.
verify.sh's repeat-draws step runs at 560x200, which holds the whole screen.

**`Render` put the state back to zero, not to what was there, and inherited
state that eats a draw (v0.2.2).** It left blending off, texture unit 0 active
and units 0 and 1 empty, no program and no VAO, the host's framebuffer bound
for reading too, the viewport at the output's size and the unpack alignment at
4. And a host's scissor box clipped the picture, culling with the host's winding
dropped the one triangle, and a host's pixel-unpack buffer or row length turned
the font and screen uploads into reads from somebody else's buffer: under it
**InitGL failed outright**. `HostGLState` (GLState.h) now wraps InitGL, Clear and
Draw. **A GL-state check must report InitGL on its own line**: with InitGL
failed, `Draw` returns before it touches anything, so "nothing left changed
after 90 draws" passes on a plugin that never got going.

**`mkdir -p` through `std::system()` (v0.2.2).** `diag::init` forked a shell on
the host's GL thread at the first InitGL (3.5 ms), and a quote in the path (a
home folder called o'brien) ended the shell's string, so the folder was never
made and nothing was ever logged. mkdir(2), one level at a time. `--diag` times
the process's FIRST constructor, so it must run on its own.

**A single three-second reading scatters by half a BPM (v0.2.1).** The fast
re-lock's first value decides whether a change is one message or two: the
six-second run takes over after the hold, and if it lands 0.5 from the fast
value Tempo Out sends a correction. Three seconds of a 60 fps metronome at 140
read 139.4 .. 140.9 (sd 0.45; the six-second window 0.13), and the 30 fps
grooves +-0.6. The prototype's mean of the two short readings carries the cut
in its earlier window (house 128 cut: 127.08 and 128.14 gave 127.6, then a
128.1 correction); the newer reading alone sent the metronome 140.6, then
140.1. Combining the lag estimates at every beat multiple gained little (sd
0.37). What works: if the six-second window already agrees with the newest
short reading within 1 %, the change is old enough that all three readings are
clean and their mean is the value; if not, the change is recent and the newest
short reading stands alone. Every cut one message, and the metronome's 140.1.

**In-between values came back through the hold (v0.2.1).** The first hold let
six-second publications within 2 % of the fast value join the run: a backbeat
cut to 128 at 30 fps went 128.4, then 127.7 (the run's mean of straddled
values), then 128.2. During the hold a publication that agrees with the fast
value now only keeps it live and clears the run; one that disagrees builds a
run that may confirm only when the hold ends (so a wrong re-lock is undone at
+6 s, before it could go stale at +8).

**Resolume's tempo is a float (v0.2.1).** Comparing the target with Resolume's
reported tempo fired at exactly 0.5 where the comparison with the last value
sent did not: 128.2 - 127.7 is 0.49999999999998579 in double, 128.2 - 127.7f is
0.50000305. Five steady grooves re-sent until the comparison with Resolume was
limited to when Resolume does not hold this sender's last value, which is the
only time it says anything new.

**The fake Resolume starts at 100.** A check that wants a Default BPM send with
Default BPM 100 sees nothing: "already there". The hand-over check uses 110.

**Noise publishes a tempo, and so does a window straddling a change (Tempo
Out).** The first `--send` run had Hold sending 141.2 four seconds into
silence after a 140 metronome, and a metronome turning into noise publishing
117.72 (R 0.475) and then 82.23 (R 0.224) from noise alone. Measured over 72
one-minute runs of steady filtered noise rendered as audio (twelve seeds,
low/high/band-pass, 30 and 60 fps): the v0.1.1 detector published in most of
them, at R 0.20..0.37. Harmless for a row clock, not for a show's master tempo.
Hence the confirmation rule (Tracker.h): three publications in consecutive
cycles, R >= 0.3, sound within a second, within 2 % — zero confirmations over
the same 72 runs (five at R 0.2), and every asserted groove still confirms.

**The About block is no longer the end of the parameter list.** Three places
assumed `id >= PT_ABOUT_TEXT` meant About (`SetFloatParameter`, `--list` and
the harness's name table); with Tempo Out appended after it, that routed Send
Tempo's value into the About handler. `IsAbout()` is the test now, and a
static_assert pins ids 23..27.

**A harness that switches Send Tempo on sends to Resolume.** The default OSC
Port is 7000, and the first frame with Send Tempo on sends. `--osc` sets the
port to its own listener BEFORE the switch, and `tools/sweep.py` never sweeps
Send Tempo or OSC Port.

**A metronome cannot fail an octave test, and every tempo check ran at 60 fps
(v0.1.1).** v0.1.0's `--detected` passed on bursts in one band, which have no
metre to get wrong, and at 60 fps; the release video's groove read 124.84 at
60 fps and 62.06 at 30, the video's rate. `--groove` renders drum grooves as
audio, at four frame rates, and carries v0.1.0's detector as its negative
control. The same lesson as the onset traps: a check that cannot fail on the
defect is not a check of it.

**A tempo prior cannot choose the metre over 80..170 BPM (v0.1.1).** The range
is more than an octave, so a log-Gaussian anywhere disfavours one end against
its octave (centred at 120 it is exactly symmetric about 85 and 170). The
first prototype, a comb plus a prior on the raw sum, fixed 125 and broke 160.
The prior now only picks the family; the level comes from the music.

**Seeding the onset floor with the band's level made the detector deaf for two
seconds.** The first priming rule set each band's floor to its level on frame
one — an upper bound on any flux, which guarantees `--prime`. It also meant a
clip that starts on a kick drum (level 2.3 in channel 0) needs the floor to
decay to under a kick's flux (2.0 over 4.24) before it hears the next one, and
at a one-second time constant that is 2.5 s. `--grid`'s "the drum pattern wrote
notes" assertion found it as 2 cells in 1.5 s. The seed is now an eighth of
the level: a stationary signal's frame-to-frame flux is a few per cent of its
level, so the margin in `--prime` is still about 20, and a real onset — whose
flux is comparable to the level — clears the seeded threshold at once.

**"No memory" is not a perturbation the onset check can see.** The intended
negative control dropped the flux's memory of the last frame, so a held burst
reads as a full onset on every frame. It wrote one cell, not two, because the
shipped detector also requires the flux to be *rising*, and a level held
constant is not. The rising-edge term is doing real work. The negative control
is now "a level detector" — no memory and no rising-edge test — which is what
the fleet's earlier detectors were.

**The probed cells were off the raster.** `--grid` probed column 0 of the
cursor row. At Scale 3 and 4 on 640x360, and Scale 2 upwards on 320x180, the
screen is wider than the raster and column 0 is cropped; the check read "0 of
0 pixels differ" and passed on nothing until the `glyphPixels > 0` guard made
it fail. The probes are now chosen from the cells the layout says are wholly
on the raster, and a `litExpected > 0` guard stops a run of blanks passing.

**A burst spanning two bands.** The `--ring` jump test injected bins 0..3 and
read 2 cells written where it expected 1: with the default split, bin 3 is
channel 1's. Every synthetic burst now takes its bins from the plugin's own
`BandEdge`.

**needle's Clock has no `ForceMilliseconds`.** copperlist's does; it was added
here so `--timing` and `--prime` can drive the millisecond path with no GL.

**The SDK never initialises `sampleRate`.** `CFFGLPlugin`'s constructor sets
`bpm` and `barPhase` and leaves `sampleRate` uninitialised, so the base class
member is never read here: `SetSampleRate` is overridden into a member of this
class that defaults to 44100 and accepts 8 kHz to 384 kHz.

**`git checkout` of an untracked file does nothing** (copperlist's trap). The
mutation test was therefore run only after the first commit, and the revert
checked with `git diff --stat` before rebuilding.

**zsh's `=word` expansion.** A shell one-liner with `echo ======` failed with
"===== not found" in zsh, which expands a leading `=` to a command path. Not a
repo trap, but it cost a round trip; verify.sh is bash for a different reason
(PIPESTATUS) and does not hit it.

Inherited from the fleet and honoured without incident: the OBJECT library;
`SetTextParameter` returning success for the About block; the 0..1 clamp on
STANDARD defaults (the counts here are `FF_TYPE_INTEGER`); an option's range
reading back 0..1; `StoatworksAboutParams.h` after the SDK; the synthetic clock
in the harness; integer hashing for the harness's jitter; the reserved GLSL
words; the universal-arch latch; the scoped bindings clearing rather than
restoring (this plugin uses none of them: since v0.2.2 `HostGLState` saves what
InitGL, Clear and Draw touch and restores the host's values, not zero; see the
v0.2.2 trap above); the 16-character name limit (`--names` passed first time;
the longest here is 12).

---

## Decisions taken without asking

**Bin Law is Linear / Log, the frequency layout; Bin Value is Magnitude /
Power.** The spec calls the option `Bin Law` "as needle has it", but needle's
Bin Law is magnitude-or-power. For a pattern editor the layout is the question
that matters — a band is a range of bins and a pitch is a bin's frequency — so
`Bin Law` is the layout, and the value question keeps needle's semantics under
a second name. Both default to the fleet's habit (Linear, Magnitude).

**Fold Octaves is on by default.** Under Linear at 44.1 kHz only bins 0..2 are
inside C-1..B-3 (bin 3 is 1206 Hz, D6), so an unfolded default shows `---` in
nearly every cell and reads as broken. Folding moves the pitch by whole
octaves: the note name is the pitch class the band's peak has and only the
octave digit is a fiction. Off gives the spec's literal behaviour.

**Keep Notes is off by default.** Clearing a row as the cursor enters it is
what makes the ring legible: a sparse passage leaves dots, a busy one fills,
an arrangement change shows as replacement. With Keep on the pattern fills to
solid over a few passes and never empties. The spec asked which and why.

**The note range is C-1..B-3 with C-2 as middle C** (MIDI 48..83), the usual
reading of the Amiga convention that a sample tuned to middle C plays there at
C-2. Nothing standardises it; it is one constant (`kFirstMidi`).

**Rate lock only, no phase lock.** `SetBeatInfo` also carries `barPhase`, and
a row 0 that lands on the host's downbeat would look better. Nothing has
measured how Resolume drives that value — float, how often, whether it wraps
cleanly — and a phase lock built on an unmeasured signal is how a cursor
stutters on a wall. Row 0 is where the clip started. Open question 1.

**The row phase is `base + ( t - anchor ) / T`**, re-anchored when the period
changes, rather than a pure function of `t` (a tempo change would then
re-derive the row from the start of time and jump) or an accumulator (drift,
and at 5e5 s the deltas lose bits). copperlist's accumulator with re-anchoring,
in seconds rather than fields.

**A seek backwards is a loop point.** A host time smaller than the last one
carries the phase across and lets no time pass, so a looping clip keeps its
cursor moving rather than snapping to row 0.

**The Cxx volume is `64 log2( flux / threshold ) / 3`, clamped to 01..40.** An
onset just over the line is quiet, one eight times over it is full. On the
synthetic WAV real onsets read 01..18 because the floor adapts to a busy
signal; that is a tuning question (open question 3), not a correctness one,
and the harness asserts only that the value is in 01..40.

**The strongest onset in a row wins the cell.** Two onsets in one channel in
one row (a row is 120 ms at 125 BPM, the refractory 50 ms) keep the louder.

**The VU meter is 48 steps falling one step every 20 ms**, set to
`volume / 64 x 48` on a note. A vblank-driven meter's rate, one pixel a field.
This repo's own model; no figure was read from any tracker.

**The screen is a character grid of 6 x 8 cells**, graticule's 5 x 7 glyph with
a one-pixel gutter. Not a tracker's font, and stated as such in
ATTRIBUTIONS.md. Designing a fresh 8 x 8 face was considered and set aside for
0.1.0: graticule's is in-repo, MIT, original, and has every glyph the screen
uses (`--font` prints them).

**Scale 0 is Auto**, the largest whole scale at which the screen fits both
ways, never less than 1; a screen that does not fit at 1 is centred and
cropped. Scale 1..8 are exact.

**Rows Visible is any count 3..33**; the cursor is at index `visible / 2`, so
an even count has one more row below the cursor than above.

**Header counters:** POS is the pass modulo 128, PAT the pass modulo 64, both
in hex; BPM shows the tempo in use with `*` when Detected has settled and `?`
while it has not; SPD the speed. No song, no order list.

**The detected tempo (v0.1.1) scores a pulse by its grouping and subdivision
and takes the fastest level that scores 0.70 of the best**; see the section
below. 60..200 BPM, six-second window, 100 Hz grid, once a second, published
when two readings in a row agree within 2 %, trusted when R at the lag is at
least 0.2. (v0.1.0 preferred the half lag at 70 % of the best on the raw
summed flux, and read 62 for 125 on the release video's groove.)

**The harness's `--frames 0` always exits 1.** Its only way to end is the
reader hanging up, and the fleet's rule is that a hang-up is exit 1 rather
than SIGPIPE's silent 141. Documented in the harness header; `--frames N`
ends cleanly with 0.

**Two new negative-control knobs and one plugin flag** (`levelDetector`,
`detuneSemitones`, `debugFractionalScale`) exist only for the harness. None
is reachable from a parameter, and `debugFractionalScale` is 0.0 on every
frame the plugin renders; the shader's `uFrac` branch is the cost of a grid
check that can fail.

**No presets and no OpenFX port in 0.1.0.** Neither is required for 0.1.0. The user
guide (`docs/USER-GUIDE.md`) and the browser demo (`demo/`) were added at
release. v0.2.2 adds five Arena-native presets in Resolume's own menu, but
still no Preset control (see "Arena-native presets").

**The repeat guard's numbers are the fleet's** (v0.2.2): `kRepeatSeconds`
0.0005 and `kMaxRepeats` 8, as standards and its siblings have them. A repeat
restates the time exactly, and a real frame moves it by far more than half a
millisecond in either unit, so the guard needs no unit; eight covers Resolume's
preview, output and thumbnails with room, and a ninth draw at one time is a
host clock that has stopped while the audio plays on.

**The presets keep the show's plumbing** (v0.2.2): Tempo Source and BPM (how
the show is clocked), Bin Law and Bin Value (how Resolume's FFT is read, a fact
about the host and not a look), Audio (routing), Scale (framing), and the whole
Tempo Out group. Recalling a look must never start or stop a tempo send, or move
the port it goes to.

**Tempo Out's controls (issue #5)** — Send Tempo (off), OSC Port (integer,
1024..65535, 7000), Default BPM (integer, 60..200 like the detector, 120 as the
issue asked), When Lost (Hold / Default, Hold), Hide Screen (off), as their own
group "Tempo Out" appended after About (ids 23..27) so no released id moves.
Always 127.0.0.1: another machine is out of scope and would bring macOS's
Local Network prompt. Hold sends nothing new (Resolume keeps the last tempo);
Default sends Default BPM before the first confirmation and when lost. When
Lost touches the Detected row clock only under Default; under Hold the clock
is exactly v0.1.1's.

**Tempo Out sends the detected tempo whatever Tempo Source says.** Tempo Source
is the row clock's business; with Send Tempo on, Host and Detected converge.

**Rounded to 0.1 BPM, a 0.5 BPM hysteresis, at most once a second; 1 + 3 sends
two seconds apart before NOT TAKEN; "already there" sends nothing; a value
Resolume took is never re-asserted against an operator.** Chosen, not
measured: the settled detector's wobble is a few tenths (0.26 worst on the
grooves), and a tempo that followed it would re-time every BPM-synced clip.
v0.2.1 measures the 0.5 from Resolume's reported tempo as well as the last
value sent, but only when Resolume does not hold that value (it never took it:
after NOT TAKEN a new value goes out, so switching OSC Input on is enough). When
it held it and its tempo then moved without this sender -- a hand, Link,
another controller -- the state is OVERRIDDEN, and only a move of 0.5 from the
last value sent re-sends: **the operator rule wins over the comparison with
Resolume, by decision.** It holds across a lost beat: an operator's tempo set
in a break survives the same beat coming back. The cost: a new track within
0.5 BPM of the old one does not undo a hand-set tempo.

**The header's `*` now means confirmed and live**, not merely settled: it comes
at about 6 s on a steady beat, not 4, and goes back to `?` two seconds into
silence or eight without a confirmation. The browser demo's port carries the
same rule.

**One sender per process**, a static owner with a two-second takeover, so two
Pattern clips cannot fight over the tempo and a stopped clip does not hold the
job for ever. v0.2.1: an instance with nothing to send (Hold, nothing confirmed
or lost) does not hold it at all, an owner sending only Default BPM gives way
to one with a live detected tempo, and a sender that gets the job back after
another instance had it forgets what it sent. v0.2.0's first-come owner kept
the job with nothing to say, and a second instance that had confirmed a tempo
showed ANOTHER SENDS for ever.

**v0.2.1's numbers are the investigation's candidate 13, re-implemented.** A
three-second reading every second while live; two in a row within 1 %, R 0.5
each, sound, more than 2 % from the live tempo and not x1/2, x2/3, x3/2 or x2
(3 % slack); a 6 s hold; the confirmed tempo the mean of up to 8 agreeing
publications. Chosen on the prototype's measurements (`--follow`'s change set,
150 steady grooves, 300 degraded cuts, 72 noise runs, 216 lock-then-noise
runs), not derived. The fast value's rule (the three readings when the
six-second window agrees, else the newest) and the hold's are this build's,
after the traps above.

**No settle send.** The brief offered one more send about 8 s after a change
if the confirmed value had moved 0.2 from the last sent. The prototype measured
it: 41 extra sends over the 150 steady grooves (every first lock is a "change"),
against 1 without. Not clean, so not built; a change can still end up to 0.5
from the six-second value (the hysteresis), as in v0.2.0.

**The status row says HOLD, not WAITING, under Hold whenever nothing confirmed
fits what is playing** -- nothing confirmed yet, lost, or `TempoCurrent()` false
(live, but no qualifying publication has agreed with the confirmed tempo for
3 s) -- whatever Tempo Source says. Under Default the value carries a `?`
instead (`120.0? OK`). The header's `*` is unchanged: confirmed and live.

**Hide Screen is transparent black** (all four channels 0), not the theme's
background: under Alpha or Add it should add nothing.

**The BPM slider reads in BPM** through `GetParameterDisplay` ("125.0 BPM");
every other id gets what the SDK's default would show, computed without the
SDK's default (which dereferences a pointer that is null outside a host).

---

## The browser demo

`demo/` is the page at https://pattern-demo.stoatworks-labs.com, built on the
shared kit in `stoatworks-backend/resolume-demo/` (vendored into `demo/vendor/`;
never edit it here) and served by this repo's own Worker through a proxied DNS
record plus a route, because the zone is out of Workers custom domains. It is
two halves, and they are not equally faithful.

**The shader is the plugin's.** `VERTEX_SHADER`, `FRAGMENT_SHADER_A` and
`FRAGMENT_SHADER_B` in `demo/plugin.js` are the three raw strings in
`source/Shaders.cpp`, spliced in by script rather than typed, and the page joins
A + B as the C++ compiler joins adjacent literals. `demo/tools/check_shaders.py`
compares each raw string and the join character for character;
`tools/verify.sh` runs it as "demo shaders". One program, one triangle from
`gl_VertexID`, the R8 font texture and the RGBA8UI screen texture, as
`Renderer::Draw`.

**Everything on the CPU is a port that only a reader checks:** `tracker/Bands`,
`tracker/Tracker` (clock, ring, onset detector with its priming and seed, the
tempo detector, the meters), `Screen::Compose`, `LayoutFor`, the palettes,
`Controls.h`, `ToOption` / `Int`, the uniform packing and `Font.cpp`. While
building it the port was run frame for frame against the C++ (a one-file
printer over `Tracker.cpp`, `Bands.cpp` and `Screen.cpp`, 2,100 frames across
a restart, a tempo change, eight channels under Log / Power with swing and
Keep, and the detector settling on a metronome) and every line was identical —
but that check lives in nobody's verify script, so the page still says a reader
is the only check.

Decisions made rather than asked:

- **No audio, no microphone.** The page synthesises the 64 bins from a
  drum-loop-like programme (kick, clap, a stab whose peak bin moves, closed and
  open hats on a 16-step grid at 125 BPM; also a metronome, a sparse pattern
  and silence), laid out as the Linear law assumes and written as magnitudes,
  with a ±5 % per-bin jitter from an integer hash as the harness does. Every
  frame is a function of the clock alone. The page hands the port the
  programme's tempo as the host's (`SetBeatInfo`), never calls `SetSampleRate`
  (44.1 kHz assumed, as in the plugin), and says on every surface that the
  spectrum is the page's and the thresholds were set on synthetic spectra.
- **Speed, Rows Visible and Scale are dropdowns**: the kit has no integer type.
- **The Audio buffer and the About block are not on the panel**; the clip
  picker and "use my own" are removed (a source with zero inputs); no backdrop
  (the screen is drawn opaque).
- **The kit's clock is the plugin's `SetTime`** in seconds; `Clock`'s unit
  measurement is not ported. Restart goes backwards, a loop point, as the
  plugin treats it.
- **v0.2.2's clock changes are not ported.** The page declares seconds, so it
  has no unit vote and no switch for `Clock`'s offset to cover; and the repeat
  guard (`AdvanceUnlessRepeat`) is not in `demo/plugin.js`. Nor are the Arena
  presets: they are Resolume's menu, not a control, and the page keeps its own.

## What is genuinely verified, and what is assumed

**Verified, by measurement, on this machine (Apple Silicon, macOS 26.4),
2026-09-24**, `tools/verify.sh` all green: the numbers in the tables above; 17
controls live at 640x360 and 320x180; the pipe's byte count and its exit
status on a hang-up; a universal bundle that exports `plugMain`, ad-hoc signs,
instantiates under `oxbow selftest` and probes as **SW Pattern / PN01 / source
/ inputs 0..0 / 22 params**. `--wav` was exercised on a synthesised ten-second
track (a 124 BPM kick, snare, hats and bass written with Python's stdlib): 600
frames out at 60 fps, notes landing in four channels through the plugin's own
audio input; and a cue script drove `Host BPM`, `Theme` and `Bin 30`.

**v0.1.1, 2026-09-25**, `tools/verify.sh` all green again with the new steps:
`--groove` (45 of 45, v0.1.0's detector failing 15), the release video's
soundtrack at 30 and 60 fps (44 of 44 readings each), and `--grid` under the
software renderer; the About block regenerated by `sync-about.py` at v0.1.1.

**Tempo Out, v0.2.1, 2026-10-12** (branch `claude/v0.2.1-relock`, not
released): `--follow` added and `--send` extended, numbers above; `--groove`
and `--detected` print byte for byte what v0.2.0's build prints (the six-second
detector did not change: `Estimate` is its old body); the demo's port run
against the C++ `Tracker` on seven spectrum programmes (cuts at 30 and 60 fps,
a crossfade, a metronome change, a gap, a beat into noise, a steady groove):
360 detection cycles, confirmed tempo, live, lost and the fast re-lock flag
identical to six decimals (a scratch driver, not in verify.sh). None of it has
met Resolume.

**Tempo Out, 2026-10-11** (v0.2.0), `tools/verify.sh` all green with `--send`
and `--osc` added: the numbers in "Tempo Out" below; Hide Screen's 230,400
transparent pixels; 20 controls that draw live at both rasters, Send Tempo and
OSC Port skipped by design; `--names` clean as written and as Resolume reduces
names. The demo port's confirmation logic was run against the C++ on a
metronome / silence / tempo-change script (40 s, 60 fps): identical to six
decimals every second — a scratch driver, not in verify.sh.

**v0.2.2, 2026-11-29** (branch `claude/arena-presets`, not released),
`tools/verify.sh` all green against a fresh universal build, the oxbow step
and the "Arena presets" step included, ending "all checks passed":

- **Repeat draws.** `--redraw`: 0 of 1,200 and 0 of 1,000 frames differ drawn
  three times an instant (v0.2.1's way: 739 and 975). The repeat-draws step: 900
  frames at 560x200, `--repeat 3` byte for byte `--repeat 1`, at the host's 124
  BPM at 50 fps with 8 channels and under Detected at 60 fps.
- **The clock as Resolume drives it.** `--hostclock`: worst step 2.0 ms off a
  frame, the switch included (v0.2.1: 499,000 s); 21 rows in 2.5 s (v0.2.1:
  4,324,688); 0 false notes (v0.2.1: 3); the first tempo at 4.00 s.
- **GL state.** `--glstate` on the GPU and on the software renderer, at 640x360
  and 320x180, Hide Screen off and on: InitGL succeeds, 0 left changed, 0 bytes
  of the picture different (v0.2.1's code: InitGL failed; 990 left changed over
  90 draws and 689,305 bytes off).
- **The log.** `--diag`: the first constructor 0.049 ms, no disk; the folder
  made through a path with a quote (v0.2.1's shell: not made).
- **Arena presets.** The compiled-in XML is what `presets/arena.json` says.
- **In Arena 7.29 on macOS**, through its REST API: the plugin loaded, all five
  presets are listed and each recalls exactly (`arena_presets.py check`), and
  each was drawn there as a still (`arena_presets.py shots`). None was checked
  moving, and none of the fixes above was watched in Arena.

**The cost**, `pntest --bench`, fastest of five passes of 200 frames with the
drum loop playing and other plugin builds loading this machine: **0.041 ms at
1280x720, 0.054 at 1920x1080, 0.128 at 3840x2160** (0.2–0.8 % of a 60 fps
frame). One triangle, two small textures, a few hundred multiply-adds on the
CPU; the screen texture is re-uploaded every frame (at most 92 x 41 cells).

**Assumed, or not yet done:**

- **In Resolume on macOS, only driven through REST.** v0.2.2's presets were
  checked in Arena 7.29 (above); the repeat guard, the clock's switch,
  `HostGLState` and the log folder are proven by the harness against what Arena
  does, not watched in Arena. No real audio has reached it in a host. How the
  parameters present in the inspector there is untested. The
  harness has run on this Mac's GPU and on CI's software renderer (green on
  the release commit). On Windows the fleet's Arena gate (plugin-bench,
  `arena/expect/pattern.json`) passed 9/9 in Resolume Arena 7.27.1 on
  llvmpipe: load, register, listed as a source, 23 controls matching, render,
  the five visual controls live (BPM inconclusive: three header digits on a
  still), clean log, Arena alive; the 12 audio-driven controls SKIP for want
  of a sound device. That was v0.1.0; the v0.2.1 code passed the same gate with
  28 controls on 2026-10-12 (the README's Status has it). v0.2.2 on Windows:
  Arena 7.27.1 on win-lab (Mesa llvmpipe) loaded it with every control as declared and listed and recalled all 5 presets exactly; the gate passed 9 checks and failed none (2 skipped).
- **The 64 bins.** Layout, value law and sample rate are the operator's
  switches and the host's `SetSampleRate`, not measurements. An hour in Arena
  with a signal generator would settle all three for the whole fleet.
- **The detector's thresholds** (ratio 1.5..12, a one-second floor, 50 ms
  refractory, the 1e-4 absolute floor, the eighth-of-level seed) were set on
  synthetic spectra and one synthetic WAV through the harness's own FFT, whose
  normalisation is not Resolume's. Sensitivity is the hedge.
- **The tempo detector** has met a metronome, 45 rendered grooves and the
  release video's synthesised soundtrack through the harness's FFT, never
  programme material through Resolume's. The level ratio 0.70 and the register
  edges (400 Hz, 5 kHz) were set on those fixtures; the margins either side of
  the ratio are 0.03. A breakbeat with ghost snares and sixteenth hats, and a
  four-on-the-floor with an off-beat bass at 80 and 90, still read at the wrong
  level (`--groove` prints them, unasserted).
- **`barPhase`** is unused (open question 1).
- **Tempo Out has never sent a tempo to a Resolume.** The message form was
  measured by hand in Arena 7.27.1 on the Windows VM (UDP from outside the
  plugin, read back over REST). Unmeasured: the plugin's own datagram
  arriving there; Resolume reporting its new tempo through `SetBeatInfo` (the
  NOT TAKEN logic stands on it); whether a clip at opacity 0, or bypassed,
  still runs; Hide Screen under Resolume's blend modes; the BPM display string
  in the inspector; Ableton Link carrying an OSC tempo to its peers; a
  thumbnail or preview instance claiming the sender's place.
- **`StoatworksAbout.h` and `ATTRIBUTIONS.md` are generated** by the backend's
  `sync-about.py` and `sync-attributions.py` since registration; the About
  block has five entries (`PT_ABOUT_BUTTON_4` carries the user guide).

**Found filming the release video** (2026-09-24, `stoatworks-backend/video/projects/pattern/render.py`,
a synthesised 125 BPM track through `--wav`, so the harness's FFT and
normalisation, not Resolume's):

- **A quiet band hears the leading edge of any sharp transient.** A 150 Hz
  burst with a hard attack wrote all eight channels on its first frame: the
  first block containing an onset holds only its first milliseconds, whose
  spectrum is broad, and a silent band's threshold is `kAbsoluteFloor` = 1e-4,
  far below a −60 dB leak of a 0.6 kick. Each band's floor learns the leak in
  about `kFloorSeconds`, after which the same kick stays in its band. The
  video's instruments got 6 ms attacks and 6th/8th-order Butterworths. Whether
  Resolume's FFT leaks the same way is unmeasured; the guide documents the
  behaviour rather than a fix, because the absolute floor is a tuning with no
  measurement behind either side.
- **A band with a sustained instrument in it adapts to that instrument.** With
  the bass under the kick (both in bin 0), eight channels wrote the kick in
  channel 2 (bins 1–2, the leak) and never in channel 1: bin 0's floor was
  held up by the bass's own frame-to-frame movement and the kick failed the
  4.24 ratio there. Not a defect of the detector as specified; a fact about
  running it on programme material.
- **The tempo detector read the half note, not the beat.** Three takes read 62
  for 125 and a syncopated first cut read 100 (five sixteenths). Tried at
  release: halving the best lag repeatedly at a 50 % score instead of once at
  70 % — `--detected` still passed and the reading did not change, so it was
  reverted. The video uses Host and Manual. **Fixed in v0.1.1**; the cause, the
  method and the numbers are in the next section.

---

## The detected tempo, v0.1.1

**The defect.** v0.1.0 summed every bin's flux into one envelope and took the
best autocorrelation lag between 60 and 200 BPM, preferring half of it when it
scored 70 % as well. On the release video's groove it read 62 for 125, and 100
on a syncopated cut; the metronome check passed throughout.

**The cause, measured** (a Python prototype of the harness's FFT and the
tracker's envelope first, then the C++ in `pntest --groove` with v0.1.0's
detector kept as `legacyTempo`):

1. **Loudness decides the metre on a raw sum.** 64 linear bins put the kick in
   bin 0 and the hats across fifty bins. A backbeat whose kick flux dwarfs its
   clap is an envelope that repeats at the half note (kick to kick); one whose
   hats dominate repeats at the eighth. v0.1.0 read 160 for 80, 200 for 100,
   and 62 for 125, on the same groove at different tempos.
2. **The half-lag test cannot see through it.** An autocorrelation at the beat
   of a kick-clap-kick-clap envelope is the kick-clap cross term; when K >> C
   it is a fraction of the half note's K^2 + C^2, far below 70 %. Halving more
   eagerly (the release agent's attempt) halves the metronome's fine answers
   too, and never touches the case where the best lag is already a fifth.
3. **The frame rate moves it.** The envelope is the flux held across 100 Hz
   grid cells, so a 30 fps host quantises onsets to 33 ms. The same groove
   read 124.84 at 60 fps and 62.06 at 30 fps (the video was 30 fps); every
   earlier check ran at 60. `--groove` now runs 24, 30, 50 and 60.
4. **A half-sample period loses to its double.** Peaks of the unsmoothed
   envelope's autocorrelation are about two samples wide, so a period of 37.5
   samples (160 BPM) splits between lags 37 and 38 at ~0.72 while 75 (80 BPM)
   scores 1.0. Any integer-lag comparison of octaves is biased by where the
   period falls on the grid.

**The method, and why this one.** The brief offered a comb at 1/2x, 1x and 2x
with a perceptual prior, and per-band flux. A prior alone cannot do it: the
80..170 range spans more than an octave, and a log-Gaussian centred anywhere
disfavours either 80 (against 160) or 170 (against 85) — at 120 it is exactly
symmetric about 85/170. So the prior only picks the family and the evidence
picks the level:

- **Three registers, standardised.** Low (< 400 Hz), mid (400 Hz..5 kHz), high
  (> 5 kHz) by bin centre under the bin law, each a flux envelope, smoothed by
  a 20 ms Gaussian (fixes 4.), standardised to unit variance (fixes 1.: the
  clap counts as much as the kick, so the kick-clap alternation IS the beat),
  weighted 1, 1, 0.5 (hats subdivide; they should not vote as much as the
  body of the kit) and by the register's own best autocorrelation, so a
  register with only noise drops out. The registers are fixed, not the
  user's channels: the tempo must not change when Channels or Band Split does.
- **S(T) = 0.5 R(T/2) + R(T) + R(2T)**, R the unbiased autocorrelation of the
  sum, each term the largest value within one sample of the fractional lag.
  A beat is grouped (2T) and subdivided (T/2). The half note's subdivision is
  the beat, so it scores well too — but the beat is faster and scores within
  the ratio; the eighth's subdivision is the sixteenth, mostly empty.
- **Family then level.** argmax of S times a log-Gaussian prior (120 BPM, one
  octave) over a quarter-sample grid picks the family, which removes the 4/3
  and 5/4 relatives a dense groove correlates at (v0.1.0's 100 for 125). Then
  among the family's members (x1/4..x4 in range), with no prior, the fastest
  whose S is >= 0.70 of the best. A pure pulse puts its own level at 0.8 of
  its half-tempo relative by construction.
- **Refinement** by a parabola on R at the largest multiple of the lag that
  fits, up to four, divided back down: precision x4.
- **Two readings in a row within 2 %** before a tempo is published or changed
  (the demo's drum loop at 30 fps read 62.98 on its first, three-second window
  and 126.00 on its second). Settling moves from 3.00 s to 4.00 s; a single
  octave slip no longer re-anchors the row clock. This is a partial answer to
  open question 6 (it is a confirmation, not a median).

Deterministic: fixed windows, fixed grids, no randomness, the same arithmetic
in the JS port (checked below). Chosen over a phase-aware fold (the envelope
folded at the candidate period, halving while the opposite phase is strong),
prototyped in Python on the same fixtures: on the raw or log-compressed sum
it could not separate a syncopated kick at 80 from double time at all, and
on standardised registers it left a margin of 0.02 where this leaves 0.065. The weights (0.5, 1, 1), the ratio 0.70 and the 0.5 on the high
register were chosen on the `--groove` fixtures; a sweep of a, b in S found
every choice leaves a gap of 0.04..0.08 between the true beat and the double
time impostor, and this one leaves 0.065.

**Before and after, per groove** (the final reading at 16 s; `pntest --groove`
prints both on every line):

| Groove (60 fps unless said) | 80 | 90 | 100 | 110 | 125 | 140 | 150 | 160 | 170 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| backbeat, v0.1.0 | **160.43** | **180.53** | **200.17** | 109.47 | 124.87 | 139.74 | 150.01 | 160.42 | 170.90 |
| backbeat, v0.1.1 | 80.10 | 89.99 | 100.09 | 110.01 | 125.00 | 140.06 | 149.98 | 160.08 | 169.96 |
| kick-heavy, v0.1.0 | 80.06 | 89.90 | 100.07 | 109.48 | 124.87 | **137.75** | 149.99 | 160.59 | 170.85 |
| kick-heavy, v0.1.1 | 80.10 | 89.99 | 100.09 | 110.01 | 125.00 | 140.07 | 149.98 | 160.08 | 169.96 |
| syncopated kick, v0.1.0 | **160.38** | **180.49** | **200.13** | 109.48 | 124.87 | 139.72 | 150.02 | 160.42 | 170.91 |
| syncopated kick, v0.1.1 | 80.02 | 90.00 | 100.12 | 110.00 | 124.98 | 140.04 | 150.01 | 160.05 | 170.00 |
| syncopated pluck, v0.1.0 | **160.48** | **180.59** | **200.15** | 109.47 | 124.86 | 139.72 | 150.01 | 160.42 | 170.90 |
| syncopated pluck, v0.1.1 | 80.11 | 90.00 | 100.03 | 110.01 | 124.99 | 139.97 | 149.99 | 160.07 | 169.97 |

(v0.1.0's final readings near the truth were often not within +-1 by 6 s, or
not continuously: the 15 failures are counted on settling, not on the last
reading.) House, the video's groove, at 115/120/125/130/135: v0.1.0 115.29,
120.03, 124.84, **128.96**, **133.99**; v0.1.1 114.99, 120.01, 124.98,
129.96, 134.97. At 125 BPM and other frame rates: backbeat at 24 fps v0.1.0
**62.57**, v0.1.1 125.12; at 30 fps 125.00 and 124.94; at 50 fps 124.98 and
124.97; house at 30 fps v0.1.0 **62.06**, v0.1.1 124.86. The soundtrack at 30
fps: v0.1.0 read 62, 100 and 125 by turns (7 of 45 readings right); v0.1.1
44 of 44 from 4 s, 124.50..125.02.

**Still wrong, printed and not asserted:** the breakbeat (kick on 1, the "a" of
1 and the "and" of 3; snare on 2 and 4 with ghosts at 0.3; sixteenth hats)
reads 159.99 at 80, 70.03 / 75.00 / 79.99 / 85.00 at 140..170, and does not
settle at 125; right at 90..110. The house groove at 80 and 90 reads 160.00
and 179.98 (its off-beat bass and hats are a real eighth-note pulse). Both are
metres where the half or double reading is defensible; the guide says to use
Host or Manual for them.

**The demo's port.** `demo/plugin.js` carries the same detector. Run against
the C++ `Tracker` (a scratch driver over `Tracker.cpp` and `Bands.cpp`) on
eight identical spectrum files — the video's soundtrack, backbeat 80 and 170,
syncopated kick 80, syncopated pluck 125, a 24 fps metronome, the harness's
drum loop, the breakbeat at 160 — every one of 138 once-a-second readings was
identical to six decimals. That check, like the rest of the port's, is not in
`verify.sh`. On the page's own programmes the port reads the drum loop as 125
from 4 s at 60 fps and 5 s at 30 fps (v0.1.0: 62.2 at 30 fps), the metronome
as 120, and never settles on the sparse programme (one kick a bar is 31 BPM,
out of range; v0.1.0 read 62..64 there).

---

## Tempo Out

Issue #5 (VJPandaAU, 2026-10-09): set Resolume's tempo from the detected one,
hide the screen, and fall back to a default when confused.

**The way out.** FFGL 2.x has no host call that sets anything: `SetBeatInfo`
runs host to plugin, and the only messages a plugin raises are events about
its own parameters. Resolume's REST API could do it (`PUT
/api/v1/parameter/by-id/{tempo id}`), but its webserver is off by default,
holding it on stopped Arena 7.27.1 quitting on macOS (fleet note), the id has
to be found in a `GET /composition`, and it is TCP from a render thread. OSC
over UDP to 127.0.0.1 is one datagram.

**The message, measured** in Arena 7.27.1 on the Windows VM, UDP to
127.0.0.1:7000 and the tempo read back over REST, before any code:
`,f 0.2083333` -> 119.99998 and `,f 0.5` -> 260 (a float is normalised over
20..500), `,f 97.5` and `,f 140` -> 500 (clamped), `,i 120` -> 120,
`,sf "a" 119.9` -> 119.9 and `,sf "a" 87.25` -> 87.25. OSC Input was off by
default (`<Input Enabled="0" Port="7000"/>` in osc.xml). So the absolute form:
48 bytes, independent of the range, fractions kept. Bitfocus's Companion
module sends a plain float BPM to this address, which by this measurement
sets 500.

**When.** `TempoSender` (OscSend.h) — the target is `Tracker::TempoTarget()`,
the confirmed tempo while live (Tracker.h, "Confirmed, live and lost"); see
"Decisions taken without asking" for the numbers and why.

**Measured** (`pntest --send`, `--osc`, 2026-10-11, the fake Resolume reporting
its tempo through SetBeatInfo every frame, starting at 100):

| Case | Result |
| --- | --- |
| metronome 120, 60 s | one send, 120.0 at 6.00 s; Taken |
| Resolume already at that value | no send; Taken |
| 120 for 20 s then 140 | 120.0 at 6.00, 140.0 at 27.00 |
| Resolume never takes it | 120.0 at 6, 8, 10, 12 s; NOT TAKEN |
| operator sets 128 at 20 s | no further send; Resolume stays 128 |
| Hold, 140 then silence at 15 s | 140.1 at 6 s only; header `*` at 14.5 s, `?` at 29 s |
| Default 100, 140 then silence | 100.0 at 0, 140.1 at 6.00, 100.0 at 16.98 (2 s after the last sound) |
| metronome, noise from 12 s, metronome from 36 s | lost at 23.02 s, live again at 41.00 s |
| the video's house groove at 125, 30 fps, as audio | one send, 124.8 at 6.00 s |
| 72 runs x 60 s of steady noise as audio | 0 sends (82 with `unconfirmedTempo`) |
| two instances | one send between them; the second takes over at 12.00 s when the first stops at 10 |
| (v0.2.1) 120 for 20 s then 140 | 120.0 at 6.00, 140.1 at 24.00 (the fast re-lock; v0.2.0 140.0 at 27.00) |
| on the wire | exactly `/composition/tempocontroller/tempo\0\0 ,sf\0 a\0\0\0 42f00000`, 48 bytes, on a kernel-chosen port; a port change re-sends at once; off sends nothing |

### Tempo Out, v0.2.1

Steve (VJPandaAU, #5): slow to follow a tempo change, and sometimes sends
nothing. Measured first (the investigation, 2026-10-12), then built:

| | v0.2.0 | v0.2.1 |
| --- | --- | --- |
| hard cut, house 124 to five grooves, 30 and 60 fps (10) | 6.0 s median, 8.0 worst; 4 of 10 more than one message | **4.0 s** median and worst; every one one message |
| 3 s gap (10), from the new music | 5.0 median, 6.0 worst | 5.0, 6.0 (the tempo is lost in the gap; the new music is a first lock) |
| 8 s crossfade (10), from its start | 11.0 median, 12.0 worst | **8.0**, 10.0 |
| sends after a change that are not the new tempo (30 changes) | 5 | **0** |
| a change to x2/3, x3/2, x1/2 or x2 (backbeat and house, 12 runs) | 5..8 s, one message each | identical, send for send (the slow path, by design) |
| 72 one-minute noise runs | 0 sends | 0 sends |
| 216 lock-then-noise runs (locks at 100, 124, 150) | 0 false sends | 0 false sends |
| 150 steady grooves (5 kinds x 15 tempos x 2 fps, 8 ms jitter) | 29 re-sends in 9 runs (backbeat 128, 30 fps: 127.7 / 128.4 nine times) | **1** (syncopated pluck 128, 30 fps: 127.6, then 128.1 at 12 s) |
| 300 degraded cuts (jitter, FFT hop 1024/2048, a falling FFT) | never sent 8; median first send 6.0 s; 52 runs with a wrong send | never sent 8 (the same 8: the new music never confirms); median **4.0 s**; **7** runs with a wrong send |
| the status row while the new music never confirms | `<old> OK` for ever | `HOLD` within about 6 s |
| a second instance that confirms while the first hears nothing | never sends | sends |

The 8 never-sends are the breakbeat (and the house groove at 160 with the
coarsest FFT) never confirming: the rules for trusting a tempo are unchanged,
so the fix there is to say so (HOLD) and to tell the operator how to see it
(Tempo Source = Detected; the log). The v0.2.0 column is this build with every
v0.2.0 rule switched back on (`v020Rules` in the harness), which reproduces the
investigation's numbers for the shipped plugin exactly (29 re-sends, 8 of 300,
52 runs, 6.0 s).

**What it still gets wrong, by construction:** it sends what the detector
confirms, at the detector's metrical level — the breakbeat and the off-beat
bass at 80..90 would set Resolume to half or double. And a music clip on BPM
Sync transport hears every tempo Tempo Out sets; the guide says to keep music
on Timeline.

---

## Arena-native presets (v0.2.2)

Five presets in Resolume's own preset menu, written by the fleet kit
(`~/Projects/infrastructure/stoatworks-backend/resolume-presets/`) into
`Documents/Resolume Arena/Presets/Sources/SW Pattern/`: Green Phosphor 8 (green,
8 channels, 25 rows visible, VU on, effects column off), Blue Half-Time (blue, 4
channels, 32 rows at Speed 12 so a row is an eighth, 31 visible), Full Pattern
(grey, 8 channels, 33 visible, VU off, Keep Notes on, Sensitivity 0.65), Swung
Groove (the defaults with Swing 0.667, each odd row a third of a row late) and
Sparse Hits (blue, 4 channels, 32 rows at Speed 12, effects off, Sensitivity
0.25, Band Split 0.2). Every one sets the same twelve controls: Theme, Channels,
Rows, Rows Visible, Show VU, Show Effects, Speed, Swing, Keep Notes, Sensitivity,
Band Split and Fold Octaves (on in all five). Ledger keyed `PN01`.

- **There is no Preset control, so every preset is Arena-only and
  `presets/arena.json` is written by hand.** Edit it, then run
  `python3 ~/Projects/infrastructure/stoatworks-backend/resolume-presets/arena_presets.py build <worktree>`,
  which writes `presets/arena/**.xml`. `cmake/ArenaPresets.cmake`
  (`arena_presets_embed(pattern_core … PN01)`) compiles that in, so commit both:
  the build needs nothing but CMake. verify.sh's "Arena presets" step runs the
  kit's `build . --check` and fails if the XML is stale; it is skipped loudly
  when the kit is missing (`ARENA_PRESETS_KIT` overrides the path).
- **Choices are written by option NAME** ("Green", "8", "32"), looked up in
  `presets/arena-schema.json`'s stored values, never by position.
- **`keep` (no preset touches them):** Tempo Source, BPM, Bin Law, Bin Value,
  Audio, Scale, Send Tempo, OSC Port, Default BPM, When Lost, Hide Screen (see
  "Decisions taken without asking"). A source's preset is a `VideoSource` and
  carries no Opacity. The About block is text and buttons: never carried.
- **Against a running Arena:** `arena_presets.py harvest <worktree>` re-reads the
  control list into `presets/arena-schema.json` (redo it when a control
  changes); `check` and `shots` need Arena restarted on the new build, because
  it reads the preset folder once, at startup.
- **The install:** the constructor calls `installBundled` once per process, only
  inside Arena or Avenue. It replaces only a preset it wrote and the user hasn't
  edited, and never deletes one, so a renamed or dropped preset stays on users'
  disks: keep the names stable. `STOATWORKS_ARENA_PRESETS=off` stops it. Its
  logger, `presetLog`, calls `diag::init` itself, because in Resolume the first
  constructor comes before InitGL has opened the log. `source/ArenaPresets.{h,cpp}`
  and `cmake/ArenaPresets.cmake` are vendored by the kit's `sync.sh`: fix the
  master, never here.
- Names are file names: Arena drops commas from a listed name, and the kit's
  `build` refuses one.
- In Arena 7.29 on macOS all five were listed, recalled exactly and drawn as
  stills, never watched moving.

---

## Open questions

1. **Should row 0 lock to the host's downbeat?** `SetBeatInfo`'s `barPhase`
   could place the cursor: `rows = 16 x barPhase + 64 x bars`, or a soft
   correction of the anchor towards it. It needs a measurement of how Resolume
   drives that float — cadence, resolution, wrap — before it is safe.
2. **What Resolume actually puts in the 64 bins**, and at what sample rate.
   `Bin Law`, `Bin Value` and the 44.1 kHz default are the hedge.
3. **Is the volume law right for programme material?** On the synthetic WAV
   real onsets read `C01`..`C18` because the floor adapts to a busy signal and
   the strength is measured against it. A law that measured the onset against
   the band's recent maximum, or a slower floor, would read fuller. Untested on
   music through the host.
4. **Should a fresh 8 x 8 face replace graticule's 5 x 7?** The classic tracker
   look is a wider cell. It would be drawn here, not copied; it is a day's
   work and a `--grid` rerun.
5. **Is 64 rows in 7.7 s (at 125 BPM) the right ring length for a wall?** A
   32-row option exists; a 16-row one would make the overwrite visible every
   two bars.
6. **Should Detected tempo smooth its updates?** Each published reading
   re-anchors the clock. Since v0.1.1 a reading is published only when the one
   before agrees within 2 %, which stops single octave slips; small drift on
   music with a weak pulse still re-anchors every second. A median of three
   is still the obvious next step.
7. ~~Should the tempo detector weight the low band, or the onsets, rather
   than the total flux?~~ **Closed in v0.1.1**: three standardised registers
   and a pulse scored by its grouping and subdivision, with `--groove` over 45
   rendered grooves and v0.1.0 as its negative control. See "The detected
   tempo, v0.1.1". What remains open is the breakbeat and the off-beat-bass
   groove at 80..90 (above), and anything measured through Resolume's FFT.
8. **Does Resolume report an OSC-set tempo back through `SetBeatInfo`, and
   how soon?** Tempo Out's "taken" and its resends stand on it. One session in
   a real Resolume with an audio device answers it, and the log's `tempo out:`
   lines are the evidence.
9. **Does a clip on a layer at opacity 0, or bypassed, still run?** If it
   does, Hide Screen is a convenience; if not, it is the only way to sit
   unseen in a show.
10. **Should Tempo Out fold the tempo into an operator's range** (say
    90..180) to stop half / double readings reaching the show? Cheap, and the
    obvious next step if real music bears the octave errors out.
11. **Does the three-second re-lock hold on programme material through
    Resolume's FFT?** Its thresholds (R 0.5, 1 %) were chosen on rendered
    grooves; on the long window's own (R 0.2, 2 %) noise after a lock sent 18
    false tempos in 72 runs, so the margin is real but unmeasured on music.
