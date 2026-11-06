# Link Budget — SDR Course Project (2.4 / 5.6 GHz, USRP N210)

Status: draft v3 — hardware confirmed as USRP N210 + external RF chain from intro slides. **(A)** = assumption to confirm — see §8.

## 1. Decisions

| Item | Decision | Rationale |
|---|---|---|
| Radio | USRP N210 + daughterboard; all DSP in MATLAB on host | given |
| Daughterboard | SBX (400 MHz–4.4 GHz) or UBX (10 MHz–6 GHz) — **WBX cannot reach 2.45 GHz** (max 2.2 GHz) | check which one you have |
| Band | **2.45 GHz** | 7.4 dB less path loss than 5.6 GHz at 100 m; 5.6 GHz needs UBX |
| Range | 100 m LOS | given |
| Antennas | Half-wave dipoles, 2.15 dBi both ends | given |
| TX RF chain | USRP → pre-amp (G=17 dB, NF=3.2 dB) → PA (G=20 dB, P1dB=18 dBm) → dipole | from slides. Pre-amp NF is irrelevant in TX — only gain counts |
| RX RF chain | dipole → LNA (G=25 dB, NF=0.7 dB) → LO mixer → BB amps (G=17 dB, NF=3.2 dB) → USRP ADC | from slides. Friis → system NF ≈ 1.5 dB (LNA dominates) (A) |
| PA operating point | 12 dBm out = 6 dB back-off from P1dB | keeps 16-QAM EVM acceptable without DPD |
| Pre-distortion | Skipped — back-off instead | per review |
| Payload | Image / GIF → JPEG + packetize + CRC | given |
| Channel coding | Conv. K=7, r=1/2, interleaver, soft Viterbi | |
| Barker-11 | Preamble: frame sync + coarse CFO | |
| Equalizer | None — LOS assumed | per review |

## 2. USRP N210 sampling facts (set by the hardware)

| Parameter | Value |
|---|---|
| Master clock | fixed **100 MHz** — host rates are integer fractions of it |
| ADC / DAC | dual AD9255 (14-bit) / AD9777 (16-bit), both at **100 MS/s** |
| Host sample rate | 100 MHz / decimation, decimation 4–512 → **195.3 kS/s … 25 MS/s** |
| GigE streaming | ≤ 25 MS/s complex 16-bit; with a 40 MHz daughterboard → **usable BW ≈ 20 MHz** (your "avoid aliasing" number) |
| Interpolation | integer, set in UHD/FPGA — the original ×8/×16 idea is unnecessary |

Consequence: work at host rate 10 MS/s (decimation 10), do pulse shaping in MATLAB, USRP interpolates ×10 to the 100 MS/s DAC.

## 3. Design point

| Parameter | Value | Notes |
|---|---|---|
| Symbol rate Rs | **200 kS/s** (A) | chosen for margin — see §6 |
| Pulse shape | RRC α=0.35, 50 samples/symbol in MATLAB at 10 MS/s host rate | BW = Rs(1+α) = **270 kHz** ≪ 20 MHz |
| USRP factors | decimation 10 (RX), interpolation ×10 (TX) | → 100 MS/s at ADC/DAC |
| Modulation | 16-QAM, Gray | |
| Payload rate | 200 kS/s × 4 bit × 1/2 = **400 kbit/s** | 100 kB JPEG ≈ 2 s; 1 MB GIF ≈ 20 s |
| Target BER | 1e-6 (A) | |
| Required SNR | **13 dB** | 11 dB Es/N0 (coded 16-QAM @ 1e-6) + 2 dB implementation loss |
| System NF | **1.5 dB** (A) | Friis on the slide's RX chain |
| Noise floor N | −174 + 10·log10(270 kHz) + 1.5 = **−118.2 dBm** | |
| TX power | PA out **+12 dBm** (6 dB below P1dB) | PA in −8 dBm → pre-amp in −25 dBm → USRP outputs −25 dBm |
| Cables | 0.5 dB each side (A) | |

## 4. Transmitter

```mermaid
flowchart LR
  IMG["Image / GIF"] --> JPG["JPEG + packetize + CRC"] --> CC["Conv K=7 r=1/2 + interleave"] --> MAP["16-QAM mapper (Gray)"] --> PRE["Append Barker-11 preamble"] --> RRC["RRC α=0.35, 50 sps, 10 MS/s host rate"] --> USRP["USRP N210: interp ×10 → 100 MS/s DAC → SBX/UBX zero-IF mod"] --> PA1["Pre-amp G=17 dB"] --> PA2["PA G=20 dB, out +12 dBm (P1dB 18, 6 dB back-off, no DPD)"] --> ANT["Dipole 2.15 dBi"]
```

