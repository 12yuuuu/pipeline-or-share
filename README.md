# Pipeline or Share? Chip-Level Throughput of a Fixed-Point e^x Unit on Agilex 7

![SystemVerilog](https://img.shields.io/badge/SystemVerilog-RTL-1f6feb)
![Quartus Prime Pro 23.2](https://img.shields.io/badge/Quartus%20Prime%20Pro-23.2-0071c5)
![Questa](https://img.shields.io/badge/Questa-simulation-5c2d91)
![Agilex 7](https://img.shields.io/badge/FPGA-Agilex%207-0071c5)
![Python](https://img.shields.io/badge/Python-analysis-3776ab)
![Result](https://img.shields.io/badge/device%20throughput-26.5x%20baseline-2ea44f)

An FPGA's throughput depends on how many copies of a circuit fit on the chip and how fast each one runs, so the best single module can be the wrong choice for the whole chip. I built a pipelined and a shared-hardware version of a fixed-point e^x circuit on Agilex 7, raised the pipeline from 64 to 854 MHz (the DSP block limit) and halved its DSP blocks per copy. The pipeline reaches 26.5× the baseline throughput per chip, the one-multiplier design only 5.1× despite 6× more copies, and the slow baseline still does the most work per joule.

![Device throughput of every compiled version](docs/figures/versions.png)

*Fig. 1. Full-device throughput of all 15 compiled versions. p0 is the given circuit, p8 and s5 are my final designs.*

## 1. Problem and research questions

The circuit computes the 5th-order Taylor polynomial of e^x in Horner form, y = ((((a5·x + a4)x + a3)x + a2)x + a1)x + a0, with x in Q2.14 and y in Q7.25. The given baseline is a chain of five multipliers and five adders with no registers between them. It runs at 64.46 MHz and uses 6 DSP blocks.

I built two new circuits with the same arithmetic (same shifts and truncations, so the same outputs): a pipelined circuit that takes a new input every cycle, and a shared-hardware circuit that reuses one multiplier and one adder for all five steps.

| | Research question | Short answer |
|---|---|---|
| RQ1 | How far can pipelining raise the clock, and what stops it? | 64.46 → **853.97 MHz** (13.25×). The last limit is the minimum clock period of the DSP blocks (1.171 ns), not a logic path. |
| RQ2 | Which gives more throughput per chip: a deep pipeline or one shared multiplier? | The pipeline: **1281.0 vs. 247.7 G outputs/s**. All designs run out of DSP blocks first, and the pipeline gets 5× more outputs from each one. |
| RQ3 | When does moving a multiplier from DSP blocks to ALMs pay off? | Only while one copy stays under **108 ALMs per DSP block** it uses. One move gave +33%; the second move lost throughput. |
| RQ4 | Which design does the most work per joule? | The slow baseline (**5.85 G outputs/J**). The pipeline is 3.30 and the shared circuit 2.58, because registers and repeated cycles cost dynamic energy. |
| RQ5 | Where does the error come from, and how can it shrink? | Almost all from the Taylor series itself (up to 11.73 at x ≈ 4). Range reduction would cut it to **0.032**. |

## 2. Design

### Pipelined circuit (p8)

Registers sit between every multiplier and adder, 18 stages in total. x travels in its own register chain, and a valid bit travels in an 18-stage shift register beside the data. All registers share one enable, `i_ready`, so the whole pipeline freezes when the receiver stalls and no data is lost.

The intermediate values never use all 32 bits: with these coefficients h1 to h4 need only 22, 24, 27 and 29 bits. So Mult2 and Mult3 each fit one DSP block in 27×27 mode, Mult4 puts its low 27 bits in a DSP block and its top 2 bits in ALMs, and Mult0 and Mult1 are built from ALMs. This cuts the DSP blocks per copy from 6 to 3 and doubles the copies that fit on the chip.

![Pipelined datapath](docs/figures/pipelined_datapath.png)

*Fig. 2. Pipelined circuit p8, drawn in three rows (stages S1–S6, S7–S12, S13–S18). Blue: DSP multiplier, green: ALM logic, beige: register, purple: control.*

### Shared-hardware circuit (s5)

One multiplier and one adder do all five Horner steps. A 6-state FSM loads `acc_Q` with A5 when an input arrives, runs four update steps, and in the last step writes the result to a separate output register while it takes the next input. So with no stalls a new input enters every 5 cycles. The multiplier uses one DSP block for the low 27 bits and ALMs for the top 2 bits.

| Datapath | Control |
|---|---|
| ![Shared datapath](docs/figures/shared_datapath.png) | ![Shared FSM](docs/figures/shared_fsm.png) |

*Fig. 3. Shared-hardware circuit s5: datapath with the one-DSP multiplier (left) and FSM (right).*

### Verification

Both circuits pass all 50 vectors of the course testbench in Questa (error ≤ 0.045 against the reference) and produce the same `testcase.txt` as the baseline. The waveforms check back-pressure (`i_ready` low) and input gaps (`i_valid` low).

![Pipelined latency](docs/figures/wave_pipelined_latency.png)

*Fig. 4. Input 0x0002 enters at 48 ns and its result (33558528 = 1.000122) leaves 18 cycles later at 480 ns.*

## 3. Results

Setup: Quartus Prime Pro 23.2, Agilex 7 AGFB014R24B1I1V (487,200 ALMs, 4,500 DSP blocks), virtual I/O pins, Restricted Fmax from the Fmax Summary. Copies = min(487200 / ALMs, 4500 / DSPs). Full tables are in [docs/results.md](docs/results.md).

| | Baseline | Pipelined (p8) | Shared (s5) |
|---|---:|---:|---:|
| Resources per copy | 49 ALMs, 6 DSPs | 312 ALMs, 3 DSPs | 78 ALMs, 1 DSP |
| Restricted Fmax (MHz) | 64.46 | **853.97** | 275.18 |
| Cycles per output | 1 | 1 | 5 |
| Copies per device | 750 | 1500 | **4500** |
| Device throughput (G outputs/s) | 48.3 | **1281.0** | 247.7 |
| Full-device power (W) | 8.27 | 387.73 | 96.11 |
| Throughput per watt (G outputs/J) | **5.85** | 3.30 | 2.58 |

### RQ1: Pipelining and the DSP clock limit

Registers after every multiply-add (p1) and then between each multiply and its add (p2) took the clock from 64 to 330 MHz. Splitting the multiplies (p3, p4) moved the limit from logic paths to the DSP blocks: from p3 on, setup timing allowed 700–943 MHz, but Quartus capped the clock at 494–511 MHz, the minimum period of the slowest DSP block. A register after the Mult4 products (p6) lowered that block's minimum period from 1.958 to 1.171 ns, and two more registers after the ALM multiplier (p7, p8) brought setup Fmax above the new cap. In p9 setup Fmax reached 1001 MHz, but the cap stayed at 853.97 MHz, so p8 is the final version.

### RQ2: Pipeline vs. shared hardware

All three designs are limited by DSP blocks, so what counts is outputs per DSP block: 10.7 (baseline), 55.0 (shared) and 284.7 (pipelined) M outputs/s. The shared circuit fits 6× more copies than the baseline, but it needs 5 cycles per output, and its Horner feedback loop (3.60 ns: DSP multiply, partial-product adder, coefficient adder, load logic) cannot be pipelined without adding cycles to every step. The pipeline wins by 5.17×.

### RQ3: DSP blocks vs. ALMs

With D DSP blocks per copy, the DSP blocks allow 4500/D copies, so each copy may use up to 487200 / (4500/D) = 108.27·D ALMs before ALMs become the limit. Moving Mult1 to ALMs (p5) cost 170 ALMs and stayed under this budget (267 < 325), so the copies grew from 1125 to 1500. Moving Mult2 as well cost 204 more ALMs (471 > 217 for 2 DSPs) and the throughput fell to 528 G outputs/s. A multiplier of these widths costs 160–215 ALMs, close to two DSP blocks' worth of ALMs, so on this chip only one move pays off.

### RQ4: Energy

Power was estimated from 1-copy and 10-copy compiles (default toggle rate), scaled to the full chip and to each design's clock. The baseline spends only 77 pJ of dynamic energy per output. The pipeline spends 299 pJ: most of its 312 ALMs are registers, and the default toggle rate gives each one the same activity. The shared circuit spends 370 pJ because every output takes five cycles of the same hardware. The ranking stays the same under two other ways of scaling the power ([docs/results.md](docs/results.md#power-method)).

### RQ5: Error budget

A bit-accurate Python model ([analysis/error_model.py](analysis/error_model.py)) follows every shift and truncation of the RTL, reproduces all 50 testbench outputs, and splits the error over all 65,536 inputs.

![Error budget](docs/figures/error_budget.png)

*Fig. 5. The three error parts vs. input x. The testbench only sees S2 and S3, because its reference is itself a 5th-order polynomial.*

Taylor truncation (S1) dominates and passes the testbench tolerance from x ≈ 1.7. Coefficient quantization (S2) adds up to 0.046, and the five truncations (S3) add at most 2.5 × 10⁻⁶.

## 4. Limitations

- Power uses the default toggle rate (every node toggles every second cycle), which likely overestimates register-heavy designs such as the pipeline.
- Full-chip power is extrapolated linearly from 1 and 10 copies to 750–4500 copies, and Fmax is assumed to stay the same when the chip is full.
- Throughput assumes inputs always arrive in time; feeding 1500 copies at 854 MHz is not modelled.
- The narrow multiplier widths (22–29 bits) hold only for these coefficients and unsigned 16-bit inputs.

## 5. Future work

- **Use the DSP block's internal pipeline registers.** Quartus did not move my RTL registers into the DSP block. Instantiating the DSP IP with its input and pipeline registers turned on should raise the DSP cap toward the ~900 MHz of the data sheet (at most about 5% more). I did this in my next project, [One DSP Is Enough](https://github.com/12yuuuu/3x3-conv-fpga), where a DSP block in sum-of-four 9×9 mode reached its own limit of 958.77 MHz.
- **Range reduction.** Split x into an integer part n and a fraction f, use e^x = e^n · e^f with a 4-entry table for e^n. The Taylor error falls from 11.73 to 0.032 for one extra multiplier.
- **Rounded coefficients.** Rounding instead of truncating to Q2.14 lowers S2 from 0.046 to 0.036 at almost no cost.
- **A design in between.** A unit that does two or three Horner steps per stage could sit between p8 and s5 in area and speed; it is open whether it can beat p8 per chip.
- **Measured activity.** Gate-level simulation with a VCD file would replace the default toggle rate.

## 6. Reproduce

The two analysis scripts need only Python 3 (matplotlib for the plots):

```
python3 analysis/error_model.py --plot docs/figures/error_budget.png
python3 analysis/device_projection.py --plot docs/figures/versions.png
```

The first prints the error table of [docs/results.md](docs/results.md#error-budget); the second recomputes copies, throughput and full-chip power of every version.

To rebuild a circuit: copy `rtl/<design>/lab1.sv` into `quartus/<design>/`, add the course testbench `lab1_tb.v` (not included), open `lab1.qpf` in Quartus Prime Pro 23.2 and compile. Restricted Fmax is in Timing Analyzer > Fmax Summary, and the DSP limit in Report Minimum Pulse Width.

## Repository layout

```
rtl/pipelined/lab1.sv       pipelined circuit p8 (final)
rtl/shared/lab1.sv          shared-hardware circuit s5 (final)
quartus/<design>/           Quartus project files (device, virtual pins, 1 ns clock constraint)
analysis/error_model.py     bit-accurate model and error budget
analysis/device_projection.py   copies, throughput and power of every version
docs/results.md             all tables
docs/figures/               figures of this README
```
