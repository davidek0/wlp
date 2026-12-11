# HW lab instructions — USRP tx/rx control loops

Two-file hardware link: `tx_hw_control_loop.m` runs on the TX host, `rx_hw_control_loop.m`
on the RX host. Each builds its own `comm.SDRu*` object directly (course-example style)
and loops. `hw_control.m` is scaffolding only (scope control + reference USRP wrapper for
simulations) — the loops do **not** use it.

## 0. Requirements

- MATLAB with **Communications Toolbox** and the **Communications Toolbox Support
  Package for USRP Radio** (provides `comm.SDRuTransmitter` / `comm.SDRuReceiver`).
  Check with `which comm.SDRuTransmitter` — if empty, install the support package.
- Both hosts: same checkout of this repo (same `assets/input.jpeg` — see §4).
- Run everything from `sw/matlab` (or `addpath` it).

## 1. Hardware hookup

| Item | TX USRP | RX USRP |
|---|---|---|
| IP | `192.168.10.12` | `192.168.10.10` |
| Platform | `N200/N210/USRP2` | same |
| MasterClockRate | `100e6` (GbE max, fixed) | `100e6` |
| CenterFrequency | `0` (baseband) | `0` — **must match TX** |
| Interp/Decim factor | 20 → host rate 5 MHz | 20 → host rate 5 MHz |
| SamplesPerFrame | `numel(wtx)` — 808,381 at M=16, ~1,616,431 at M=4 (set automatically) | same |
| Transport | `int16`, burst mode, 1 frame/`step()` | same |

- Host Ethernet adapters on subnet `192.168.10.0/24` (e.g. PC at `192.168.10.1`,
  netmask `255.255.255.0`), GbE cable to each USRP.
- IQ over cables: **TX I-out → RX I-in, TX Q-out → RX Q-in** (one cable per branch,
  matched lengths). Swapped I/Q shows up as a mirrored constellation (see §5).
- CenterFrequency 0 = baseband, as the upconvert PCB expects. The card's safe range is
  low (errors above ~30 MHz); the RF carrier comes from the PCB, not the SDRu.
  If 0 is ever rejected, use a small identical IF (e.g. `1e6`) on **both** sides.
- At zero IF expect an LO-leakage DC spike at 0 Hz in the spectrum — normal; see §5.

## 2. Pre-lab check (no hardware)

```matlab
main    % baseband e2e through ch(): src -> tx -> ch -> rx -> viz dashboard
```

Expect the link summary BER = 0 (noiseless / high SNR). If this fails, fix the sim first.
To simulate the robustness mode, set `M = 4` at the top of `main.m` before running.
For a short debug frame (eye diagram with ~210 traces instead of ~80k symbols),
replace `src()` with `src_text()` in `main.m` (both call sites).

`tx()` adds a pilot tone at `txState.pilotFreq` (default 2 MHz, amp 0.05, outside
the ±375 kHz signal band at fs = 5 MHz) and `rx()` hunts it (max of the PSD over
both halves past a 450 kHz DC margin, wrapped to ±fs/2) and derotates the
capture BEFORE sync and the matched filter — so the link tolerates |CFO| up to
~2 MHz (hard limit fs/2 = 2.5 MHz; at −2 MHz the tone lands on DC and is lost).
Pass `0` for `pilotFreq` on both sides to disable.

