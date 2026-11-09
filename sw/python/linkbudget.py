"""
Link budget calculator for the 2.4 / 5.6 GHz USRP N210 course project.

Tweak the CONFIG dict below and re-run, or override single parameters
on the command line, e.g.:

    uv run linkbudget.py
    uv run linkbudget.py --distance-m 100 --rs-khz 200
    uv run linkbudget.py --band-ghz 5.6 --rs-khz 10000 --pa-out-dbm 18
    uv run linkbudget.py --ber 1e-3 --no-figures

Prints the budget tables and writes matplotlib figures to ./figures/.
"""

import argparse
import math
from pathlib import Path

import matplotlib
import matplotlib.pyplot as plt
import numpy as np
from scipy.optimize import brentq
from scipy.special import erfc

matplotlib.use("Agg")

BOLTZMANN = 1.380649e-23  # J/K
C0 = 299792458.0  # m/s

# ------------------- CONFIG: tweak these -------------------
CONFIG = dict(
    band_ghz=2.45,  # carrier frequency (2.45 or 5.6)
    distance_m=100.0,  # link range
    rs_hz=200e3,  # symbol rate
    rolloff=0.35,  # RRC alpha
    tx_pa_out_dbm=12.0,  # PA output power (P1dB = 18 dBm -> 6 dB back-off)
    pa_p1db_dbm=18.0,  # PA compression point
    tx_cable_db=0.5,  # TX cable/connector loss
    tx_ant_dbi=2.15,  # TX antenna (half-wave dipole)
    rx_cable_db=0.5,  # RX cable/connector loss
    rx_ant_dbi=2.15,  # RX antenna (half-wave dipole)
    rx_nf_db=1.5,  # system NF: Friis of LNA G=25/NF=0.7 -> mixer -> BB amps
    temp_k=290.0,  # noise temperature
    # required SNR is derived from these (set snr_req_db to override manually):
    snr_req_db=None,  # manual override in dB, or None = derive from below
    m_qam=16,  # modulation order (16-QAM)
    code_rate=0.5,  # channel code rate (K=7 r=1/2 conv)
    coding_gain_db=6.5,  # soft-decision Viterbi gain at target BER
    impl_loss_db=2.0,  # implementation loss
    target_ber=1e-6,  # target BER
)
# -------------------------------------------------------------

STAFF_TARGET_DB = (40.0, 50.0)  # course-staff recommended margin window
FIG_DIR = Path(__file__).parent / "figures"


def db(x):
    return 10.0 * math.log10(x)


def qfunc(x):
    return 0.5 * erfc(x / math.sqrt(2.0))


def required_esn0_uncoded_db(m, ber):
    """Square M-QAM: BER ~= (4/log2 M)(1-1/sqrt M) Q(sqrt(3 Es/N0/(M-1)))."""
    k = math.log2(m)

    def ber_of(esn0_lin):
        return (
            (4.0 / k)
            * (1.0 - 1.0 / math.sqrt(m))
            * qfunc(math.sqrt(3.0 * esn0_lin / (m - 1)))
        )

    esn0_lin = brentq(lambda x: ber_of(x) - ber, 1e-3, 1e6, xtol=1e-12)
    return db(esn0_lin)


def required_snr_db(c):
    """Required Es/N0 (dB) at the target BER, after coding and impl. loss."""
    if c["snr_req_db"] is not None:
        return c["snr_req_db"]
    esn0_unc = required_esn0_uncoded_db(c["m_qam"], c["target_ber"])
    ebn0_unc = esn0_unc - db(math.log2(c["m_qam"]))
    ebn0_req = ebn0_unc - c["coding_gain_db"]
    esn0_req = ebn0_req + db(math.log2(c["m_qam"]) * c["code_rate"])
    return esn0_req + c["impl_loss_db"]


def fspl_db(f_ghz, d_m):
    """Free-space path loss in dB."""
    lam = C0 / (f_ghz * 1e9)
    return 20.0 * math.log10(4.0 * math.pi * d_m / lam)


def noise_floor_dbm(bw_hz, nf_db, temp_k):
    return db(BOLTZMANN * temp_k) + 30.0 + db(bw_hz) + nf_db  # dBm


def link_budget(c):
    """Return the full budget line items for config dict c."""
    bw = c["rs_hz"] * (1.0 + c["rolloff"])
    eirp = c["tx_pa_out_dbm"] - c["tx_cable_db"] + c["tx_ant_dbi"]
    f = fspl_db(c["band_ghz"], c["distance_m"])
    prx = eirp - f + c["rx_ant_dbi"] - c["rx_cable_db"]
    n = noise_floor_dbm(bw, c["rx_nf_db"], c["temp_k"])
    snr = prx - n
    req = required_snr_db(c)
    return dict(
        bw_hz=bw,
        eirp_dbm=eirp,
        fspl_db=f,
        prx_dbm=prx,
        noise_dbm=n,
        snr_db=snr,
        snr_req_db=req,
        margin_db=snr - req,
        sensitivity_dbm=n + req,
    )


