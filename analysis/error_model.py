#!/usr/bin/env python3
"""Bit-accurate model of the e^x datapath and its error budget.

The model follows the RTL exactly: x and the coefficients are Q2.14,
every intermediate value and y are Q7.25 (32 bits), and every product is
truncated (>> 3 after Mult0, >> 14 after Mult1..Mult4). Both circuits
(pipelined and shared hardware) do the same five truncations, so one
model covers both.

It splits the error over all 65,536 inputs into three parts:
  S1 = e^x - T5(x)          Taylor truncation (5th order)
  S2 = T5(x) - T5_hat(x)    coefficients stored in Q2.14
  S3 = T5_hat(x) - y_hw     truncation after each multiply

Usage:  python3 analysis/error_model.py [--plot docs/figures/error_budget.png]
"""
import argparse
import math

# Coefficients as stored in the RTL (Q2.14), a0..a5
A = [16384, 16384, 8192, 0b00_00101010101010, 0b00_00001010101010, 0b00_00000010001000]
Q_IN = 1 << 14   # Q2.14
Q_OUT = 1 << 25  # Q7.25
MASK32 = (1 << 32) - 1


def hw(X):
    """Integer model of the datapath for one 16-bit input X. Returns the 32-bit y."""
    h = ((A[5] * X) >> 3) & MASK32            # Mult0: Q4.28 -> Q7.25
    h = (h + (A[4] << 11)) & MASK32           # Addr0: align Q2.14 to Q7.25
    for a in (A[3], A[2], A[1], A[0]):        # Mult1..Mult4, Addr1..Addr4
        h = ((h * X) >> 14) & MASK32          # Q7.25 x Q2.14 -> Q9.39 -> Q7.25
        h = (h + (a << 11)) & MASK32
    return h


def poly(x, coefs):
    y = 0.0
    for c in reversed(coefs):
        y = y * x + c
    return y


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--plot", help="write a PNG of the three error parts")
    args = ap.parse_args()

    exact = [1 / math.factorial(k) for k in range(6)]
    quant = [a / Q_IN for a in A]
    tb_ref = [1, 1, 0.5, 0.16667, 0.04167, 0.00833]  # reference used by the testbench

    xs, s1, s2, s3, tot, tb = [], [], [], [], [], []
    for X in range(1 << 16):
        x = X / Q_IN
        y = hw(X) / Q_OUT
        t5, t5q = poly(x, exact), poly(x, quant)
        xs.append(x)
        s1.append(math.exp(x) - t5)
        s2.append(t5 - t5q)
        s3.append(t5q - y)
        tot.append(math.exp(x) - y)
        tb.append(abs(poly(x, tb_ref) - y))

    def row(name, v):
        a = [abs(e) for e in v]
        i = max(range(len(a)), key=a.__getitem__)
        print(f"{name:<36} max {a[i]:.6g}  mean {sum(a) / len(a):.6g}  at x = {xs[i]:.5f}")

    print("Error over all 65,536 inputs (output units):")
    row("S1 Taylor truncation", s1)
    row("S2 coefficient quantization", s2)
    row("S3 truncation after each multiply", s3)
    row("hardware vs e^x (S1+S2+S3)", tot)
    row("hardware vs testbench reference", tb)
    print(f"largest output (X = 65535): y = {hw(65535)} = {hw(65535) / Q_OUT:.6f}")
    # Future work: range reduction e^x = e^n * e^f, n = floor(x), f in [0, 1)
    rr = math.exp(3) * (math.e - poly(1.0, exact))
    print(f"with range reduction (n <= 3, f < 1) the Taylor error would be at most {rr:.4f}")

    if args.plot:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
        plt.rcParams.update({"font.size": 10, "axes.edgecolor": "#666666", "axes.labelcolor": "#191919",
                             "xtick.color": "#666666", "ytick.color": "#666666"})
        fig, ax = plt.subplots(figsize=(7.2, 3.6), dpi=200)
        step = 32
        ax.semilogy(xs[::step], [abs(e) + 1e-12 for e in s1[::step]], color="#257de0", lw=2)
        ax.semilogy(xs[::step], [abs(e) + 1e-12 for e in s2[::step]], color="#f47230", lw=2)
        # S3 is noisy: plot the largest value in each group of 256 inputs
        g = 256
        xg = [xs[i] for i in range(0, len(xs), g)]
        s3g = [max(abs(e) for e in s3[i:i + g]) + 1e-12 for i in range(0, len(xs), g)]
        ax.semilogy(xg, s3g, color="#00b894", lw=2)
        ax.axhline(0.045, color="#666666", ls="--", lw=1)
        ax.text(0.05, 0.06, "testbench tolerance 0.045", color="#666666", fontsize=9)
        ax.text(3.98, abs(s1[-1]) * 0.35, "S1 Taylor truncation", color="#191919", ha="right", va="top", fontsize=9)
        ax.text(3.98, abs(s2[-1]) * 0.35, "S2 coefficient quantization", color="#191919", ha="right", va="top", fontsize=9)
        ax.text(3.98, 6e-6, "S3 truncation after each multiply", color="#191919", ha="right", va="bottom", fontsize=9)
        ax.set_xlim(0, 4)
        ax.set_ylim(1e-10, 50)
        ax.set_xlabel("input x")
        ax.set_ylabel("absolute error")
        ax.grid(True, which="major", color="#e6e6e6", lw=0.8)
        for s in ("top", "right"):
            ax.spines[s].set_visible(False)
        fig.tight_layout()
        fig.savefig(args.plot, facecolor="white")
        print("wrote", args.plot)


if __name__ == "__main__":
    main()