Optional radio smoke test: `course-material/Tx_Rx_Example.m` (professor's tone demo).
Minimal adjustments if it errors: add `'SamplesPerFrame', N` to the **TX** object too,
and set both CenterFrequencies equal (his `0`/`1000` mismatch is a placeholder).

## 3. Running the loops

Modulation order `M` (16-QAM default, `4` = QPSK for robustness) is an option on both
loops. **Both hosts must pass the same M** — nothing signals it over the air, and each
side sizes its frame from a locally rebuilt `tx()` pipeline. Both banners print the
order at startup (`%d-QAM`), so a mismatch is visible immediately.

RX host (start it first — `step()` blocks until samples arrive):

```matlab
rx_hw_control_loop()                                  % defaults: IP .5, fc 0, 16-QAM, loop forever
rx_hw_control_loop('M', 4, 'maxFrames', 20, 'debug', true)    % QPSK, 20 frames
```

TX host:

```matlab
tx_hw_control_loop()
tx_hw_control_loop('M', 4, 'maxFrames', 20, 'debug', true)
```

Options (both files): `IPAddress`, `CenterFrequency`, `MasterClockRate`, `M`
(QAM order, 16 or 4), `maxFrames` (`inf` = until Ctrl+C), `debug`. TX only: `CFO`
(Hz — inject a digital baseband frequency offset, e.g. `tx_hw_control_loop('CFO', 10e3)`
to test the RX pilot-seeded coarse + fine CFO correction over cable; expect
`CFO = +10000.0 Hz, BER = 0` on the RX side). Ctrl+C is safe — `onCleanup` releases
the radio.

Both hosts must use the same source call (`src()` or `src_text()`) and the same `M` —
each side sizes its frame from a local `tx()` run, so a mismatch shows up as NO SYNC
or a truncated capture.

Expected TX output:

```
tx loop: frame = 808381 samples @ 5.0 MHz host rate (interp=20), 16-QAM, Rs = 0.50 MHz
tx loop: sent frame 1 (808381 samples, ...)
...
```

(At QPSK the frame is ~2x longer: ~1,616,431 samples, since the same payload needs
twice the symbols — budget ~323 ms per frame.)

Expected RX output per frame (BER should be ~0 in cable loopback):

```
rx loop: frame 1, sync @ sample 1, CFO = +0.0 Hz, decoded 237024 bits, BER = 0.000e+00
```

## 4. Link parameters (for reference / sanity checks)

| Parameter | Value |
|---|---|
| Payload | `assets/input.jpeg` → 237,024 bits (src_text(): ~600 bits) |
| Frame (M=16) | Barker-13×2 + 80,805 16-QAM symbols → 808,381 samples ≈ 161.7 ms @ 5 MHz |
| Frame (M=4) | Barker-13×2 + 161,610 QPSK symbols → ~1,616,431 samples ≈ 323.3 ms @ 5 MHz |
| Symbol rate Rs | 500 kHz (sps = 10, fs = 5 MHz), shaped BW = Rs·(1+β) = 750 kHz (99% within ±315 kHz) |
| Pilot tone | `txState.pilotFreq` = 2 MHz, amp 0.05 (outside the signal band; 0 disables) — rx() takes the PSD max over both halves past a 450 kHz DC margin, wrapped to ±fs/2, and derotates before sync/MF |
| Hamming | (15,11), padMsg = 4 zero bits stripped after decode |
| Both hosts must derive the same frame length | they each run `tx(src())` locally — keep the repo/assets identical on both hosts, same source call, and pass the same `M` on both sides |

## 5. Debugging

Set `debug=true` on the loops. RX then logs per stage and pops figures:

```
rx sync: i0=1, score=0.970 (thresh=0.64)              % normalized preamble match, >= 0.64 = locked
rx cfo coarse: +.... Hz / rx cfo fine 1: ... Hz       % CFO correction stages
rx gain: |g|=..., phase=... deg                       % preamble-based channel estimate
rx demod: 80812 syms, EVM=...%, decoded ... bits      % + constellation & EVM plots
```

The sync score is gain-invariant (a fraction of preamble energy matched, [0,1]),
so it does not depend on radio gain — a weak-but-clean preamble scores the same
as a strong one. Calibrated on the real frame: payload-only captures top out at
~0.59, pure noise at ~0.25, and a real preamble stays above ~0.67. With the pilot
tone enabled (default), `rx()` hunts it and derotates the capture BEFORE frame
sync, so sync is CFO-immune (verified to ±2 MHz; hard limit |CFO| < fs/2 = 2.5 MHz); the raw noncoherent limit
|CFO| < fs/(2·13·sps) = Rs/26 ≈ 19 kHz at fs = 5 MHz, sps = 10 applies only with the
pilot disabled.

Debug figures (one named window each, refreshed per frame): frame-sync score
against its threshold, constellation (equalized vs raw, ideal grid), EVM
histogram + EVM over time, eye diagram of the equalized payload, and PSDs of the
raw capture vs the matched-filtered payload. The PSD pair is the link-budget
view: bump height over the noise floor, tone positions (signal bump at DC,
pilot at 2 MHz), and whether the ~750 kHz shaped band survived the front end.

TX debug (`debug=true` on `tx_hw_control_loop`) prints the frame's PAPR (the
average-power cost of int16 peak scaling), runs a **self-check**: the exact
frame through the full `rx()` pipeline *before* the radio — score, CFO, BER
against the source bits; if this fails the fault is in the frame, not the link.
Per frame it logs `txLog` (frame #, wall clock, send time) to the base
workspace, so the actual TX duty cycle can be checked against the RX capture
timing.

| Symptom | Likely cause | Fix |
|---|---|---|
| `comm.SDRuTransmitter` unresolved | support package not installed | install USRP support package |
| Connection error/timeout at object creation or first `step()` | wrong IP, NIC not on `192.168.10.0/24`, radio held by another session, firewall | check IP/NIC, `release` old objects, close other MATLAB sessions |
| `frame has N samples but SamplesPerFrame = M` | code/assets differ between hosts | sync the repo on both hosts (frame length comes from `src()`) |
| `NO SYNC` / `frameFound=0` | no window cleared the sync score (0.64). The printed score tells you which case: ~0.59 = payload-only capture (frame start outside the buffer — normal between TX bursts), ~0.25 or less = nothing arriving at all | nothing to fix for ~0.59 straddle captures (the next capture has the preamble); for low scores check TX is looping, raise TX/RX gains, shorten the link |
| score stuck consistently at ~0.3-0.5 | signal IS arriving but ~8 dB of junk power shares every sync window: an off-DC tone (TX LO riding along inside the band), ADC clipping, or in-band SNR ≈ -8 dB | check `max(abs(ys))` in a capture (≈ 1 = clipping → lower RX gain); check the bump is above the N210's own noise floor (raise gains/shorten link); check the tone's offset from DC — an in-band CW tone that strong also wrecks demod, fix it at the PCBs |
| sync lands mid-buffer, `score` well below 0.64 | weak signal or straddled buffer | check I/Q cables & amplitude; if `sync @ sample` is near the buffer end, the buffer straddled two TX frames — the next frame is clean (or increase the `pause(0.1)` in the TX loop) |
| sync OK, BER ≈ 0.5, constellation mirrored | I/Q cables swapped | swap I and Q cables (or the constellation is mirrored — BER stays high until fixed) |
| sync OK, BER ≈ 0.5, startup banners show different `%d-QAM` | TX and RX launched with different `M` | relaunch both loops with the same `M` (frame length and demod grid both depend on it) |
| sync OK, BER ≈ 0.5, constellation rotated | CFO beyond correction, or constant phase not absorbed | check the `CFO = ... Hz` printout. With the pilot on (default) sync + CFO correction tolerate LO offsets to ~±2 MHz — the pilot is derotated out BEFORE the matched filter, so the narrowband RRC can't reject the shifted signal; hard limit |CFO| < fs/2 = 2.5 MHz (beyond −2 MHz the 2 MHz pilot aliases onto DC and is lost). With the pilot off, sync itself fails above |CFO| > Rs/26 ≈ 19 kHz (score < 0.64). The RX spectrum shows the offset directly: the signal bump shifts from DC and the 2 MHz pilot shifts with it — fix large offsets at the PCBs |
| Tall narrow tone at 2 MHz in the capture PSD | pilot tone (`txState.pilotFreq`) — normal, rx() uses it as the coarse-CFO seed | move it (tx's 5th arg) or disable (0) if it ever interferes |
| Want to test CFO correction over cable | — | TX host: `tx_hw_control_loop('CFO', 10e3)`; RX should print `CFO = +10000.0 Hz, BER = 0` per frame |
| DC spike at 0 Hz | LO leakage at zero IF (normal) | harmless — `rx()` subtracts the capture mean before sync/demod, so it cannot inflate the sync score or bias the gain estimate |
| BER small but nonzero | noise/amplitude | check EVM% in debug; TX clipping warning is expected (peak ≈ 2.0 scaled to int16 full scale) — harmless, gain is estimated at RX |
| Spectrum squashed/stretched | interp/decim ≠ 10 (host rate ≠ 10 MHz) | loops set this from `txState.fs`; don't override |

## 6. File map

- `tx.m` / `rx.m` — baseband pipeline (modularized; `debug=true` for logs/graphs)
- `tx_hw_control_loop.m` / `rx_hw_control_loop.m` — the hardware loops (one per host)
- `main.m` — baseband e2e sim (`src → tx → ch → rx → viz`)
- `ch.m` — synthetic channel (sim only; not representative of the real USRP link)
- `src.m`, `src_text.m`, `source_enc.m`, `viz.m` — image bit source, random-text bit source (~600 bits, short debug frames), (unused) source coding, plotting
- `hw_control.m` — scaffolding: oscilloscope + reference USRP wrapper; not used by the loops
- `course-material/Tx_Rx_Example.m` — professor's original USRP tone demo