def max_range_m(c):
    """LOS distance at which margin hits 0 dB."""
    b = link_budget(c)
    fspl_max = (
        b["eirp_dbm"]
        + c["rx_ant_dbi"]
        - c["rx_cable_db"]
        - b["noise_dbm"]
        - b["snr_req_db"]
    )
    lam = C0 / (c["band_ghz"] * 1e9)
    return lam / (4.0 * math.pi) * 10.0 ** (fspl_max / 20.0)


def margin_at(c, **overrides):
    return link_budget(dict(c, **overrides))["margin_db"]


# ---------------- console report ----------------


def bar(value, vmin, vmax, width=40):
    frac = 0.0 if vmax == vmin else (value - vmin) / (vmax - vmin)
    frac = min(1.0, max(0.0, frac))
    return "#" * int(round(frac * width))


def print_budget(c, b):
    print("=== Link budget at the design point ===")
    rows = [
        ("PA output power", f"{c['tx_pa_out_dbm']:+.2f} dBm"),
        ("TX cable loss", f"{-c['tx_cable_db']:+.2f} dB"),
        ("TX antenna gain", f"{c['tx_ant_dbi']:+.2f} dBi"),
        ("EIRP", f"{b['eirp_dbm']:+.2f} dBm"),
        (
            "FSPL @ {:.0f} m, {:.2f} GHz".format(c["distance_m"], c["band_ghz"]),
            f"{-b['fspl_db']:+.2f} dB",
        ),
        ("RX antenna gain", f"{c['rx_ant_dbi']:+.2f} dBi"),
        ("RX cable loss", f"{-c['rx_cable_db']:+.2f} dB"),
        ("Received power", f"{b['prx_dbm']:+.2f} dBm"),
        (
            "Noise floor ({:.0f} Hz BW, NF {:.1f} dB)".format(
                b["bw_hz"], c["rx_nf_db"]
            ),
            f"{b['noise_dbm']:+.2f} dBm",
        ),
        ("SNR", f"{b['snr_db']:+.2f} dB"),
        (
            "Required SNR ({}-QAM, BER {:.0e}, r={:.2f})".format(
                c["m_qam"], c["target_ber"], c["code_rate"]
            ),
            f"{b['snr_req_db']:+.2f} dB",
        ),
        ("LINK MARGIN", f"{b['margin_db']:+.2f} dB"),
        ("Sensitivity", f"{b['sensitivity_dbm']:+.2f} dBm"),
        ("Max LOS range @ 0 dB margin", f"{max_range_m(c) / 1000.0:.2f} km"),
    ]
    for name, val in rows:
        print(f"  {name:<46} {val:>12}")
    lo, hi = STAFF_TARGET_DB
    m = b["margin_db"]
    if lo <= m <= hi:
        verdict = f"inside the staff {lo:.0f}-{hi:.0f} dB window"
    elif m < lo:
        verdict = f"{lo - m:.1f} dB SHORT of the staff {lo:.0f}-{hi:.0f} dB window"
    else:
        verdict = f"{m - hi:.1f} dB above the staff window"
    print(f"\n  Margin verdict: {m:+.1f} dB -> {verdict}")


def print_sweeps(c):
    print("\n=== Margin vs distance (other params fixed) ===")
    for d in [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000, 10000]:
        m = margin_at(c, distance_m=float(d))
        mark = " <-- design point" if d == c["distance_m"] else ""
        print(f"  {d:>6} m   {m:+7.1f} dB  {bar(m, -10, 70)}{mark}")

    print("\n=== Margin vs symbol rate (other params fixed) ===")
    for r in [10e6, 5e6, 1e6, 500e3, 200e3, 100e3, 50e3, 10e3]:
        m = margin_at(c, rs_hz=r)
        mark = " <-- design point" if r == c["rs_hz"] else ""
        print(f"  Rs={r / 1e3:>8.0f} kS/s  {m:+7.1f} dB  {bar(m, -10, 70)}{mark}")

    print("\n=== Margin vs band (Rs fixed) ===")
    for band in (2.45, 5.6):
        m = margin_at(c, band_ghz=band)
        print(f"  {band:>5} GHz   {m:+7.1f} dB  {bar(m, -10, 70)}")


# ---------------- figures ----------------


