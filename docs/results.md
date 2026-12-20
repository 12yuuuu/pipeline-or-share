# Detailed results

All numbers come from Quartus Prime Pro 23.2 (Agilex 7 AGFB014R24B1I1V, fastest speed grade) and Questa, as in my report. `analysis/device_projection.py` recomputes every derived column from the measured ones.

Restricted Fmax is the clock Quartus allows after both setup timing and the minimum period of hard blocks (Report Minimum Pulse Width). The device has 487,200 ALMs and 4,500 DSP blocks, so

```
copies     = min(floor(487200 / ALMs), floor(4500 / DSPs))
throughput = copies x Restricted Fmax / cycles per output
```

ALMs are "ALMs needed" minus the 27 ALMs used by the virtual I/O pins.

## Pipelined circuit, step by step

| Version | Change | Setup Fmax (MHz) | Restricted Fmax (MHz) | ALMs | DSPs | Copies | G outputs/s |
|---|---|---:|---:|---:|---:|---:|---:|
| p0 | given baseline circuit | 64.46 | 64.46 | 49 | 6 | 750 | 48.3 |
| p1 | register after every multiply-add | 237.93 | 237.93 | 68 | 6 | 750 | 178.4 |
| p2 | multiply and add in separate stages | 329.92 | 329.92 | 81 | 6 | 750 | 247.4 |
| p3 | each 32x16 multiply split into two registered 16x16 parts | 700.28 | 494.56 | 127 | 4 | 1125 | 556.4 |
| p4 | one 27x27-mode DSP per multiply (Mult4: 27 bits in DSP, 2 bits in ALMs); no reset on data registers | 943.40 | 510.73 | 97 | 4 | 1125 | 574.6 |
| p5 | Mult1 moved from a DSP block to ALMs | 808.41 | 510.73 | 267 | 3 | 1500 | 766.1 |
| p6 | register between the Mult4 products and their ALM adder | 723.59 | 723.59 | 273 | 3 | 1500 | 1085.4 |
| p7 | second register after the Mult1 ALM product | 793.02 | 793.02 | 283 | 3 | 1500 | 1189.5 |
| **p8** | **third register after the Mult1 ALM product (final)** | **867.30** | **853.97** | **312** | **3** | **1500** | **1281.0** |
| p9 | third register after the Mult3 DSP product (not kept) | 1001.00 | 853.97 | 317 | 3 | 1500 | 1281.0 |

From p3 to p5 the clock was set by the DSP minimum period (2.022 ns, then 1.958 ns). The register added in p6 brought the Mult4 block down to 1.171 ns, the same as the other two DSP blocks, so from p6 on the cap is 853.97 MHz. p9 shows that more registers no longer help.

![Clock limits of p5 to p9](figures/clock_limits_p5_p9.png)

*Clock limits of p5–p9. Restricted Fmax is the lower of setup Fmax and the DSP cap (dashed).*

## Shared-hardware circuit, step by step

| Version | Change | Restricted Fmax (MHz) | ALMs | DSPs | Cycles / output | Copies | G outputs/s |
|---|---|---:|---:|---:|---:|---:|---:|
| s1 | 7-state FSM with a DONE state; one 32x16 multiplier in 2 DSPs | 220.51 | 36 | 2 | 6 | 2250 | 82.7 |
| s2 | no multiplier input mux; the accumulator starts at A5 << 11 | 227.69 | 51 | 2 | 6 | 2250 | 85.4 |
| s3 | store the result and take the next input on the same edge | 226.55 | 53 | 2 | 5 | 2250 | 101.9 |
| s4 | 27x16 DSP product + 2x16 ALM product, 6-cycle schedule | 273.75 | 75 | 1 | 6 | 4500 | 205.3 |
| **s5** | **5-cycle schedule + one-DSP multiplier (final)** | **275.18** | **78** | **1** | **5** | **4500** | **247.7** |

