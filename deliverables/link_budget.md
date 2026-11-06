# Link Budget — 2.4 / 5.6 GHz IQ Radio Link

Status: working draft. Values marked **(A)** are assumptions to confirm — see §7.

## 1. Design point and assumptions

| Parameter | Value | Notes |
|---|---|---|
| Bands | 2.45 GHz (ISM), 5.6 GHz (U-NII) | budgeted separately in §5 |
| Range (design point) | 10 m LOS | (A) — drives everything, see §6 |
| Symbol rate Rs | 20 MS/s | (A) |
| Modulation | 16-QAM, Gray mapping | |
| Pulse shape | RRC α = 0.35, TX filter + matched RX filter | |
| Occupied / noise bandwidth | Rs(1+α) = 27 MHz | |
| Interpolation | ×8 (2.4 GHz), ×16 (5.6 GHz) | DAC/ADC at 160 / 320 MS/s |
| Frame sync | Barker-11 preamble | role unclear — see Q2 |
| Channel coding | Convolutional K=7, rate 1/2, soft-decision Viterbi + interleaver | the "simple algo" |
| Payload rate | 20 MS/s × 4 bit/sym × 1/2 = **40 Mbit/s** | |
| Target BER | 1e-6 | (A) |
| TX power | 20 dBm, PA backed off 6 dB below P1dB (no DPD) | see Q4 |
| Antennas / cables | 2 dBi each end, 0.5 dB cable each side | (A) |
| RX noise figure | 5 dB (LNA ~3 dB + mixer + ADC) | (A) |
| Required SNR | 13 dB | 11 dB Es/N0 (coded 16-QAM @ 1e-6) + 2 dB implementation loss |

## 2. Transmitter

```mermaid
flowchart LR
  SRC["Source data"] --> SC["Source coding (TBD — Q8)"] --> CC["Channel coding: conv K=7 r=1/2 + interleaver"] --> MAP["16-QAM mapper (Gray)"] --> PRE["Barker-11 preamble insertion"] --> RRC["RRC pulse shaping α=0.35 + interpolation ×8 / ×16"] --> DAC["DAC 160/320 MS/s"] --> IQM["Quadrature modulator (direct conversion)"] --> LO["LO synthesizer"] -.-> IQM --> VGA["VGA"] --> PA["PA class-AB, 6 dB back-off, no DPD"] --> BPF["BPF"] --> ANT["TX antenna 2 dBi"]
```

| Block | Function | Active component (placeholder — confirm against lab HW) |
|---|---|---|
| DAC | 160 / 320 MS/s, feeds modulator | FPGA JESD204B core or dual DAC (AD9779-class) |
| Quadrature modulator | Zero-IF up-conversion | Wideband IQ modulator (ADL5375-class) |
| LO synthesizer | Carrier for I/Q mixing | Fractional-N PLL (ADF4351-class) |
| VGA / PA | Gain control, final amplification | VGA (ADL5330-class) + class-AB PA module, no DPD |
| BPF / antenna | Harmonic suppression, radiation | SAW/LC filter + 2 dBi omni |

## 3. Receiver

```mermaid
flowchart LR
  ANT["RX antenna 2 dBi"] --> BPF["BPF"] --> LNA["LNA (NF ~3 dB)"] --> IQD["Quadrature demodulator"] --> LO2["LO synthesizer"] -.-> IQD --> AGC["AGC / VGA"] --> ADC["ADC 160/320 MS/s"] --> MF["Matched filter (RRC)"] --> TR["Timing recovery (Gardner)"] --> CR["Carrier recovery (Costas)"] --> EQ["Equalizer (LMS)"] --> DEM["16-QAM demapper / LLR"] --> DEINT["Deinterleaver"] --> VIT["Viterbi decoder"] --> SD["Source decoder"] --> OUT["Data out"]
```

| Block | Function | Active component (placeholder) |
|---|---|---|
| LNA | First gain, sets system NF | Discrete GaAs/InGaAs LNA (SKY67159-class) |
| Quadrature demodulator | Zero-IF down-conversion | IQ demodulator (ADL5380-class) + PLL LO |
| AGC / VGA | Keep ADC in range | VGA with AGC loop (AD8367-class) |
| ADC | 160 / 320 MS/s | Dual ADC (AD9226-class) or FPGA JESD204B |
| DSP chain | Matched filter → timing → carrier → equalizer → demap → decode | FPGA / software — partition TBD (Q3) |

## 4. Budget formulas