def fig_waterfall(c, b, path):
    steps = [
        ("PA out", c["tx_pa_out_dbm"], "abs"),
        ("TX cable", -c["tx_cable_db"], "delta"),
        ("TX ant", c["tx_ant_dbi"], "delta"),
        ("FSPL", -b["fspl_db"], "delta"),
        ("RX ant", c["rx_ant_dbi"], "delta"),
        ("RX cable", -c["rx_cable_db"], "delta"),
        ("P_rx", b["prx_dbm"], "abs"),
    ]
    fig, ax = plt.subplots(figsize=(9, 5))
    run = 0.0
    for i, (label, val, kind) in enumerate(steps):
        if kind == "abs":
            ax.bar(i, val, bottom=0, color="#4C72B0")
            run = val
        else:
            ax.bar(i, val, bottom=run, color="#55A868" if val >= 0 else "#C44E52")
            run += val
        ax.text(i, run + 1.5, f"{val:+.1f}", ha="center", fontsize=9)
    # reference bars: noise floor, required SNR, margin
    refs = [
        ("Noise floor", b["noise_dbm"], "#8172B3"),
        ("Req SNR", -b["snr_req_db"], "#937860"),
        ("Margin", b["margin_db"], "#DA8BC3"),
    ]
    for j, (label, val, color) in enumerate(refs):
        i = len(steps) + j
        ax.bar(i, val, bottom=0, color=color)
        ax.text(
            i,
            val + 1.5 if val >= 0 else val - 4,
            f"{val:+.1f}",
            ha="center",
            fontsize=9,
        )
    labels = [s[0] for s in steps] + [r[0] for r in refs]
    ax.set_xticks(range(len(labels)))
    ax.set_xticklabels(labels, rotation=20, ha="right")
    ax.axhline(0, color="k", lw=0.8)
    ax.set_ylabel("dB (dBm for absolute bars)")
    ax.set_title(
        f"Link budget waterfall — {c['band_ghz']} GHz, {c['distance_m']:.0f} m, "
        f"Rs={c['rs_hz'] / 1e3:.0f} kS/s (margin {b['margin_db']:+.1f} dB)"
    )
    fig.tight_layout()
    fig.savefig(path, dpi=150)
    plt.close(fig)


def fig_sweeps(c, path):
    lo, hi = STAFF_TARGET_DB
    fig, axs = plt.subplots(2, 2, figsize=(12, 9))

    # (a) margin vs distance, both bands
    ax = axs[0, 0]
    d = np.logspace(0, 4, 200)
    for band, color in ((2.45, "#4C72B0"), (5.6, "#C44E52")):
        m = [margin_at(c, band_ghz=band, distance_m=float(x)) for x in d]
        ax.plot(d, m, label=f"{band} GHz", color=color)
    ax.axhspan(
        lo, hi, color="green", alpha=0.15, label=f"staff target {lo:.0f}-{hi:.0f} dB"
    )
    ax.plot(c["distance_m"], margin_at(c), "k*", ms=14, label="design point")
    ax.set_xscale("log")
    ax.set_xlabel("distance (m)")
    ax.set_ylabel("margin (dB)")
    ax.set_title("Margin vs distance")
    ax.legend(fontsize=8)
    ax.grid(True, which="both", alpha=0.3)

    # (b) margin vs symbol rate
    ax = axs[0, 1]
    rs = np.logspace(4, 7, 200)
    m = [margin_at(c, rs_hz=float(x)) for x in rs]
    ax.plot(rs / 1e3, m, color="#4C72B0")
    ax.axhspan(lo, hi, color="green", alpha=0.15)
    ax.plot(c["rs_hz"] / 1e3, margin_at(c), "k*", ms=14)
    ax.set_xscale("log")
    ax.set_xlabel("symbol rate (kS/s)")
    ax.set_ylabel("margin (dB)")
    ax.set_title("Margin vs symbol rate (10 dB per 10x BW)")
    ax.grid(True, which="both", alpha=0.3)

    # (c) margin vs PA output power
    ax = axs[1, 0]
    p = np.linspace(0, 20, 100)
    m = [margin_at(c, tx_pa_out_dbm=float(x)) for x in p]
    ax.plot(p, m, color="#4C72B0")
    ax.axvline(
        c["pa_p1db_dbm"], color="r", ls="--", label=f"P1dB = {c['pa_p1db_dbm']:.0f} dBm"
    )
    ax.axhspan(lo, hi, color="green", alpha=0.15)
    ax.plot(c["tx_pa_out_dbm"], margin_at(c), "k*", ms=14, label="design point")
    ax.set_xlabel("PA output power (dBm)")
    ax.set_ylabel("margin (dB)")
    ax.set_title("Margin vs PA drive (back-off trades linearity)")
    ax.legend(fontsize=8)
    ax.grid(True, alpha=0.3)

    # (d) margin vs band, bar
    ax = axs[1, 1]
    bands = [2.45, 5.6]
    m = [margin_at(c, band_ghz=b) for b in bands]
    ax.bar([str(b) for b in bands], m, color=["#4C72B0", "#C44E52"])
    ax.axhspan(lo, hi, color="green", alpha=0.15)
    for i, v in enumerate(m):
        ax.text(i, v + 0.5, f"{v:+.1f}", ha="center", fontsize=10)
    ax.set_xlabel("band (GHz)")
    ax.set_ylabel("margin (dB)")
    ax.set_title("Margin vs band at design Rs")
    ax.grid(True, axis="y", alpha=0.3)

    fig.suptitle(
        f"Link margin sweeps — design point: {c['band_ghz']} GHz, "
        f"{c['distance_m']:.0f} m, Rs={c['rs_hz'] / 1e3:.0f} kS/s, "
        f"PA {c['tx_pa_out_dbm']:+.0f} dBm -> margin {margin_at(c):+.1f} dB"
    )
    fig.tight_layout(rect=(0, 0, 1, 0.96))
    fig.savefig(path, dpi=150)
    plt.close(fig)