The clock of the shared circuit is set by the Horner feedback loop: DSP multiply 2.327 ns, ALM adder for the two partial products 0.432 ns, coefficient adder 0.472 ns, load logic 0.177 ns and routing 0.193 ns, 3.601 ns in total. A register inside this loop would add a cycle to every Horner step.

## Final comparison

| | Baseline | Pipelined (p8) | Shared hardware (s5) |
|---|---|---|---|
| Resources per copy | 49 ALMs, 6 DSPs | 312 ALMs, 3 DSPs | 78 ALMs, 1 DSP |
| Restricted Fmax | 64.46 MHz | 853.97 MHz | 275.18 MHz |
| Critical path | 4 multipliers in a row | DSP minimum period (1.171 ns) | Horner feedback loop |
| Cycles per output | 1 | 1 | 5 |
| Copies per device | 750 | 1500 | 4500 |
| Device throughput | 48.3 G outputs/s | **1281.0 G outputs/s** | 247.7 G outputs/s |
| Dynamic power, 1 copy at 42 MHz | 17 mW | 29 mW | 18 mW |
| Full-device power | 8.27 W | 387.73 W | 96.11 W |
| Throughput per watt | **5.85 G outputs/J** | 3.30 G outputs/J | 2.58 G outputs/J |

Throughput ratios split into three factors:

| Comparison | Copies | Fmax | 1 / cycles | Throughput |
|---|---:|---:|---:|---:|
| Pipelined vs. baseline | x2.00 | x13.25 | x1 | x26.5 |
| Shared vs. baseline | x6.00 | x4.27 | x0.2 | x5.12 |
| Pipelined vs. shared | x0.33 | x3.10 | x5 | x5.17 |

## Power method

Each design was compiled with 1 and 10 copies (the N-copy project shared on the course forum) and analyzed with the default toggle rate at 42 MHz. The slope between the two compiles gives the extra dynamic power `b` and DSP static power `s` of one more copy:

```
P_full = (P_total(1) - P_dyn(1))                 fixed power, counted once
       + (P_dyn(1) + b (c - 1)) x F / 42 MHz      dynamic power, scaled to the clock
       + s (c - 1)                                 static power of the extra DSP blocks
```

| | P_total(1) | P_dyn(1) | P_dyn(10) | S(1) | S(10) |
|---|---:|---:|---:|---:|---:|
| Baseline | 4.308 W | 17 mW | 46 mW | 45 mW | 48 mW |
| Pipelined | 4.327 W | 29 mW | 142 mW | 45 mW | 46 mW |
| Shared | 4.308 W | 18 mW | 46 mW | 45 mW | 45 mW |

Energy per output splits into a dynamic part and a static part:

| Circuit | Dynamic (pJ / output) | Static and other (pJ / output) | Total |
|---|---:|---:|---:|
| Baseline | 76.7 | 93.9 | 171.1 |
| Pipelined | 298.9 | 3.5 | 302.7 |
| Shared | 370.4 | 17.3 | 388.1 |

Scaling the clock power too, or scaling one copy's power by the copy count, changes the watts but not the ranking (baseline > pipelined > shared).

## Error budget

From `analysis/error_model.py` (all 65,536 inputs):

| Component | Max abs. error | Mean abs. error | x at max |
|---|---:|---:|---:|
| S1 Taylor truncation (5th order) | 11.7302 | 1.5106 | 3.99994 |
| S2 coefficient quantization (Q2.14) | 0.046351 | 0.008290 | 3.99994 |
| S3 truncation after each multiply | 2.48e-6 | 3.57e-7 | 3.99536 |
| hardware vs. e^x | 11.7766 (21.6 %) | 1.5188 | 3.99994 |
| hardware vs. testbench reference | 0.044006 | 0.007945 | 3.99994 |

The testbench compares against a 5th-order polynomial with decimal coefficients, so it only sees S2 and S3.
