# pattern

A tracker's pattern editor written by the music as it plays, as an FFGL
**source** for Resolume Arena/Avenue. C++17/GLSL 4.10, CMake MODULE →
universal `.bundle` (macOS) + Windows `.dll`. MIT. Released as v0.1.0 on
2026-09-24, v0.1.1 on 2026-09-25 (the Detected tempo's octave fix) v0.2.0 on
2026-10-11 (**Tempo Out**: the detected tempo sent to Resolume's composition tempo
over OSC, and Hide Screen) and v0.2.1 on 2026-10-12 (Tempo Out follows a change in
seconds, as one message). v0.2.2 next: five Arena-native presets, the repeat-draw guard,
the clock's switch onto the host's without a seek, `HostGLState`, and a log folder made
without a shell. In Resolume on macOS only driven through REST (v0.2.2 in Arena 7.29).

Read `AGENTS.md` before touching the row clock, the onset detector, the band
split, or any tolerance in the harness.

## Commands (CMake)
- Configure: `cmake -B build -DCMAKE_BUILD_TYPE=Release`
- Fast dev build: add `-DCMAKE_OSX_ARCHITECTURES=arm64` (use a different
  directory, e.g. `build-dev`; `tools/verify.sh` deletes and rebuilds `build`)
- Build: `cmake --build build`
- Install into Arena: `cmake --install build` → `~/Documents/Resolume Arena/Extra Effects`
  (untested; never run by this repo's own workflow)
- Render a frame offline: `./build/pntest --out /tmp/f.png --size 1920x1080 --frames 300 --audio beats --host-bpm 125`
- Set anything by name: `--set "Channels=1" --set "Theme=2" --set "Bin Law=1"`
  (options by index: Tempo Source 0 Host, 1 Detected, 2 Manual; Rows 0 = 64,
  1 = 32; Channels 0 = 4, 1 = 8; Bin Law 0 Linear, 1 Log; Bin Value 0
  Magnitude, 1 Power; Theme 0 Grey, 1 Blue, 2 Green; When Lost 0 Hold,
  1 Default). **Never `--set "Send Tempo=1"` without `--set "OSC Port=N"`**:
  the render would send to 7000, and a Resolume on this machine takes it.
- Feed it audio: `--audio beats|metronome|tone:N|noise|sweep|silence|house`
  (`--audio-bpm N`, `--audio-until S`; `house` is the release video's groove rendered as
  audio, through the FFT like a `--wav`), `--wav track.wav`, `--spectrum bins.txt`;
  the host's tempo: `--host-bpm N`
- Draw like Resolume: `--repeat N` (`--out`, `--pipe`) draws each instant N times at one
  host time; the frame is the last draw's
- Frames for video: `./build/pntest --pipe --size 1920x1080 --fps 60 --wav track.wav --host-bpm 124 --script cues.txt | ffmpeg -f rawvideo -pix_fmt rgba -s 1920x1080 -r 60 -i - out.mov`
  — a cue script is `frame  Parameter Name  value`; `Host BPM` and `Bin 0`..`Bin 63`
  are accepted there too. A reader that hangs up gets exit 1 (SIGPIPE is
  ignored); `--frames 0` runs until that hang-up and so always exits 1.
- List parameters: `./build/pntest --list`

## Verify
- Everything: `tools/verify.sh` (fresh universal build + every check + `--glstate` on the
  hardware and software renderers + the repeat-draws step + two sweeps + oxbow + the Arena
  presets step; bash, not zsh). It ends "all checks passed"
- **The tracker, with no GL context at all:**
  - `./build/pntest --timing` — the cursor on floor( t / T ) mod Rows, every frame of ten minutes, host clock at 499 million ms
  - `./build/pntest --onset` — a burst in band k writes one note in channel k on the current row, nowhere else
  - `./build/pntest --prime` — loud audio already playing when the clip starts writes no false note
  - `./build/pntest --pitch` — a peak at bin j is the note the bin law predicts, both laws, folded and not
  - `./build/pntest --ring` — the next pass overwrites; a row with no onset is cleared, or kept with Keep Notes
  - `./build/pntest --detected` — a metronome within ±1 BPM inside six seconds (measured: 4.0)
  - `./build/pntest --groove` — drum grooves rendered as audio (backbeat, kick-heavy, syncopated
    kick and pluck at 80..170 BPM, the video's house groove) at the right metrical level by 4.0 s;
    v0.1.0's detector (`legacyTempo`) must fail them
  - `./build/pntest --tempo-wav track.wav --truth 125 [--from 4] [--fps 30] [--legacy]` — a real
    file's detected tempo once a second (verify.sh runs the release video's soundtrack when the
    backend checkout is present)
  - `./build/pntest --send` — Tempo Out against a fake Resolume: one send per confirmed tempo, ≤1/s,
    0.5 BPM hysteresis, 1 + 3 sends then NOT TAKEN, no fight with an operator (also across a break),
    When Lost Hold/Default, one sender per process and the job to whoever has a tempo, the lost
    state, the status row's HOLD, no revival after a silence, a steady 30 fps backbeat sent once, 72
    noise runs send nothing; negative controls: no hysteresis, `unconfirmedTempo` (noise gets
    through), and each v0.2.0 rule v0.2.1 replaced (`averageThree`, `keepOwnership`,
    `debugSenderOnlyStatus`, `staleRevival`, `lastSentOnly`) plus `ignoreHand`
  - `./build/pntest --follow` — Tempo Out following a change of music: house 124 then five grooves by
    a cut, a 3 s gap or an 8 s crossfade, at 30 and 60 fps. A cut sent within 5 s (median; measured
    4.0), as ONE message, nothing in between over all 30 changes, and 72 lock-then-noise runs send
    nothing false; v0.2.0's confirmation (`noFastRelock` + `averageThree`) must fail the first
    three, and the fast re-lock on the six-second window's thresholds (`laxFastRelock`) the last
  - `./build/pntest --osc` — the plugin's own UDP socket to a listener on 127.0.0.1 (kernel-chosen
    port, never 7000): exactly the 48 bytes of `,sf "a" 120.0`; the plain `,f` form must fail
  - `./build/pntest --names` — no name over 16 characters, none duplicated (as written or as
    Resolume addresses it), and GetParameterDisplay answers every id with no host
  - `./build/pntest --font` — the glyph table
  - `./build/pntest --redraw` — every instant drawn three times at one SetTime (Resolume's preview,
    output, thumbnails) leaves every cell, row, meter and tempo where one draw does: house 124 and
    the pluck 128 under Detected at 60 fps, house 124 on the host's tempo at 50 fps with 8 channels,
    0 of 1,200 / 1,000 frames differ; more than 8 draws in a row is a stopped clock and counts.
    Negative control `debugNoRepeatGuard` (739 of 1,200 and 975 of 1,000 differ)
  - `./build/pntest --hostclock` — SetTime in ms from 499,000,000, the unit NOT forced, the first
    12 frames paced in real time: no step across the two clocks (worst 2.0 ms off 16.7), 21 rows
    and pattern 0 after 2.5 s, a loop point reads 1 s back, no false note from loud noise at the
    start, the first tempo at 4.00 s. Negative control `Clock::debugStepAcross` (a 499,000 s step,
    4,324,688 rows)
  - `./build/pntest --diag` — the process's first constructor under 2 ms (0.049) and no disk; the
    log folder made at InitGL by mkdir(2), three levels deep, through a path with a quote. Negative
    control: v0.2.1's shell `mkdir -p` must not make it. Run it on its own: the log opens once per
    process
  - `--redraw`, `--hostclock`, `--diag` and `--glstate` are ctest entries too
- The checks that read pixels: `./build/pntest --grid` (640x360 and 320x180, Scale 1–4 and Auto)
  and `./build/pntest --glstate` (a dirtied host state before InitGL and every draw, 90 frames at
  640x360 and 320x180, Hide Screen on and off: InitGL succeeds, reported on its own line; nothing
  left changed; the picture the clean state's byte for byte; negative control
  `Renderer::debugLeakGLState`). `PNTEST_RENDERER=software` forces Apple's software renderer,
  which verify.sh runs for both
- Repeat draws through the real ProcessOpenGL (verify.sh): `--pipe --size 560x200 --frames 900
  --audio house` with `--repeat 1` and `--repeat 3`, shasum equal, once at `--host-bpm 124 --fps 50
  --set "Channels=1"` and once at `--set "Tempo Source=1"` (60 fps). **560x200, never a small
  raster**: 160x90 crops the 8-channel screen and hides the difference
- The Arena presets are current: verify.sh's "Arena presets" step runs the kit's
  `arena_presets.py build . --check` (kit path overridable with `ARENA_PRESETS_KIT`; skipped
  loudly without the backend checkout)
- Cost: `./build/pntest --bench`
- No dead controls: `python3 tools/sweep.py` (`--size WxH`, `--jobs N`, `--binary PATH`)

Every check carries its negative control and asserts that it fails.

## Arena presets
- SW Pattern (`presets/arena/Sources/SW Pattern/`) has five, all Arena-only (there is no
  Preset control): Green Phosphor 8, Blue Half-Time, Full Pattern, Swung Groove, Sparse
  Hits. Each sets the same twelve: Theme, Channels, Rows, Rows Visible, Show VU, Show
  Effects, Speed, Swing, Keep Notes, Sensitivity, Band Split, Fold Octaves. Ledger `PN01`
  (`arena_presets_embed(pattern_core … PN01)`).
- **`presets/arena.json` is hand-written.** Edit it, then
  `python3 ~/Projects/infrastructure/stoatworks-backend/resolume-presets/arena_presets.py build <worktree>`
  for `presets/arena/**.xml`, compiled in by `cmake/ArenaPresets.cmake`. Commit both: the
  build only embeds the XML. Choices are by option NAME ("Green", "8", "32"), looked up in
  `presets/arena-schema.json`.
- `keep`: Tempo Source, BPM (the show's clock), Bin Law, Bin Value (how Resolume's FFT is
  read), Audio, Scale, and the whole Tempo Out group (Send Tempo, OSC Port, Default BPM,
  When Lost, Hide Screen). A source's preset carries no Opacity. The About block is never
  carried.
- `presets/arena-schema.json` is `arena_presets.py harvest <worktree>` against a running
  Arena; redo it when a control changes. `check` and `shots` need Arena restarted on the new
  build (it reads the preset folder once, at startup).
- `source/ArenaPresets.{h,cpp}` and `cmake/ArenaPresets.cmake` are vendored by the kit's
  `sync.sh`; edit the master. The constructor calls `installBundled`, which writes only
  inside Arena/Avenue, once per process, and never deletes: keep preset names stable once
  shipped. `STOATWORKS_ARENA_PRESETS=off` stops it.

## Notes
- **The CPU decides everything; the shader draws a character screen.**
  `tracker/Tracker` is the clock, the ring, the onsets, the tempo detector and
  the meters; `Screen` turns its state into a grid of cells and an integer
  origin and scale; the shader only decides which cell a pixel is in. A wrong
  note is a tracker fix; a wrong pixel is a Screen or shader fix.
- **The row phase is `base + ( t - anchor ) / T` in double**, re-anchored when
  the period changes, with a 1e-6 row allowance in the floor. Never accumulate
  it, never keep it in float: Resolume's clock is ~499 million ms.
- **The tempo detector is three standardised registers, not the summed flux.** Low (<400 Hz),
  mid, high (>5 kHz) by bin centre, fixed whatever Channels says; each smoothed, standardised and
  weighted by its own periodicity; `S(T) = 0.5 R(T/2) + R(T) + R(2T)`; a prior picks the family, the
  fastest level within 0.70 of the best is the beat; two readings in a row within 2 % publish.
  Summing raw flux is what made v0.1.0 read 62 for 125. AGENTS.md has the numbers.
- **Frame one primes**: the previous spectrum is set to the current one and each
  band's floor is seeded at an eighth of its level. A zero or reversed host
  time advances nothing.
- **The clock's switch onto the host's is not a seek** (Clock.h). The frame the unit is
  voted, the reading changes from the wall clock (a fraction of a second) to Resolume's
  ~499,000 s; read raw that is a forward jump the tracker clears, re-rows and re-primes on.
  `mOffset` carries the reading on by that frame's own host step and is kept from then on.
  A forced unit (every check but `--hostclock`) has no switch, so only `--hostclock` sees it.
- **Repeat draws:** Resolume draws every instant 2+ times at one SetTime. `ProcessOpenGL`
  calls `AdvanceUnlessRepeat`: a host step under `kRepeatSeconds` (0.0005; raw units until
  the unit is known) advances nothing, for up to `kMaxRepeats` (8) in a row; more is a
  stopped clock and counts. The effect only shows with attacks the FFT smears over frames
  (`--audio house`, `--wav`) or under Detected; one-frame synthetic bursts at 60 fps hide it.
- **`HostGLState` (`GLState.h`)** in `Renderer::InitGL`, `Clear` and `Draw`: the host's
  framebuffers, viewport, clear colour, colour mask, blend/depth/scissor/cull, program, VAO,
  units 0-1 and the active unit, unpack buffer and unpack store saved on entry and restored
  from the destructor; blend, depth, scissor and cull off, colour writes on, no unpack buffer
  and tight rows meanwhile. It restores the host's VALUES, not zero (v0.2.1 reset to zero).
  **A host's unpack buffer made InitGL fail outright** (the font upload read from it), so
  `--glstate` reports InitGL on its own line.
- **`diag::init` makes the folder with mkdir(2)**, one level at a time, never a shell. The
  constructor touches no disk; the one exception is the preset installer inside
  Arena/Avenue, whose logger (`presetLog`) calls `diag::init` itself.
- **The onset is spectral flux over a one-second mean**, on a rising frame, with
  a 50 ms refractory. The rising-edge term is what stops a held note re-firing;
  the negative control has to drop it AND the memory.
- **Band edges are (k / N)^gamma in bin index**, forced strictly increasing so
  no channel is ever empty. `Bin Law` decides what a bin *means* in hertz, not
  which bins a channel gets.
- **Fold Octaves is on by default**, because under Linear at 44.1 kHz only three
  bins are inside C-1..B-3 and a column of `---` reads as broken.
- **Keep Notes is off by default**: clearing is what makes a sparse passage
  leave dots and an arrangement change show as replacement.
- **GLSL reserved words**: `patch sample input output filter common active half
  layout flat`. The locals are `cellIndex`, `inCell`, `bar`.
- `SetParamInfo` clamps a STANDARD default into 0..1; Speed, Rows Visible and
  Scale are `FF_TYPE_INTEGER`, which is exempt. An option's SDK range reads back
  0..1; `--list` prints the real one.
- Override `SetTextParameter` to return `FF_SUCCESS` for the About block, or no
  host can instantiate the plugin.
- `pattern_core` is an OBJECT library, not STATIC.
- macOS build must be universal. Verify with `lipo`, never the build log.
- FFGL id is `PN01`. Display name `SW Pattern`. Bundle id `com.stoatworks.ffgl.pattern`.
- **Tempo Out** (`source/OscSend.{h,cpp}`, `Tracker::TempoTarget`): FFGL cannot set host state,
  so it is one OSC datagram to 127.0.0.1:OSC Port, `/composition/tempocontroller/tempo ,sf "a" <bpm>`.
  Measured in Arena 7.27.1: a plain `,f` there is NORMALISED over 20–500 (`,f 140` → 500), `,i 120`
  is exact, the `"a"` form is exact with fractions. OSC Input is OFF by default in Resolume.
  It sends the CONFIRMED tempo (three publications in consecutive cycles, R ≥ 0.3, sound in the
  last second, within 2 %; the value is the mean of the run, up to eight) — noise publishes and
  never confirms. A six-second window straddling a change DOES publish in-between values that
  confirm one after another (v0.2.0 sent a cut 124 → 128 as 125.0, 127.1, 127.7), so since v0.2.1 a
  live tempo also reads the last 3 s every second (`Tracker::Estimate( kTempoShortWindow )`): two
  short readings in a row within 1 %, R ≥ 0.5, > 2 % from the live tempo and not ×½ ×⅔ ×1½ ×2
  confirm at once, and for 6 s the six-second window cannot pull it back. A confirmation from
  before a silence that lost the tempo never comes back. Socket opened lazily from `ProcessOpenGL`
  only, non-blocking, no thread, no TLS. One sender per process (static owner, 2 s takeover); an
  instance with nothing to send lets go, and a live tempo outranks a Default BPM sender. AGENTS.md
  has the numbers.
- **The ids after About are Tempo Out's** (23..27): appended so no released id moved. `IsAbout()`
  is the About test now, not `>= PT_ABOUT_TEXT`; a static_assert pins the ids.
- **Never sweep Send Tempo or OSC Port** (sweep.py SKIPs them): on, a render sends to port 7000.
- `StoatworksAbout.h` and `ATTRIBUTIONS.md` are GENERATED by the backend's
  `sync-about.py` and `sync-attributions.py`; do not edit them by hand. The
  About block is five entries (`PT_ABOUT_BUTTON_4` is the user guide) and the
  `static_assert` in `Pattern.cpp` holds the count.

## Not done yet
- **In Resolume on macOS, only driven through REST**: v0.2.2 loaded in Arena 7.29, all five
  presets listed and recalled exactly (`arena_presets.py check`) and drawn as stills
  (`shots`), never watched moving. The repeat guard, the clock switch, `HostGLState` and the
  log folder are proven by the harness, not in Arena. No real audio has reached it in a
  host. The harness has run on this Mac's GPU and on CI's software renderer. v0.2.2 on
  Windows: Arena 7.27.1 on win-lab (Mesa llvmpipe) loaded it with every control as declared and listed and recalled all 5 presets exactly; the gate passed 9 checks and failed none (2 skipped).
- No phase lock to the host's `barPhase` (rate lock only).
- A quiet band hears the leading edge of a sharp transient (AGENTS.md's traps,
  the user guide). The Detected tempo's octave error on grooves is fixed in
  v0.1.1; a breakbeat with ghost snares and an off-beat-bass groove at 80..90
  BPM still read at the wrong level (printed by `--groove`, not asserted).
- No Preset control (the five presets are Arena-only), no OpenFX port. User guide in
  `docs/`, browser demo in `demo/`.
- **Tempo Out has never sent a tempo to a Resolume.** Unmeasured: the plugin's own send arriving,
  Resolume reporting the new tempo back via `SetBeatInfo` (the NOT TAKEN, OVERRIDDEN and "already
  there" logic depends on it), a clip at opacity 0 / bypassed still running, Hide Screen under
  Resolume's blend modes, GetParameterDisplay's "125.0 BPM" in the inspector, Ableton Link
  propagation. v0.2.1's change latency (3–5 s), one message per change and the ownership hand-over
  are harness numbers on rendered grooves; none of it has run in Resolume with audio.

## Browser demo
- Live at https://pattern-demo.stoatworks-labs.com (Cloudflare Worker `pattern-demo`,
  `wrangler.toml`: a route on a proxied `AAAA 100::` DNS record, not a custom
  domain — the zone is at its 100-domain limit; delete the record and the page
  goes dark with a green deploy). A push to main deploys it (`deploy.yml`); by
  hand: `cf-run npx wrangler deploy` from the repo root, then verify by content:
  `curl -s 'https://pattern-demo.stoatworks-labs.com/?cb=1' | grep -o '<title>[^<]*'`.
- `demo/plugin.js` carries `source/Shaders.cpp`'s GLSL verbatim as three constants
  (vertex, and the fragment shader's two raw strings joined A + B), spliced in by
  script. `demo/tools/check_shaders.py` compares them character for character and
  `tools/verify.sh` runs it. **Change a shader, copy it across.**
- Everything else in `plugin.js` is a hand port (Bands, Tracker, Screen, LayoutFor,
  the palettes, Controls.h, ToOption, Render's uploads and uniforms, Font). Change
  the C++ and the page silently disagrees; only a reader checks it.
- The page has no Tempo Out group (no UDP in a browser). Its tracker port does carry the
  confirmed / live / lost rules, the fast re-lock and the run of eight included, because the
  header's `*` / `?` depends on them; a scratch driver checked them against the C++ to six
  decimals (v0.2.1: 360 detection cycles over seven programmes, identical; not in verify.sh).
- No audio: the page synthesises a 64-bin spectrum from a drum-loop-like programme
  on its own clock and hands the port the programme's tempo as the host's. Not
  Resolume's FFT. Speed, Rows Visible and Scale are dropdowns (no integer type in
  the kit).
- v0.2.2's repeat guard and clock offset are not ported: the page declares seconds, so
  there is no unit vote and no switch. Nor are the Arena presets (Resolume's menu, not a
  control).
- `demo/vendor/` is the shared kit — never edit it; fix it in
  `stoatworks-backend/resolume-demo/kit/` and re-run its `sync.sh pattern`.

## Diagnostics

`source/Diag.{h,cpp}` — log file only, no crash handler (this runs inside
Resolume). It records the GL driver, the host clock's unit, whether audio
reached the layer, which tempo the clock follows (and whether a detected one
is live, lost or not settled), and Tempo Out's transitions (`tempo out:` lines).
The folder is made by mkdir(2) at the first InitGL (a quote in the path is fine), never
through a shell.

    ~/Library/Logs/pattern/pattern.YYYY-MM-DD.log