- Free-space path loss: FSPL(d) = 20·log10(4πd/λ) → **40.0 + 20·log10(d[m]) dB @ 2.45 GHz**, **47.4 + 20·log10(d[m]) dB @ 5.6 GHz**
- Noise floor: N = −174 dBm/Hz + 10·log10(27 MHz) + NF = **−94.7 dBm**
- Margin = P_rx − N − SNR_required

## 5. Link budget at the 10 m design point

### 2.45 GHz

| Item | Value |
|---|---|
| TX output power | +20.0 dBm |
| TX cable loss | −0.5 dB |
| TX antenna gain | +2.0 dBi |
| **EIRP** | **+21.5 dBm** |
| FSPL @ 10 m | −60.0 dB |
| RX antenna gain | +2.0 dBi |
| RX cable loss | −0.5 dB |
| **Received power** | **−37.0 dBm** |
| Noise floor | −94.7 dBm |
| **SNR** | **+57.7 dB** |
| Required SNR (BER 1e-6, coded) | 13.0 dB |
| **Link margin** | **+44.7 dB** |

### 5.6 GHz (same TX/RX assumptions)

| Item | Value |
|---|---|
| EIRP | +21.5 dBm |
| FSPL @ 10 m | −67.4 dB |
| **Received power** | **−44.4 dBm** |
| Noise floor | −94.7 dBm |
| **SNR** | **+50.3 dB** |
| Required SNR | 13.0 dB |
| **Link margin** | **+37.3 dB** |

Receiver sensitivity: −94.7 + 13 = **−81.7 dBm**.

### Margin vs range (LOS)

| Distance | 1 m | 5 m | 10 m | 50 m | 100 m | 500 m | 1 km |
|---|---|---|---|---|---|---|---|
| Margin @ 2.45 GHz | 64.7 | 50.7 | 44.7 | 30.7 | 24.7 | 10.7 | 4.7 dB |
| Margin @ 5.6 GHz | 57.3 | 43.3 | 37.3 | 23.3 | 17.3 | 3.3 | −2.7 dB |

## 6. Reading the margin — about that 50 dB target

With ISM-legal power and 2 dBi antennas, **50 dB of margin only holds out to ~5 m at 2.45 GHz and ~2 m at 5.6 GHz**. Maximum LOS range at 0 dB margin is ~1.7 km (2.4 GHz) / ~0.7 km (5.6 GHz). The numbers above are free-space only — indoor NLOS fading at these bands easily adds 10–20 dB. Either the link really is a few meters long, or the 50 dB target needs to be re-derived from a range + availability requirement (e.g., 99.999%).

## 7. Open questions / architecture challenges

1. **50 dB margin vs physics.** What range and availability actually drive this target? Conventional fade margins are 10–20 dB; 50 dB at 2.4 GHz implies a ~5 m link under ISM EIRP limits (≤36 dBm).
1. **Barker-11: spreading or preamble?** Used as a spreading code it multiplies bandwidth ×11, which breaks the 27 MHz noise bandwidth and the 40 Mbit/s rate. If it's only frame sync, say so — the chain then looks like plain narrowband 16-QAM, which is fine, but the two don't mix.
1. **"Mixing in radio/SW" needs a decision.** Zero-IF is simple but at 5.6 GHz LO phase noise and I/Q imbalance degrade 16-QAM; low-IF avoids the DC spike. Discrete front end or integrated transceiver (AD9361-class)? And who owns interpolation/pulse shaping — FPGA inside the radio or external DSP?
1. **Skipping pre-distortion is a power tax.** 16-QAM needs good EVM, so the PA runs ~6 dB below P1dB (already assumed in §5). Confirm the chosen PA meets EVM at 20 dBm out, or EIRP drops and margin follows.
1. **Receiver is under-specified.** "De-mix IQ" alone won't demodulate 16-QAM: AGC, matched filter, timing recovery, carrier recovery, and an equalizer (any multipath → ISI) are all required. Which blocks are HW, which SW?
1. **Why ×8 at 2.4 GHz but ×16 at 5.6 GHz?** If the DAC clock is fixed, the interpolation factor differs per band and the RRC filter must be redesigned per factor. What fixes the clock?
1. **Is dual-band a hard requirement?** 2.4 and 5.6 GHz differ by 2.3× — shared LO/PA/antenna is impractical, and EIRP rules differ per band. Two front ends, or one band with the other as fallback?
1. **What is the payload?** If it's generic data, source coding adds latency for nothing. If it's video/voice, name the codec — its overhead and error propagation change the budget.

*Assumed TDD (half-duplex), matched polarization, 290 K noise temperature.*
