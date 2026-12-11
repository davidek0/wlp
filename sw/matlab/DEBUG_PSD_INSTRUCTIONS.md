# Debug brief: RX PSD analysis — CFO-wrap hypothesis (OTA link)

## Mission

Sync works over the air, but demod fails: BER 0.3-0.5, constellation smeared
(no binning at grid points), eye diagram closed even at QPSK. The leading
hypothesis is that the coarse CFO estimate is **wrapped** (ambiguous), so the
demod fights a large residual frequency ramp. Your job: confirm or kill this
from the RX debug PSD, then apply the pre-approved fix if confirmed.

## System state (all verified in MATLAB and on hardware)

- Link: N210 TX host (`tx_hw_control_loop.m`) -> upconverter PCB -> antenna ->
  air -> RX PCB -> N210 RX host (`rx_hw_control_loop.m`).
- Current config: `fs = 5e6`, `sps = 10`, `beta = 0.50`, `Rs = 500 kHz`,
  shaped band = 0.75 MHz, Hamming(15,11), Barker-13x2 preamble.
- Frame: 808,381 samples @ 5 MHz (~162 ms at 16-QAM).
- `wtx` is divided by 16 inside `tx.m` (deliberate: the PCB amps were
  saturating; backing the drive off fixed the TX spectrum). Do not remove.
- RX detector (in `rx.m`): normalized, gain-invariant Barker-half score,
  threshold `tau = 0.64` (do not change). DC removal at rx entry (do not
  remove). Score semantics: ~0.59 = payload-only capture, ~0.25 = noise,
  >= 0.64 = synced preamble.
- Coarse CFO ambiguity = `fs/(2*13*sps)` = **19,230 Hz** with the current
  sps=10 (it was 48 kHz at the old sps=8 config).
- Latest hardware print: `rx cfo coarse: +17 Hz` — ambiguous: the true offset
  could be 17 + k*19,230 Hz for any integer k.

## Data available (RX host, base workspace)

- `rxLog(k).ys` — raw capture of frame k (after /2^15 scaling; peak ~1 = clip).
- `rxLog(k).rxState` — `.syncScore .frameStart .freqOffset .gainEstimate
  .symsRaw .symsEq .bits .decoded`.
- `refBits` — source bits; `txState`, `wtxRef` — reference frame + params.
- TX host: `txLog(k)` — frame #, wall clock, send time.
- Debug figures (RX, `debug=true`): frame-sync score, constellation, EVM
  histogram + EVM over time, eye of equalized payload, "Spectrum (PSD)" figure
  (capture vs matched+equalized curves).

## Step 1 — Measure the bump position (the decisive reading)

1. Run `rx_hw_control_loop('debug', true, ...)` until a synced frame.
2. Use the **capture** PSD (blue curve of the "Spectrum (PSD)" figure), or
   compute a PSD of `rxLog(end).ys` yourself (fs = 5 MHz, x-axis in Hz,
   span +/-2.5 MHz).
3. Find the ~0.75 MHz shaped plateau and measure its **center offset from
   0 Hz**. Precision aids:
   - A **narrow tone at the plateau's center** is the TX PCB's LO leak riding
     along the signal; its offset from DC = the TX/RX LO mismatch, to the Hz.
     (The RX-local LO leak sits at exactly DC and is already removed by the
     DC subtraction — it will not appear.)
   - No tone: take the midpoint between the plateau's -3 dB edges.
4. Compare the offset against the wrap candidates 17 + k*19,230
   (k = 0, +/-1, +/-2): 0, +/-19.2 kHz, +/-38.5 kHz.

## Step 2 — Record the corroborating diagnostics

- `max(abs(rxLog(end).ys))` — near 1.0 => RX chain clipping (alternate cause).
- EVM-over-time figure: growing with symbol index => accumulating impairment
  (CFO wrap or clock drift); flat => static distortion (saturation).
- Constellation shape: arcs/ring segments => rotation; corner-squash =>
  saturation.
- Early-vs-late BER: compare `rxState.decoded` against `refBits` (strip
  `txState.padMsg` tail) over the first vs last quarter of the payload.
  Early-good/late-garbage => accumulating impairment.

## Step 3 — Decision tree

- **Bump/tone at ~+/-19.2 or +/-38.5 kHz => CFO wrap CONFIRMED.**
  Fix (pre-approved): multi-hypothesis coarse CFO in `rx.m`'s `cfoCoarse` —
  score EVM at f0 + k*19,230 for k in -2:2 (in addition to the existing
  +/-1500 Hz, 15 Hz grid around each candidate), keep the best. Then rerun the
  offline battery below; expect CFO print to jump to the true offset, binned
  constellation, open eye, BER < 1e-3 on hardware.
- **Bump centered at 0, no tone => CFO exonerated.** Check clock drift:
  if early-vs-late BER splits, the two N210 master clocks differ by ppm over
  the now-162 ms frame. Mitigations to propose to the user (do not implement
  without asking): shorter frames, or a blockwise timing/gain re-estimate.
- **max|ys| >= ~0.9 => RX saturation.** Lower RX gain, retest, re-read Step 1.

## Offline verification battery (run before touching hardware again)

MATLAB is at `/usr/local/bin/matlab`. Run `matlab -batch` from a temp cwd
(`src()` saves `imgBitsPadded.mat` to cwd; keep the repo clean). Build frames
with the current config: `[w, st] = tx(src(), 5e6, M, false)` and demod with
`[zs, r] = rx(y, false, M, st.sps, st.beta, st.span, st.fs)`.

Cases (expect BER 0 unless noted):
1. Clean, M=16 and M=4 (score ~0.97 / ~0.93).
2. Attenuated x0.05 (score must be unchanged — scale invariance).
3. CFO injected at +5, +19.5, +38 kHz via
   `w .* exp(1i*2*pi*(f/st.fs)*(0:numel(w)-1)')` — after the fix all must
   decode BER 0; before the fix, 19.5/38 kHz will smear (this is the repro).
4. Noise-only => frameFound=false, score ~0.25. Payload-only (shaped QAM
   without preamble) => NO SYNC, score ~0.59.
5. Delayed frame (zeros prepended) => frameStart equals the delay.

Note: viz's image-compare plot writes `output.jpeg` into the repo via
`which('src')` — if any test run dirties it, `git checkout -- output.jpeg`.

## Constraints

- Do not change `tau`, the detector structure, the DC removal, the wtx/16
  scaling, or fs/sps without explicit user approval.
- `checkcode` must stay clean on any edited file (pre-existing accepted
  warnings: rxLog/txLog growth in the loops).
- Report back: bump/tone offset in Hz, max|ys|, EVM-over-time shape,
  early-vs-late BER, and the CFO print before/after any fix.
