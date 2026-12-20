#!/usr/bin/env python3
"""Full-device throughput and power of every compiled version.

Inputs are the numbers read from the Quartus reports (Fitter Resource Usage
Summary, Fmax Summary, Power Analyzer); see docs/results.md for where each
one comes from. Device: Agilex 7 AGFB014R24B1I1V (487,200 ALMs, 4,500 DSP blocks).

  copies     = min(floor(487200 / ALMs), floor(4500 / DSPs))
  throughput = copies * Restricted Fmax / cycles per output

Usage:  python3 analysis/device_projection.py [--plot docs/figures/versions.png]
"""
import argparse

ALMS, DSPS = 487_200, 4_500

# name, change, setup Fmax, restricted Fmax (MHz), ALMs, DSPs, cycles per output
VERSIONS = [
    ("p0", "given baseline circuit", 64.46, 64.46, 49, 6, 1),
    ("p1", "register after every multiply-add", 237.93, 237.93, 68, 6, 1),
    ("p2", "multiply and add in separate stages", 329.92, 329.92, 81, 6, 1),
    ("p3", "32x16 multiplies split into registered 16x16 parts", 700.28, 494.56, 127, 4, 1),
    ("p4", "one 27x27-mode DSP per multiply; no reset on data", 943.40, 510.73, 97, 4, 1),
    ("p5", "Mult1 moved from a DSP block to ALMs", 808.41, 510.73, 267, 3, 1),
    ("p6", "register between Mult4 products and their adder", 723.59, 723.59, 273, 3, 1),
    ("p7", "second register after the Mult1 ALM product", 793.02, 793.02, 283, 3, 1),
    ("p8", "third register after the Mult1 ALM product (final)", 867.30, 853.97, 312, 3, 1),
    ("p9", "third register after Mult3 (not kept)", 1001.00, 853.97, 317, 3, 1),
    ("s1", "7-state FSM, one 32x16 multiplier in 2 DSPs", 220.51, 220.51, 36, 2, 6),
    ("s2", "no multiplier input mux; accumulator starts at A5", 227.69, 227.69, 51, 2, 6),
    ("s3", "store result and take next input on one edge", 226.55, 226.55, 53, 2, 5),
    ("s4", "27x16 DSP + 2x16 ALM multiplier, 6 cycles", 273.75, 273.75, 75, 1, 6),
    ("s5", "5-cycle schedule + one-DSP multiplier (final)", 275.18, 275.18, 78, 1, 5),
]

# Power from the 1-copy and 10-copy compiles at 42 MHz (W):
# P_total(1), P_dyn(1), P_dyn(10) (logic + DSP), S(1), S(10) (DSP static)
POWER = {
    "p0": (4.308, 0.017, 0.046, 0.045, 0.048),
    "p8": (4.327, 0.029, 0.142, 0.045, 0.046),
    "s5": (4.308, 0.018, 0.046, 0.045, 0.045),
}


def copies(alm, dsp):
    return min(ALMS // alm, DSPS // dsp if dsp else 10**9)


def device_power(name, c, f_mhz):
    p_tot1, pd1, pd10, s1, s10 = POWER[name]
    b = (pd10 - pd1) / 9          # extra dynamic power per copy at 42 MHz
    s = (s10 - s1) / 9            # extra DSP static power per copy
    return (p_tot1 - pd1) + (pd1 + b * (c - 1)) * f_mhz / 42 + s * (c - 1)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--plot")
    args = ap.parse_args()
    rows = []
    print(f"{'ver':<4}{'Fmax':>9}{'ALMs':>6}{'DSPs':>5}{'cyc':>4}{'copies':>8}{'G out/s':>10}   change")
    for v, change, fs, fr, alm, dsp, n in VERSIONS:
        c = copies(alm, dsp)
        thr = c * fr / n / 1000
        rows.append((v, thr))
        print(f"{v:<4}{fr:>9.2f}{alm:>6}{dsp:>5}{n:>4}{c:>8}{thr:>10.1f}   {change}")
    print("\nThree final designs (Table 4 of the report):")
    for v, label in (("p0", "baseline"), ("p8", "pipelined"), ("s5", "shared")):
        _, _, _, fr, alm, dsp, n = next(r for r in VERSIONS if r[0] == v)
        c = copies(alm, dsp)
        thr = c * fr / n / 1000
        p = device_power(v, c, fr)
        print(f"  {label:<10} {thr:8.1f} G out/s   {p:7.2f} W   {thr / p:5.2f} G out/J")

    if args.plot:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
        plt.rcParams.update({"font.size": 10, "axes.edgecolor": "#666666", "xtick.color": "#666666",
                             "ytick.color": "#666666", "axes.labelcolor": "#191919"})
        names = [r[0] for r in rows]
        vals = [r[1] for r in rows]
        col = ["#9c9c9c" if v == "p0" else ("#257de0" if v.startswith("p") else "#f47230") for v in names]
        fig, ax = plt.subplots(figsize=(8.0, 3.4), dpi=200)
        x = list(range(len(names)))
        x = [i if i < 10 else i + 0.8 for i in x]
        ax.bar(x, vals, width=0.72, color=col, zorder=3)
        for xi, v, n in zip(x, vals, names):
            if n in ("p0", "p3", "p5", "p6", "p8", "s1", "s5"):
                ax.text(xi, v + 25, f"{v:,.0f}", ha="center", va="bottom", fontsize=8.5, color="#191919")
        ax.set_xticks(x)
        ax.set_xticklabels(names)
        ax.set_ylabel("device throughput (G outputs/s)")
        ax.set_ylim(0, 1450)
        ax.grid(axis="y", color="#e6e6e6", lw=0.8, zorder=0)
        for s in ("top", "right"):
            ax.spines[s].set_visible(False)
        from matplotlib.patches import Patch
        ax.legend(handles=[Patch(color="#9c9c9c", label="given baseline"),
                           Patch(color="#257de0", label="pipelined (1 output / cycle)"),
                           Patch(color="#f47230", label="shared hardware (5-6 cycles / output)")],
                  loc="upper left", frameon=False, fontsize=9, labelcolor="#191919")
        fig.tight_layout()
        fig.savefig(args.plot, facecolor="white")
        print("wrote", args.plot)


if __name__ == "__main__":
    main()