## 5. Receiver

```mermaid
flowchart LR
  ANT["Dipole 2.15 dBi"] --> LNA["LNA G=25 dB, NF=0.7 dB"] --> MIX["LO mixer (direct conversion)"] --> BB["BB amps G=17 dB, NF=3.2 dB"] --> USRP["USRP N210: ADC 100 MS/s → dec ×10 → 10 MS/s to host"] --> MF["Matched filter (RRC)"] --> TR["Timing recovery (Gardner)"] --> SYNC["Barker-11: frame sync + coarse CFO"] --> CR["Fine carrier recovery (Costas)"] --> DEM["Soft demapper (LLR)"] --> DEINT["Deinterleave"] --> VIT["Viterbi"] --> DEP["Depacketize + CRC"] --> DJ["JPEG decode → image"]
```

## 6. Budget at 100 m

FSPL(100 m) = **80.0 dB @ 2.45 GHz**, 87.4 dB @ 5.6 GHz. Margin = P_rx − N − SNR_req.

### 2.45 GHz, Rs = 200 kS/s, PA at +12 dBm

| Item | Value |
|---|---|
| PA output power | +12.0 dBm |
| TX cable loss | −0.5 dB |
| TX antenna gain | +2.15 dBi |
| **EIRP** | **+13.65 dBm** |
| FSPL @ 100 m | −80.0 dB |
| RX antenna gain | +2.15 dBi |
| RX cable loss | −0.5 dB |
| **Received power** | **−64.7 dBm** |
| Noise floor (270 kHz, NF 1.5 dB) | −118.2 dBm |
| **SNR** | **+53.5 dB** |
| Required SNR | 13.0 dB |
| **Link margin** | **+40.5 dB** |

Sensitivity: −118.2 + 13 = **−105.2 dBm**. Max LOS range at 0 dB margin ≈ **10 km**.

### Margin vs symbol rate (2.45 GHz, 100 m, PA +12 dBm, dipoles)

| Rs | Noise BW | Margin |
|---|---|---|
| 10 MS/s | 13.5 MHz | 23.4 dB |
| 1 MS/s | 1.35 MHz | 33.4 dB |
| **200 kS/s** | **270 kHz** | **40.4 dB** ← chosen |
| 100 kS/s | 135 kHz | 43.4 dB (host-resample; payload only 200 kbit/s) |

### Band comparison at Rs = 200 kS/s

| Band | FSPL @ 100 m | Margin |
|---|---|---|
| **2.45 GHz** | 80.0 dB | **+40.5 dB** |
| 5.6 GHz | 87.4 dB | +33.1 dB |

### If the PA is driven to compression (+18 dBm out)

EIRP 19.65 dBm → margin **+47 dB** at Rs=200 kS/s — inside the staff's 40–50 dB window, but 16-QAM EVM degrades near P1dB; prefer the 6 dB back-off point (40.5 dB) and no DPD.

## 7. Reading the result

At 100 m with dipoles, the 40–50 dB staff target is reachable **only because the RX chain NF is ~1.5 dB and the noise bandwidth is small**: margin = EIRP + G_rx − L − FSPL − N − SNR_req, and every 10× reduction in Rs buys 10 dB. At Rs = 10 MS/s the same hardware gives only ~23 dB — so the symbol rate, not the PA, is the main margin lever. 2.45 GHz remains the right band (7.4 dB over 5.6 GHz, and 5.6 GHz forces a UBX board).

## 8. Remaining open questions

1. Which daughterboard do you actually have — SBX or UBX? (WBX cannot tune to 2.45 GHz.)
2. Confirm "Compression 18 dBm" means P1dB = 18 dBm at the PA output.
3. How do course staff define the "theoretical need" they want 40–50 dB above (BER, bandwidth, coded or not)? The margin number depends on it.
4. Image/GIF size — sets the required payload rate and thus how low Rs can go.
5. TDD schedule for the half-duplex USRP (TX/RX switching from MATLAB).

*Assumed: LOS, matched polarization, 290 K, mixer G≈−6 dB / NF≈7 dB, USRP ADC NF ≈8 dB after 42 dB external gain, TDD, dipoles 2.15 dBi.*