def make_figures(c, b, fig_dir):
    fig_dir.mkdir(parents=True, exist_ok=True)
    paths = [fig_dir / "budget_waterfall.png", fig_dir / "margin_sweeps.png"]
    fig_waterfall(c, b, paths[0])
    fig_sweeps(c, paths[1])
    for p in paths:
        print(f"  figure written: {p}")


# ---------------- CLI ----------------


def parse_args():
    p = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    p.add_argument("--band-ghz", type=float, help="carrier, e.g. 2.45 or 5.6")
    p.add_argument("--distance-m", type=float, help="range in meters")
    p.add_argument("--rs-khz", type=float, help="symbol rate in kS/s")
    p.add_argument("--pa-out-dbm", type=float, help="PA output power in dBm (P1dB=18)")
    p.add_argument("--rx-nf-db", type=float, help="system noise figure in dB")
    p.add_argument("--snr-req-db", type=float, help="override required SNR in dB")
    p.add_argument("--tx-ant-dbi", type=float, help="TX antenna gain in dBi")
    p.add_argument("--rx-ant-dbi", type=float, help="RX antenna gain in dBi")
    p.add_argument("--ber", type=float, help="target BER (drives required SNR)")
    p.add_argument("--m-qam", type=int, help="modulation order")
    p.add_argument("--fig-dir", type=Path, help="where to write figures")
    p.add_argument("--no-figures", action="store_true", help="skip matplotlib output")
    args = p.parse_args()
    c = dict(CONFIG)
    if args.band_ghz is not None:
        c["band_ghz"] = args.band_ghz
    if args.distance_m is not None:
        c["distance_m"] = args.distance_m
    if args.rs_khz is not None:
        c["rs_hz"] = args.rs_khz * 1e3
    if args.pa_out_dbm is not None:
        c["tx_pa_out_dbm"] = args.pa_out_dbm
    if args.rx_nf_db is not None:
        c["rx_nf_db"] = args.rx_nf_db
    if args.snr_req_db is not None:
        c["snr_req_db"] = args.snr_req_db
    if args.tx_ant_dbi is not None:
        c["tx_ant_dbi"] = args.tx_ant_dbi
    if args.rx_ant_dbi is not None:
        c["rx_ant_dbi"] = args.rx_ant_dbi
    if args.ber is not None:
        c["target_ber"] = args.ber
    if args.m_qam is not None:
        c["m_qam"] = args.m_qam
    fig_dir = args.fig_dir or FIG_DIR
    return c, fig_dir, args.no_figures


def linkeval():
    c, fig_dir, no_figures = parse_args()
    print("=== Parameters ===")
    print(
        f"  band {c['band_ghz']} GHz | distance {c['distance_m']:.0f} m | Rs {
            c['rs_hz'] / 1e3:.0f} kS/s "
        f"| PA out {c['tx_pa_out_dbm']:+.1f} dBm | NF {c['rx_nf_db']:.1f} dB | req SNR "
        f"{required_snr_db(c):.1f} dB (auto) | ants {c['tx_ant_dbi']:.2f}/{
            c['rx_ant_dbi']:.2f} dBi"
    )
    b = link_budget(c)
    print_budget(c, b)
    print_sweeps(c)
    if not no_figures:
        print("\n=== Figures ===")
        make_figures(c, b, fig_dir)


if __name__ == "__main__":
    linkeval()
