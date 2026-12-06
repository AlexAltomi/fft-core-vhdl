# FFT Core Project Notebook: complete knowledge, architecture, implementation and status

Fixed-point radix-2 single-path delay feedback (R2SDF) FFT core in VHDL-2008, verified
bit-exactly against a Python model. Student project, UPT Timișoara, FPGA/VHDL course.

Snapshot date: **2026-11-21**. State: weeks 1–2 done, committed and pushed; week 3 stage
built and passing in GHDL (not committed yet). The companion file **`SOURCE_SNAPSHOT.md`**
holds every source file verbatim. Together the two files are enough to rebuild the whole
repository and continue the work.

**Evidence labels used throughout:**
- **MEASURED**: output of a script, simulator or Vivado report that actually ran.
- **DECIDED**: a design decision; do not change it without asking the owner.
- **ESTIMATE**: a calculation not yet confirmed by a tool.
- **PLANNED**: not built yet.

---

## 0. How to use this notebook (read first)

### 0.1 Suggested Project instructions for a new Claude project

Paste this block into the Project instructions, then upload `PROJECT_NOTEBOOK.md` and
`SOURCE_SNAPSHOT.md` as project knowledge.

```
You are the engineering partner on Alexandru-Nicolae Altomi's (Nicki's) graded FPGA/VHDL
course project at UPT Timisoara: a fixed-point R2SDF FFT core in VHDL-2008, verified
bit-exactly against a Python model. The project knowledge (PROJECT_NOTEBOOK.md,
SOURCE_SNAPSHOT.md) is the source of truth for decisions, formats, timing conventions,
built code and status. Read the relevant section before answering or writing code.

Rules:
- Never change a DECIDED item without asking. Do not re-derive the architecture.
- VHDL must equal model/fft_model.py fft_bittrue() with 0 LSB difference. Never add
  tolerances. On a mismatch, find which side is wrong.
- VHDL-2008, ieee.std_logic_1164 + ieee.numeric_std only (never std_logic_arith /
  std_logic_unsigned), rising_edge, synchronous active-high reset, one clock, no latches,
  shift only signed values, named port maps, self-checking testbenches (PASS:/FAIL:).
- Git: commits are authored by the user only. NEVER add Co-Authored-By, Claude-Session,
  "Generated with" or any other attribution line to commits or PR descriptions.
- Before you claim a gate has passed, run the testbench and quote its PASS line.
  Fault-inject new testbenches to prove that they can fail.
- Label certainty: [Certain] verified, [Likely] strong inference, [Guessing] gap filled.
  Never present an estimate as a measurement.
- Before week 6, report synthesis numbers together with the part they came from
  (stand-in xc7z020clg400-1 until Artix-7 device files are installed).
- Explain hardware (LUTs, FFs, carry chains, DSP48E1, SRL32) behind any VHDL you write.
```

### 0.2 Where the real files live

| Item | Location |
|---|---|
| Working copy (owner's PC, Windows) | `D:\UNI\YEAR_4\SEM1\VHDL\project` (git repo root) |
| GitHub (private) | https://github.com/AlexAltomi/fft-r2sdf-vhdl, branch `main` |
| Commits so far | `854a109` Weeks 1-2: model, arithmetic blocks, testbenches · `80ac8c5` CLAUDE.md: commits are authored by the user only |
| Proposal (master copy) | Claude Docs artifact "Fixed-Point FFT Core in VHDL — Implementation Proposal & Plan" (https://claude.ai/artifact/TynuwiKQxEUYz5JorjCRFZ); Word snapshot in `doc/FFT_Proposal.docx` |
| Plots | `doc/plots/sqnr_vs_width.png`, `doc/plots/radar_example.png` |
| Repo rules for Claude Code | `CLAUDE.md` in the repo root (the same rules as this notebook, in short form) |

**Not yet on the PC or in git (week 3 work, only in the cloud workspace):**
`rtl/r2sdf_stage.vhd`, `sim/tb_stage.vhd` and the `gen_stage_vectors()` addition to
`model/gen_vectors.py`. Their full text is in `SOURCE_SNAPSHOT.md`. Copy them into the
repo before continuing week 3.

---

## 1. Project identity and context

- **Owner:** Alexandru-Nicolae Altomi ("Nicki"), ETC, UPT Timișoara (English-taught TST
  programme). Course: FPGA/VHDL (Programmable Logic Systems).
- **Topic, approved by the professor (2026-11):** fixed-point streaming FFT core in VHDL,
  verified in simulation against a Python/NumPy golden model.
- **No FPGA board.** The evidence is simulation, bit-exact comparison, and Vivado
  synthesis/implementation reports.
- **Why it isn't "just the Xilinx FFT IP":** the contribution is (1) a documented,
  self-designed architecture, (2) a zero-tolerance verification flow, and (3) a measured
  precision-versus-resources trade-off study, benchmarked against the Vivado FFT IP
  (variant I). Lead the report and presentation with (2) and (3).
- **Application framing:** an FMCW radar range FFT (256 samples per chirp). This ties in
  with the owner's interest in radar signal processing.
- **Open questions for the professor:** the answers are not recorded. Assumed defaults:
  - simulation + synthesis evidence only;
  - N = 256 main size;
  - complex input;
  - bit-reversed output plus bin index acceptable;
  - VHDL-2008 allowed;
  - individual project;
  - deadline unknown (compress weeks 7–8 first if short).

---

## 2. Requirements (each checked by a named test)

| ID | Requirement | Checked by |
|---|---|---|
| R1 | Streaming: 1 complex sample per clock, frames back to back, no gap needed | tb_fft stream3 case |
| R2 | Stall without back-pressure: in_valid may drop on any cycle; the pipeline freezes, nothing is lost or duplicated | tb_fft with random gaps (week 5); ce stalls already in tb_cmult and tb_stage |
| R3 | Bit-exact: every output equals the Python bit-true model, 0 LSB difference | all testbenches |
| R4 | No overflow for any legal input; guaranteed by design, asserted in simulation | `fits()` assertions + corner vectors |
| R5 | Clean RTL: numeric_std only, no latches, synchronous reset, one clock domain | code review + synthesis log |
| R6 | Synthesizable for xc7a100tcsg324-1, timing met post-route at 100 MHz (stretch 200 MHz) | syn/synth_ooc.tcl |
| R7 | Parameterizable: correct for every N from 8 to 1024 with no code change | run_all over N = 8, 64, 256, 1024 |
| R8 | Reproducible: one command regenerates vectors, runs all testbenches, reports pass/fail | run_all.py |

---

## 3. Fixed design decisions (DECIDED)

| Decision | Choice | Reason |
|---|---|---|
| Architecture | R2SDF, radix-2 decimation in frequency (DIF), 1 sample/clock, frames back to back | Simplest fully pipelined FFT; one generic stage entity |
| Size | N = 2^LOG2N, LOG2N = 3..10, default 8 (N = 256) | Typical FMCW samples per chirp; N = 8 for debugging |
| Input | Complex, 16-bit **Q1.15** per component | A real radar ADC uses imag = 0 |
| Datapath / output | 18-bit **Q2.16**, scaled by 1/2 in every stage, output = X[k]/N | Fits the DSP48E1 18-bit port; the guard bit makes overflow impossible |
| Butterfly sum/diff, delay-line words | 19-bit **Q3.16** | a+b can reach 2.83 before the /2 |
| Twiddles | 18-bit **Q2.16**, 1.0 = 65536 exactly; one master table W_1024^i, i = 0..511 | +1.0 is exact; VHDL and the model use identical integers |
| Twiddle index | Stage s of N uses master index i · 2^(s−1) · (1024/N), i = 0..D−1 | One generated table serves every N ≤ 1024 |
| Rounding | **CONVERGENT** (round half to even), once per stage output: drop TW_F+1 = 17 bits with `rnd_shift()` | Half-up leaves a measured 2.44 LSB DC bias |
| Other rounding modes | HALF_UP, TRUNCATE kept only for the trade-off study | |
| Output order | **Bit-reversed**, plus natural bin index `out_k`; reorder buffer optional | Saves N words of RAM and N cycles |
| Overflow | Impossible by design (|values| ≤ √2 < 2); simulation assertions stay in | See §7.2 |
| Stage latency | **P = 4 enabled clocks in every stage**, including the last (multiplier-free) stage, padded to 4 registers | DECIDED in week 3: uniform latency keeps control simple |
| Total latency | L = (N−1) + 4·log2 N enabled clocks (287 for N = 256) | See §6 |
| Control | One global sample counter n under clock enable; stage phase c_s = (n − O_s) mod 2·D_s with compile-time offsets O_s; Moore FSM IDLE/RUN/DRAIN; out_valid = in_valid delayed by L enabled clocks | No per-stage state |
| Clock enable | `in_valid` (or 1 during DRAIN) is the single `ce` for every register in the pipeline | A stall freezes everything in one cycle |
| Pass criterion | VHDL = bit-true model, **0 LSB difference**, no tolerances | Removes all tolerance guesswork |
| Target | xc7a100tcsg324-1 (Nexys 4 DDR part), 100 MHz. Each real product = one DSP48E1 (25×18) | Course board family |
| Stand-in part | xc7z020clg400-1 (Zynq-7020 PL = Artix-7 fabric, DSP48E1), because Artix-7 device files are **not installed** in the local Vivado 2025.2 | Always report the part next to synthesis numbers |

---

## 4. Top-level interface: `fft_r2sdf` (PLANNED, week 4)

| Generic | Default | Meaning |
|---|---|---|
| LOG2N | 8 | N = 2^LOG2N, range 3..10 |
| IN_W | 16 | input width per component, Q1.(IN_W−1) |
| DATA_W | 18 | internal and output width, Q2.(DATA_W−2) |
| TW_W | 18 | twiddle width, Q2.(TW_W−2); must equal TW_W_GEN of the generated package |
| RND_MODE | CONVERGENT | CONVERGENT / HALF_UP / TRUNCATE |

| Port | Dir | Width | Function |
|---|---|---|---|
| clk | in | 1 | single clock |
| rst | in | 1 | synchronous reset, active high; frames are counted from here |
| in_valid | in | 1 | sample present; when low the whole pipeline holds (clock enable) |
| in_re, in_im | in | IN_W | input sample, Q1.15 |
| flush | in | 1 | pulse after the last frame; pushes it out by feeding zeros |
| out_valid | out | 1 | output sample belongs to a real input frame |
| out_re, out_im | out | DATA_W | X[k]/N, Q2.16 |
| out_k | out | LOG2N | natural bin index of the current output (= bitrev of position in frame) |
| out_sof | out | 1 | first output sample of a frame |

Input alignment: Q1.15 to Q2.16 means sign-extend by 1 bit and append one 0 LSB
(value unchanged), i.e. `shift_left(resize(in, DATA_W), (DATA_W − 2) − (IN_W − 1))`,
a shift of 16 − 15 = 1, which is ×2 in integers. The model does `qr << (F − IN_F)` = `<< 1`.

---

## 5. Architecture

### 5.1 Pipeline

```
 in ─► align ─► [stage 1, D=N/2] ─► [stage 2, D=N/4] ─► … ─► [stage M, D=1] ─► out (bit-reversed)
                    │                                                  │
 global counter n ──┴─ c_s = (n − O_s) mod 2D_s per stage ─────────────┘
 in_valid ─► 1-bit delay line of length L ─► out_valid ;  n mod N bit-reversed ─► out_k
```

### 5.2 One stage (r2sdf_stage)

```
            x (DATA_W) ─────────────┐
                                    ▼
          ┌──────────── bf2 (combinational, phase_bf = c MSB) ───────────┐
  a ◄─────┤ fill  ('0'): y = a,     fb = x                               │
 (DATA_W+1)│ bfly  ('1'): y = a + x, fb = a − x                          │
          └───────┬─────────────────────────────┬────────────────────────┘
                  │ fb (DATA_W+1)               │ y (DATA_W+1)
                  ▼                             ▼
     delay_line D words × 2(DATA_W+1)   cmult_round(y, w) ─► z (DATA_W), 4 clocks
                  │                             ▲
                  └──► a                        │ w = ROM[c] in fill phase, 1.0 in butterfly phase
```

- **Fill phase, c < D:** the new sample x enters the delay line. The word leaving the
  delay line (a difference stored in the previous butterfly phase) is multiplied by
  W[c] and halved, then rounded.
- **Butterfly phase, c ≥ D:** a is the sample stored D clocks earlier, x is its partner.
  The stage outputs (a+x)/2 (twiddle exactly 1.0, through the same multiplier and
  rounder) and pushes a−x into the delay line.
- The multiplier is the **only** place where bits are dropped, once per stage output.
- Butterfly-phase path: round((a+b)·65536 / 2^17) == round((a+b)/2) bit for bit
  (MEASURED: the model and tb_stage agree), so a later optimisation may bypass the
  multiplier for that phase without changing any output.
- Last stage (D = 1, twiddle always 1.0): no multiplier (if-generate); 3 plain register
  levels + one `rnd_shift(…, 1)` register = 4 levels, the same latency as cmult_round.
- Hardware per stage: one SRL32 chain (delay line), 19-bit carry-chain adder and
  subtractor plus 2:1 muxes (bf2), a LUT ROM (twiddles), 4 DSP48E1 (multiplier).

### 5.3 Architecture comparison (proposal)

| Architecture | Throughput | Complex mults (N=256) | Memory | Verdict |
|---|---|---|---|---|
| **R2SDF (chosen)** | 1 sample/clock | 7 | N−1 = 255 words | simplest streaming; one generic stage |
| R2²SDF | 1 sample/clock | 3 | N−1 words | fewer DSPs, more complex control: stretch variant F |
| R2MDC | 1 sample/clock | 7 | 3N/2−2 words | more memory for no gain |
| Memory-based, 1 butterfly | 1 frame per (N/2)·log2N = 1024 clocks | 1 | 2N words (BRAM) | 4× slower; address FSM |

---

## 6. Timing and alignment conventions (CRITICAL; get these exactly right)

All times are counted in **enabled clocks** (rising edges with ce = '1'). Stalls are
invisible to the arithmetic.

### 6.1 Stage latency (MEASURED in tb_stage)

- Let x(n) be the stage input presented while enabled edge n occurs, and c = n mod 2D
  presented in the same cycle (c is **aligned with x**).
- After enabled edge n, the stage output z equals **model stage output sample n − (D + 3)**.
  The stream is delayed by D (R2SDF) plus CM_LAT − 1 = 3 more registers behind the capturing edge.
- Equivalently, from "presented at input" to "presented at output" the stage adds
  **D + 4** enabled clocks. The next stage samples z one edge later, so stage s+1's input
  index m relates to stage s's by m = n_s − (D_s + 4).
- Model order: `fft_bittrue(trace=…)` gives each stage's output **in its natural
  streaming order** (the order the hardware emits), so the stage test is a pure delay
  comparison.

### 6.2 Phase offsets and total latency (DECIDED; MEASURED by computation)

O_1 = 0, O_{s+1} = O_s + D_s + 4. The input of stage s is real sample 0 of the frame
when n = O_s, so c_s = (n − O_s) mod 2D_s.

Hardware trick: 2D_s is a power of two, so c_s is just the low LOG2D_s+1 bits of the
unsigned difference (n − O_s). That is one subtractor of a constant, or equivalently a
counter reset to (−O_s) mod 2D_s.

Offsets for N = 256 (s: D, O_s): 1: 128, 0 · 2: 64, 132 · 3: 32, 200 · 4: 16, 236 ·
5: 8, 256 · 6: 4, 268 · 7: 2, 276 · 8: 1, 282. Output offset = 287.

Offsets for N = 8 (s: D, O_s): 1: 4, 0 · 2: 2, 8 · 3: 1, 14. Output offset = 19.

| N | M | L = (N−1) + 4M |
|---|---|---|
| 8 | 3 | 19 |
| 16 | 4 | 31 |
| 64 | 6 | 87 |
| 256 | 8 | 287 |
| 1024 | 10 | 1063 |

Throughput 1 sample/clock: at 100 MHz a 256-point frame every 2.56 µs (390 625 FFT/s).
Latency at 100 MHz, N = 256: 287 cycles = 2.87 µs.

The proposal estimated P ≈ 5 / L ≈ 295. That estimate is **superseded** by P = 4 because
bf2 is combinational.

- [Likely] Week 4 must confirm the exact top-level L by measurement, including any
  input-alignment or output register added at the top. If the top adds registers, L
  grows by exactly that count and out_valid's delay must match.
- The cycle-level Python model (`stream_check.py`, P = 0) confirms the delay part: latency
  exactly N−1 and bit-exact equality with the block model over 3 back-to-back frames.

### 6.3 Output indexing (PLANNED)

Output position p within a frame (0..N−1) carries bin k = bitrev_M(p). The expected
vector files are already in hardware (bit-reversed) order. out_sof = (p = 0) and
out_valid. out_k = bitrev(p), using `fft_pkg.bitrev`.

---

## 7. Calculations

### 7.1 Stage parameters (N = 256, M = 8)

| s | D = N/2^s | twiddle set | ROM entries | complex multiplier |
|---|---|---|---|---|
| 1 | 128 | W_256^i | 128 | yes |
| 2 | 64 | W_128^i | 64 | yes |
| 3 | 32 | W_64^i | 32 | yes |
| 4 | 16 | W_32^i | 16 | yes |
| 5 | 8 | W_16^i | 8 | yes |
| 6 | 4 | W_8^i | 4 | yes |
| 7 | 2 | W_4^i = {1, −j} | 2 | yes (trivial; variant E) |
| 8 | 1 | W_2^0 = 1 | 0 | no; shift + round only |
| total | 255 = N−1 | | 254 | 7 → 28 DSP48E1 |

General: the stage with D = 2^k reads master index i · 2^(9−k), so a stage depends only
on LOG2D, not on N. That is why `tb_stage` covers all ten stage sizes using the N = 1024 trace.

### 7.2 Overflow bound (MEASURED peak 1.4142)

u = (a+b)/2 and v = (a−b)·W/2 with |W| = 1, so max|output| ≤ max(|a|, |b|): the
magnitude never grows. Largest input magnitude is √2 ≈ 1.414 (both components at −1).
A component never exceeds the magnitude, so every stage value stays below 1.414 plus a
few rounding LSBs, inside the Q2.16 limit of 2.0. The butterfly sum before /2 can reach
2·√2 = 2.83, hence 19-bit Q3.16 for a±b and the delay-line words. The worst-case corner
vectors peak at exactly 1.4142.

### 7.3 Quantisation noise

LSB q = 2^−16. Each stage output is rounded once in re and once in im, adding complex
noise of variance q²/6. Every later stage halves the noise variance (two uncorrelated
inputs, each ÷2), so the series sums to:

σ²_out ≈ (q²/6) · (1 + 1/2 + 1/4 + …) ≈ q²/3 → **−101.1 dBFS per bin**, independent of N.

- Coherent tone of amplitude A: the peak bin stays at A, so SNR = A²/σ²_out ≈ 101 dB at
  A = 1, for any N.
- Broadband input of power σ²_x: each bin holds σ²_x/N, so
  SQNR = σ²_x / (N · q²/3). With σ²_x = 0.25 (−6 dBFS) at N = 256 this gives
  **≈ 71.0 dB (theory)**.
- Rules of thumb: +6.02 dB per datapath bit; −3.01 dB per doubling of N (broadband),
  0 dB for a coherent tone. 16-bit input quantisation lands near −122 dB, far below
  the datapath noise, so widening the input buys nothing.

### 7.4 Rounding worked example (stage 1, i = 1, a = 0.5, b = 0.25; N = 256)

Integers: a = 32768, b = 16384; W_256^1 = (65516, −1608) (MEASURED).

- Sum path: (a+b)/2 = 49152/2 = 24576 = 0.375 exactly.
- Difference path: a−b = 16384. The products are 16384·65516 and 16384·(−1608). Divided
  by 2^17 they give 8189.5 and −201.0. The tie 8189.5 rounds to the **even** value 8190,
  so the result is (8190, −201) = 0.124969 − j0.003067.
- Exact value: 0.124962 − j0.003068. The error is 0.47 LSB (re) and 0.04 LSB (im).

### 7.5 Resources (xc7a100t: 240 DSP48E1, 63 400 LUT, 126 800 FF, 135 BRAM36)

| Resource | Calculation | Expected | Status |
|---|---|---|---|
| DSP48E1 | 7 multipliers × 4 real products | 28 (11.7 %) | DECIDED (fixed by design) |
| Delay lines | 255 words × 38 bits = 9690 bits | SRL32 / distributed RAM, ~400 LUTs | ESTIMATE |
| Twiddle ROMs | 254 × 36 bits = 9144 bits | distributed ROM, ~150 LUTs | ESTIMATE |
| Adders, rounding | 8 stages × 4 add/sub of 19 bits + muxes | ~1000 LUTs | ESTIMATE |
| Total | | ~1.5k–3k LUT (2–5 %), 2k–4k FF, 0 BRAM | ESTIMATE; synthesis replaces it |

---

## 8. Measured results (Python bit-true model; MEASURED)

| Check | Result |
|---|---|
| Float DIF model vs numpy.fft, N = 8…1024 | max error ~6·10⁻¹⁷: algorithm and bit reversal correct |
| Cycle-level streaming model vs block bit-true model | bit-exact for N = 8, 16, 64, 256 over 3 back-to-back frames; latency exactly N−1 (P = 0) |
| Worst-case corner inputs (±1 ± j, alternating, constant) | no overflow; peak 1.4142 vs limit 2.0 |
| Off-bin tone, A = 0.9, k = N/8 + 3.37 | noise floor −100.6 / −100.7 / −100.3 dBFS/bin at N = 64 / 256 / 1024 (theory −101.1); max error 1.2–1.5 LSB |
| Broadband SQNR, N = 256, 18-bit, −6 dBFS | 70.0–70.2 dB (seed spread); theory 71.0 |
| Rounding mode, N = 256 broadband | convergent 70.2 dB, DC bias 0.08 LSB · half-up 66.8 dB, 2.44 LSB · truncate 65.9 dB, 2.51 LSB |
| Twiddle width (18-bit data, N = 256) | 12 bit 64.9 dB · 14 bit 68.7 · 16 bit 70.1 · 18 bit 70.2 → 16-bit twiddles are enough |
| FMCW beat, 3 targets, Hann window, N = 256 | SQNR 62.6 dB; weakest target (~−43 dBFS) fully preserved |
| SQNR vs width plot | the lines for N = 64/256/1024 are parallel, ~6 dB apart per 4× in N; 24-bit data would add ~36 dB at no DSP cost (variant B) |

---

## 9. Built modules (interfaces fixed and tested)

### 9.1 `rtl/fft_pkg.vhd` (DONE, MEASURED)
- `type rnd_mode_t is (CONVERGENT, HALF_UP, TRUNCATE)`: same order as the model's modes 0, 1, 2.
- `rnd_shift(v : signed; k : natural; mode) return signed`: divide by 2^k with rounding,
  **same width as v**; the caller resizes.
  - `q = shift_right(v, k)` (arithmetic = floor).
  - `rest` = OR of bits 0..k−2; half bit = v(k−1).
  - TRUNCATE: q.
  - HALF_UP: q + v(k−1).
  - CONVERGENT: q + 1 iff v(k−1) = '1' and (rest = '1' or q(0) = '1').
  - k = 0 returns v.
- `bitrev(v : unsigned) return unsigned`
- `fits(v : signed; w : positive) return boolean`: true if all bits from w−1 up equal
  the sign bit, i.e. resize to w bits is lossless. Used only in simulation assertions.
- Mirrors `model/fft_model.py round_shift()` bit for bit.

### 9.2 `rtl/twiddle_pkg.vhd` (GENERATED; never edit)
Written by `model/gen_twiddles.py [--tw-w 18]`. Constants: `TW_NMAX = 1024`,
`TW_W_GEN = 18`, `type tw_table_t is array (0 to 511) of integer`, `TW_RE`, `TW_IM`.
Values = `round(cos/sin(−2πi/1024) · 2^TW_F)` with numpy round (half-even).
TW_RE(0) = 65536.

### 9.3 `rtl/delay_line.vhd` (DONE, MEASURED)
`delay_line(DEPTH = 128, WIDTH = 38)`, ports `clk, ce, d, q` (std_logic_vector).
q = d delayed DEPTH enabled clocks. There is no reset and the array is initialised to
zeros (simulation only, the configuration loads zeros), so it infers SRL32. Synthesis on
xc7z020: 128×38 → **152 SRL32** (= 38 bits × 4 SRL32 per 128 words).

### 9.4 `rtl/bf2.vhd` (DONE)
`bf2(DATA_W = 18)`, **combinational** (`process(all)`). Ports: `phase_bf`;
`x_re, x_im` (DATA_W); `a_re, a_im` (DATA_W+1) → `y_re, y_im, fb_re, fb_im` (DATA_W+1).
phase_bf = '0': y = a, fb = x (sign-extended); '1': y = a + x, fb = a − x. No /2 here.

### 9.5 `rtl/cmult_round.vhd` (DONE, MEASURED)
`cmult_round(DIN_W = 19, TW_W = 18, DOUT_W = 18, RND_MODE = CONVERGENT)`, ports
`clk, ce, y_re, y_im (DIN_W), w_re, w_im (TW_W) → z_re, z_im (DOUT_W)`.
z = rnd_shift(y·w, TW_W − 1), so the shift is 17 (16 twiddle fraction bits + 1 for /2).

| Register level | Contents | DSP48E1 equivalent |
|---|---|---|
| 1 | inputs | A/B registers |
| 2 | 4 real products rr, ii, ri, ir (PROD_W = 37) | M register |
| 3 | re = rr − ii, im = ri + ir (SUM_W = 38) | P register after post-adder |
| 4 | rnd_shift + resize | fabric |

- Latency **CM_LAT = 4** enabled clocks. ce gates every register.
- No reset; first-frame garbage is flagged not valid at the top.
- Simulation assertion `fits(r, DOUT_W)` reports "overflow" at severity failure.
- Synthesis (xc7z020, OOC, 10 ns): **4 DSP48E1, 12 LUT, 36 FF, WNS +5.8 ns** (MEASURED).

### 9.6 `rtl/r2sdf_stage.vhd` (WEEK 3: DONE; passes in xsim and GHDL, 5/5 injected faults caught)
`r2sdf_stage(LOG2D = 7, DATA_W = 18, TW_W = 18, RND_MODE)`, ports
`clk, ce, c : unsigned(LOG2D downto 0), x_re, x_im (DATA_W) → z_re, z_im (DATA_W)`.

- `phase_bf = c(LOG2D)` (the MSB).
- Delay line: D = 2^LOG2D words of 2·(DATA_W+1) bits, packed `{fb_re, fb_im}`.
- `with_mult` generate (LOG2D > 0):
  - Constant ROMs ROM_RE/ROM_IM built by a function from `TW_RE/TW_IM(i·STEP)`, with
    STEP = 2^(9−LOG2D).
  - w = ROM(c low bits) in fill phase, (2^(TW_W−2), 0) = 1.0 in butterfly phase.
  - Feeds `cmult_round(DIN_W = DATA_W+1, DOUT_W = DATA_W)`.
- `last_stage` generate (LOG2D = 0): three plain registers, then
  `rnd_shift(r3, 1, RND_MODE)` with a `fits` assertion, then resize. Four levels total.
- Asserts: LOG2D ≤ 9; TW_W = TW_W_GEN.
- Latency: see §6.1.

### 9.7 Not built yet
`fft_ctrl.vhd`, `fft_r2sdf.vhd`, optional `bitrev_reorder.vhd`. Their names are already
listed in `RTL_ORDER` in `sim/run_sim.py`.

---

## 10. Verification flow

### 10.1 Principle
Python owns every number; VHDL owns the hardware; they meet only through text files.
There are two levels of checking:
- VHDL vs bit-true model: exact, 0 LSB.
- Bit-true model vs floating point: a precision question, answered by SQNR.

This split is why testbenches never need a tolerance.

The proposal also planned two things that do not exist yet:
- tb_fft writing `<case>_out.txt`;
- `model/analyze.py` reading it to compute SQNR, noise floor, max LSB error and spectra
  against the float FFT.

Both are PLANNED for weeks 4–5. The proposal's `run_sim.tcl` was replaced by
`sim/run_sim.py`.

### 10.2 Generators and vector formats (`model/gen_vectors.py`, seed 2026)

| File | Format | Used by |
|---|---|---|
| `sim/sim_paths_pkg.vhd` | `constant VEC_DIR : string := "<abs path>/sim/vectors"` (GENERATED, machine-specific, gitignored) | all testbenches |
| `sim/vectors/rnd_shift.txt` | `<v 10-hex 40-bit two's complement> <k> <mode 0/1/2> <expected 10-hex>`: 3000 random (38-bit v, k ∈ {1, 17}) + ties/near-ties for k = 1, 2, 17 → **3243** lines | tb_rnd_shift |
| `sim/vectors/cmult.txt` | decimal `y_re y_im w_re w_im z_re z_im (CONV) z_re z_im (HALF_UP) z_re z_im (TRUNC)`: corners × table ends/1.0 + 10 000 random (30 % w = 1.0) → **10 060** lines; \|y\| ≤ 2√2 | tb_cmult |
| `sim/vectors/stage/L<k>.txt`, k = 0..9 | `in_re in_im exp_re exp_im` (Q2.16): N = 1024 frames white, corners, tone_off, fmcw, impulse concatenated → **5120** lines each; stage s = 10 − k; seed 2027 | tb_stage (week 3, new) |
| `sim/vectors/N<N>/<case>_in.txt` | `re im` per line, Q1.15 integers | tb_fft (week 4) |
| `sim/vectors/N<N>/<case>_exp.txt` | `re im` per line, Q2.16, **hardware (bit-reversed) order** | tb_fft |

N ∈ {8, 64, 256, 1024}. Ten cases per N: impulse, dc, tone_on, tone_off, fmcw, white,
corners, nyquist, zeros, stream3 (three back-to-back random frames in one file).

### 10.3 What each test vector proves

| Vector | Proves |
|---|---|
| impulse δ[0] | every bin = 1/N: scaling and output order |
| dc | energy only in bin 0; rounding adds no offset |
| tone_on (bin N/8) | exactly one bin lit: twiddle indexing + bit reversal |
| tone_off (N/8 + 3.37) | leakage into all bins: every multiplier and rounder exercised |
| fmcw (3 targets, Hann) | realistic radar spectrum |
| white (±0.61) | SQNR statistic |
| corners ±1±j | overflow bound, peak 1.414 |
| nyquist (alternating ±1) | bin N/2 |
| zeros | output exactly zero, no DC from rounding |
| stream3 + random in_valid gaps + flush | R1, R2 and the DRAIN state (week 5) |
| reset mid-frame | clean restart, no stale data marked valid (week 5) |

### 10.4 Testbenches

| Testbench | What it does | Result |
|---|---|---|
| `tb_rnd_shift` | all 3243 rnd_shift vectors | PASS in xsim (MEASURED) |
| `tb_cmult` | 3 DUTs (one per rounding mode) on the same stream; ce dropped every 7th cycle; expected values travel through a 4-deep queue that shifts only on enabled clocks | PASS, 10 060 × 3 in xsim (MEASURED) |
| `tb_delay_line` | depths 1, 2, 5, 128 with ce stalls | PASS in xsim (MEASURED) |
| `tb_stage` | 10 DUTs (LOG2D 0..9) in parallel, each with its own stall pattern (ce = 0 when cyc mod (6+k) = 3); c driven as n mod 2D; zeros after the stream; checks z after edge n against model sample n − (D+3) | **PASS in xsim and GHDL 4.1: 10 stages, 51 200 samples, 0 LSB** (MEASURED) |

Fault injection already done: tb_cmult and tb_delay_line, both fail correctly.
For tb_stage it is still to do. Planned faults:
- tb with HALF_UP;
- ROM re/im swapped;
- last stage truncating;
- delay line D+1;
- twiddle stride halved.

Each must FAIL; then restore and confirm PASS.

### 10.5 Testbench conventions
- Self-checking. Final line `report "PASS: …" severity note` or
  `report "FAIL: …" severity failure`, then `std.env.finish`.
- At most 5–10 detailed mismatch reports.
- `sim/run_sim.py`:
  - Compiles `RTL_ORDER` files that exist + any extra rtl files + `sim_paths_pkg` + the
    tb, using xsim (`xvhdl --2008`, `xelab -debug off`, `xsim -R`) or `--ghdl`
    (`--std=08`).
  - A tb passes only if the output contains "PASS" and none of
    `FAIL, Error:, ERROR:, Failure, failure), error)`.
  - Logs go to `sim/build/<tb>/run.log`.
- Stimulus is driven before the edge; outputs are sampled 1 ns after `rising_edge`.

---

## 11. Plan, gates and status

| Week | Work | Gate | Status |
|---|---|---|---|
| 1 | Model + approval; gen_twiddles, gen_vectors | model SQNR within 1 dB of theory (70.0 vs 71.0) | **DONE**, approved 2026-11 |
| 2 | fft_pkg, cmult_round, bf2, delay_line, tb_cmult, tb_delay_line, tb_rnd_shift | cmult = Python on 10 000 products in all 3 modes incl. ties and negatives | **DONE**, xsim pass; committed `854a109` |
| 3 | r2sdf_stage + tb_stage vs `fft_bittrue(trace=…)` | stage 1 and last stage bit-exact (achieved more: all 10 stage sizes) | **IN PROGRESS**: GHDL pass; remaining below |
| 4 | fft_ctrl + fft_r2sdf + tb_fft over sim/vectors/N*/ | 0 mismatches at N = 8, then 256; measured L = (N−1) + 4·M | PLANNED |
| 5 | Robustness: in_valid gaps, back-to-back, flush, reset mid-frame; run_all green | one command passes for N = 8, 64, 256, 1024 | PLANNED |
| 6 | synth_ooc.tcl baseline at 100 MHz | WNS ≥ 0, no latches, 28 DSP48E1, SRL32 delay lines | PLANNED (install Artix-7 first) |
| 7 | Trade-off variants A–I; Python sweep + OOC synthesis | table complete, plots by script | PLANNED |
| 8 | Report + presentation | every number traces to a script output or Vivado report | PLANNED |

### 11.1 Week 3 remaining steps (in order)
1. Copy `rtl/r2sdf_stage.vhd`, `sim/tb_stage.vhd` and the updated `model/gen_vectors.py`
   to the PC repo (text in SOURCE_SNAPSHOT.md).
2. On the PC: `.venv\Scripts\python model\gen_vectors.py`, then
   `.venv\Scripts\python sim\run_sim.py tb_stage` (xsim). Expect
   `PASS: 10 stages (D = 1..512), 51200 samples checked, 0 LSB difference`.
3. Fault-inject tb_stage (list in §10.4): each must FAIL, then restore and PASS.
4. Optional: OOC synthesis of one stage (LOG2D = 7) to confirm 4 DSP + SRL32.
5. Re-run `vivado/create_project.tcl`; update CLAUDE.md "Built modules" and the README status.
6. Commit "Week 3: r2sdf_stage + tb_stage" (author only, **no trailers**) and push.

### 11.2 Week 4 design notes (for fft_ctrl / fft_r2sdf)
- `ce = in_valid` in IDLE/RUN, `ce = '1'` in DRAIN (input forced to zeros, valid = 0).
- Global counter n (LOG2N + some bits; only the low bits of n − O_s are needed per
  stage) counts enabled clocks from reset.
- Per stage: `c_s <= resize(n − O_s, LOG2D_s + 1)` with O_s a constant from a
  function of LOG2N (O_1 = 0, O_{s+1} = O_s + 2^(LOG2N−s) + 4).
- out_valid: a 1-bit delay_line of depth L (= `(2**LOG2N − 1) + 4*LOG2N`, plus any extra
  top-level registers) clocked by the same ce.
- Output position p = (n − L) mod N, giving `out_k = bitrev(p)` and `out_sof = (p = 0) and out_valid`.
- FSM (Moore):
  - IDLE: ce = in_valid, input = in_re/in_im; first in_valid → RUN.
  - RUN: ce = in_valid; flush = 1 → DRAIN.
  - DRAIN: ce = 1, input = zeros tagged not valid; after L cycles counted → IDLE.

  DRAIN is needed because R2SDF holds the last frame inside until new samples push it out.
- Synchronous reset clears n, the FSM and the valid delay line. Data registers need no
  reset (garbage is never marked valid).
- tb_fft: stream each `<case>_in.txt` (Q1.15), compare out against `<case>_exp.txt`
  (bit-reversed) on out_valid. Check out_k and out_sof. Measure L from first in_valid to
  first out_valid in enabled clocks. Start with N = 8, then 256, 64, 1024.

### 11.3 Week 4 result (DONE: xsim and GHDL pass)

Files: `rtl/fft_ctrl.vhd`, `rtl/fft_r2sdf.vhd`, `sim/tb_fft.vhd`; `sim/run_sim.py` gained `SWEEPS`
so `tb_fft` runs once per LOG2N in {3, 6, 8, 10}.

| Item | Result (MEASURED: xsim 2025.2 on the owner's PC and GHDL 4.1 in the cloud, identical) |
|---|---|
| tb_fft N = 8 / 64 / 256 / 1024 | PASS, 10 cases each (96 / 768 / 3072 / 12 288 samples), 0 LSB, out_k and out_sof checked |
| Measured L (enabled clocks, first sample to first out_valid) | 19 / 87 / 287 / 1063 = (N − 1) + 4·LOG2N |
| Full suite | 8/8 on GHDL (`--ghdl`); on xsim tb_fft 4/4 and tb_cmult, tb_delay_line, tb_rnd_shift, tb_stage all PASS (xsim step times 4 to 11 s, N = 1024 the longest) |
| Fault injection on the RTL (throwaway copy, N = 8, offset also N = 256) | caught: stage offset +1, out_k not bit-reversed, valid delay L − 1, no valid gating, out_pos off by 1, n not cleared after drain. Equivalent (not a bug): not forcing zeros in DRAIN (a following frame cannot change the previous frame's outputs and is never marked valid) |

Decisions made while building (not in the plan above):
- `out_valid = v_out AND fresh`, `fresh` = register of ce. The output registers hold while ce = 0
  (flush clock, input gaps); without the gate the held sample is flagged valid again and a consumer
  sees duplicates. Found by tb_fft on stream3 (3 frames, flush one clock after the last sample).
- n is cleared at the end of DRAIN so the next frame starts at position 0; no frame is in flight then.
- `out_k = bitrev(pos)` with `pos = (n − L) mod N`, computed from the n register (no extra state).
- tb_fft counts ENABLED clocks for L (the flush clock has ce = 0) and drives junk on in_re/in_im with
  in_valid = 0 after the last sample.
- Tooling lessons (xsim on Windows, found the hard way, all handled in `sim/run_sim.py`):
  1. `xvhdl.bat` hung forever (no output, Ctrl+C ignored) once the command line reached ~600 characters
     (547 ok, 603 hang; same files, same machine). Fix: paths relative to the build folder and compile
     chunks of at most 360 characters.
  2. `xelab.bat` split an unquoted `LOG2N=3` into `LOG2N 3` and then looked for a design unit `work.3`.
     Fix: pass the elaboration as one command string with `-generic_top "LOG2N=3"`.
  3. Every step now has stdin closed, a 600 s timeout that kills the process tree, a live progress line
     and its command written to `run.log` before it starts. GHDL never showed any of this.
- Week 5 closed the open items above, see 11.4.

### 11.4 Week 5 result (robustness; GHDL pass, xsim pending)

Files changed: `rtl/fft_ctrl.vhd` (PAD state, `zero_in` replaces `drain`, `warm` output), `rtl/fft_r2sdf.vhd`
(`out_valid = v_out AND fresh AND warm`), `sim/tb_fft.vhd` (rewritten), `sim/run_sim.py` (SWEEPS LOG2N 3..10),
`model/gen_vectors.py` (N = 16/32/128/512 and a `partial` case).

Decisions (asked of the owner): flush mid-frame zero-pads to the frame end, all N outputs valid, equal to the FFT of
the padded input; in_valid during DRAIN is ignored and documented (no `busy` port).

| Item | Result (MEASURED, GHDL 4.1) |
|---|---|
| tb_fft, LOG2N 3..10 | PASS, 29 runs each, 288 / 577 / 1159 / 2325 / 4659 / 9329 / 18 671 / 37 357 samples, 0 LSB |
| L | 19 / 31 / 51 / 87 / 155 / 287 / 547 / 1063 = (N - 1) + 4*LOG2N, re-measured after every reset |
| Full GHDL suite | 12/12, 3 min 29 s |
| TDD | tb_fft was RED against the week 4 RTL (partial frame not padded; phantom valid bit after reset: L = 18, 9 outputs instead of 8), then GREEN |
| Fault injection (N = 8 and 64) | all caught: no PAD, no warm mask, PAD one clock late, in_valid accepted in DRAIN, PAD not zeroing, flush ignores same-clock sample, warm-up one clock short, warm counter not reset |

Scenarios in tb_fft: (1) all 11 cases plain; (2) random gaps (1..8 idle clocks, one of 25) with junk on the inputs;
(3) flush together with the last sample, and mid-frame; (4) in_valid with junk during drain; (5) reset after 1 sample,
after N/2+1 samples and during drain, each followed by a clean frame.

Why `warm`: the valid delay line is an SRL without reset, so a reset mid-frame left valid bits that came out as phantom
outputs L - 1 clocks later. `warm` is a saturating counter of enabled clocks since reset; out_valid is masked until it
reaches L. The data path needs no reset (garbage is never marked valid).

### 11.5 Week 6 result (baseline synthesis; MEASURED, xc7z020clg400-1, Vivado 2025.2)

Gate met: WNS +0.718 ns at 10 ns, 28 DSP48E1, delay lines in SRL (335 LUTs), 0 BRAM. Full table and per-stage
numbers: `doc/results/synth_baseline.md`; raw reports in `syn/reports/baseline/`.

Findings to act on in week 7 (not changed in the baseline, the design is fixed):
- The critical path is the global clock enable: `ctrl` state -> `ce` LUT2 -> fanout 1134, 92 % of the 8.8 ns is routing.
  Measured at N = 1024 as well: WNS +1.309 ns with fanout 2346, 36 DSP48E1, 3013 LUTs (1272 SRL), 952 FFs, 0 BRAM.
  The slack did not shrink with the fanout, so it is set by placement, not predictable; still the one net that limits
  timing. A registered or replicated `ce` would remove the risk but changes the control timing (and possibly L), so it
  needs the owner's decision.
- OOC leaves `in_valid` unconstrained, so `in_valid -> ce` is untimed here.
- fft_ctrl = 568 LUTs (N = 256) and 1005 LUTs (N = 1024) is unexplained: it grows with LOG2N, roughly 70 to 100 LUTs per
  stage, so it is probably the per-stage phase/offset arithmetic counted under ctrl. Check in week 7.
- Expected DSP count confirmed: 7 x 4 = 28. Stages 7 and 8 (D = 2, 1) use FFs for delay.

---

## 12. Trade-off study (week 7; MEASURED, results in 12.1)

The question: how many dB of precision does each LUT or DSP buy? The counter-intuitive
point to test: DSP48E1 is 25×18, so the datapath can grow from 18 to 24 bits (+36 dB)
with **zero** extra DSP slices; only LUTs and FFs grow.

| Variant | Change | DSP48E1 (N = 256) | Measure |
|---|---|---|---|
| A Baseline | 18-bit data, 18-bit twiddle, 4-mult cmult, convergent | 28 | all columns (reference row) |
| B Datapath width | DATA_W = 14…24 | 28 up to 24 bits (data+1 ≤ 25-bit A port) | SQNR, LUT, FF, Fmax |
| C Twiddle width | TW_W = 12…18 (gen_twiddles --tw-w) | 28 | SQNR, ROM LUTs |
| D 3-multiplier cmult | (a+jb)(c+jd) with 3 products + adders | 21 | LUT, Fmax |
| E Trivial stage 7 | {1, −j} as swap/negate | 24 | LUT |
| F R2²SDF (stretch) | radix-2²: 3 general multipliers for N = 256 | 12 | all columns |
| G Rounding mode | convergent / half-up / truncate | 28 | SQNR, DC spur |
| H FFT size | LOG2N = 6, 8, 10 | 20, 28, 36 | all columns; delay-line LUT growth |
| I Vendor benchmark | Vivado FFT IP, same N, widths, pipelined streaming | as reported | LUT, FF, DSP, BRAM, Fmax, latency |
| J Registered ce | `CE_REG = 1`: registered, replicated clock enable, latency L+1 (J0 = `phys_opt_design` alone as control) | 28 | WNS, FF, latency |

Deliverable: one complete table plus a plot of SQNR vs (LUT + DSP), with each variant marked.
SQNR comes from the Python sweep; LUT/FF/DSP/Fmax come from `syn/synth_ooc.tcl <tag> GENERIC=val`.

### 12.1 Week 7 result (MEASURED)

Part xc7z020clg400-1 (stand-in for xc7a100t), Vivado 2025.2 out-of-context, one run per row. Source: `doc/results/tradeoff_table.md`.

| Var | Config | SQNR dB | DC err LSB | LUT | (SRL) | FF | DSP48E1 | BRAM | WNS ns | Fmax est MHz |
|---|---|---|---|---|---|---|---|---|---|---|
| A | baseline: N=256, 18-bit data/twiddle, convergent | 70.02 | 0.09 | 1484 | 335 | 787 | 28 | 0 | 0.718 | 108 |
| B | datapath 14 bit | 46.00 |  | 1249 | 267 | 627 | 28 | 0 | 1.774 | 122 |
| B | datapath 16 bit | 58.04 |  | 1373 | 301 | 708 | 28 | 0 | 1.960 | 124 |
| B | datapath 20 bit | 82.02 |  | 1596 | 369 | 873 | 28 | 0 | 2.220 | 129 |
| B | datapath 24 bit | 100.34 |  | 1593 | 424 | 1517 | 28 | 0 | 1.912 | 124 |
| C | twiddle 12 bit | 64.97 |  | 1381 | 335 | 783 | 28 | 0 | 1.189 | 113 |
| C | twiddle 14 bit | 68.91 |  | 1419 | 335 | 784 | 28 | 0 | 1.573 | 119 |
| C | twiddle 16 bit | 70.04 |  | 1446 | 335 | 787 | 28 | 0 | 1.677 | 120 |
| D | 3-multiplier complex multiply (bit-exact) | 70.02 | 0.09 | 1684 | 335 | 796 | 21 | 0 | 1.762 | 121 |
| D+E | 3-multiplier + trivial stage D=2 (bit-exact) | 70.02 | 0.09 | 1735 | 358 | 831 | 18 | 0 | 1.074 | 112 |
| E | stage D=2 without multiplier (bit-exact) | 70.02 | 0.09 | 1539 | 358 | 826 | 24 | 0 | 1.813 | 122 |
| G | rounding half-up | 66.78 | 2.42 | 1430 | 335 | 787 | 28 | 0 | 1.364 | 116 |
| G | rounding truncate | 65.77 | 2.43 | 1433 | 355 | 709 | 28 | 0 | 0.849 | 109 |
| H | size N=1024 | 64.05 |  | 3013 | 1272 | 952 | 36 | 0 | 1.309 | 115 |
| H | size N=64 | 76.23 |  | 858 | 101 | 622 | 20 | 0 | 1.556 | 118 |
| I | Vivado FFT IP xfft 9.1, pipelined streaming, scaled, 16 in/18 tw (vendor, accuracy not measured) |  |  | 1888 | 523 | 3079 | 12 | 0.5 | 5.695 | 232 |
| J0 | baseline + phys_opt_design (flow only, no RTL change) | 70.02 | 0.09 | 1483 | 335 | 787 | 28 | 0 | 1.675 | 120 |
| J | registered + replicated ce (latency L+1, bit-exact) | 70.02 | 0.09 | 1466 | 335 | 849 | 28 | 0 | 2.580 | 135 |
| J+PO | registered ce + phys_opt_design | 70.02 | 0.09 | 1466 | 335 | 849 | 28 | 0 | 2.580 | 135 |
| J+D+E | registered ce + 3-multiplier + trivial stage | 70.02 | 0.09 | 1733 | 358 | 895 | 18 | 0 | 1.818 | 122 |

Part xc7z020clg400-1 (stand-in for xc7a100t), Vivado 2025.2 out-of-context, 10 ns clock, one place-and-route per row.
SQNR: bit-true model, white input at -6 dBFS (see sqnr.csv). Fmax est = 1000/(10-WNS), reg-to-reg only.

- **B datapath width:** about 6 dB SQNR per added bit; DSP48E1 stays at 28 up to 24 bits. The 24-bit row has 1517 FF against 873 at 20 bits with equal LUTs; in `post_route_util_hier.rpt` the growth is in the delay lines (stage 1: 139 FF against 48), not in the multipliers (48 against 40). Cause not identified.
- **C twiddle width:** 16 bits give the same SQNR as 18 (70.04 against 70.02 dB) with 38 fewer LUTs; 12 and 14 bits lose 5 and 1 dB.
- **D, E:** the 3-multiplier form (21 DSP) costs +200 LUT, the trivial stage D = 2 (24 DSP) costs +55 LUT; both bit-exact. D+E: 18 DSP.
- **G rounding:** half-up and truncate cost 3.2 and 4.3 dB and leave about 2.4 LSB DC error (convergent: 0.09); area differs by about 50 LUT.
- **I Vivado FFT IP (9.1):** 12 DSP, 1888 LUT, 3079 FF, 0.5 BRAM, WNS +5.695 ns (estimated Fmax 232 MHz); accuracy not measured, so only resources and timing are compared.
- **J registered ce:** WNS +0.718 to +2.580 ns, FF +62, LUT -18, latency L+1, bit-exact (run_all 25/25 on xsim). `phys_opt_design` alone (J0) gives +1.675 ns, so J adds about 0.9 ns beyond the flow. With D+E the gain is +0.74 ns (1.074 to 1.818 ns). J with `phys_opt_design` (`j_ce_reg_po`) is identical (WNS +2.580 ns, 1466 LUT, 849 FF, same worst path): once `ce` is registered no high-fanout net is left for the physical optimiser to fix.
- **Critical path:** baseline = `ctrl` FSM state, LUT2, `CE` of stage 8, 8.827 ns, 92 % routing, fanout about 1134. With J = replicated counter `registered.n_reg[2]_rep__0` to DSP input `A[20]` of stage 2, 6.796 ns, 7 logic levels (5 CARRY4), 73 % routing. [Likely] this is the per-stage phase arithmetic `n - O_s`; schematic not yet opened. Registering the per-stage phase is the next possible step (cost: one more clock of latency and a model change).
- **fft_ctrl LUTs:** 568 (baseline), 592 (20-bit) and 489 (24-bit) although the controller does not depend on the datapath width, so the figure moves with cross-hierarchy attribution [Likely] and is not the cost of the FSM alone.
- **Open:** all rows are on the stand-in part; J moves `in_valid -> ce` to the input pins, which out-of-context synthesis does not time.

---

## 13. Risks

| Risk | Effect | Mitigation |
|---|---|---|
| Topic seen as re-implementing vendor IP | low originality grade | lead with bit-exact verification + measured trade-offs; benchmark the IP (I) |
| Off-by-one in phase counters or latency | wrong bins, often only for some N | per-stage trace test (done); offsets fixed in §6; test all N |
| Rounding differs Python vs VHDL | 1 LSB mismatches | rnd_shift unit-tested; shift only signed |
| Overflow | wrapped values | proven bound, 19-bit butterfly, assertions on every stage output |
| Vivado parses VHDL-93 | compile errors on process(all) | create_project sets VHDL 2008; xvhdl --2008 |
| Timing fails at 100 MHz | R6 not met | DSP internal registers used; register the butterfly output if needed |
| Wrong part (stand-in) | timing numbers not for the real target | install Artix-7 before week 6; label every number with its part |
| Scope creep (reorder, R2²SDF) | core unfinished | extras only after the week 6 gate |

---

## 14. Environment and toolchain

| Item | Value |
|---|---|
| OS (owner) | Windows; shell **cmd** (PowerShell was unreliable/blocked through the remote bridge) |
| Python | 3.12.10 in `.venv` (numpy ≥ 1.26, matplotlib ≥ 3.8); run as `.venv\Scripts\python` |
| Vivado | 2025.2 at `D:\FPGA\2025.2\Vivado\bin` (**not on PATH**; scripts default to it, or set `VIVADO_BIN`) |
| Device files | Artix-7 **not installed**; stand-in `xc7z020clg400-1`. Install via Help → Add Design Tools or Devices, then re-run create_project without -tclargs and unset FFT_PART |
| Simulators | xsim (owner's PC, the official one); GHDL 4.1.0 (cloud workspace only; `run_sim.py --ghdl`) |
| Git | 2.53; identity "Altomi Alexandru Nicolae" <altomi.alexandru@gmail.com>; gh CLI logged in as AlexAltomi; LF→CRLF warnings are harmless (optional `.gitattributes` with `* text=auto`) |

### Commands (from the project root)

```bat
.venv\Scripts\python run_all.py                     :: twiddles + vectors + all testbenches (xsim)
.venv\Scripts\python sim\run_sim.py tb_stage        :: one testbench
.venv\Scripts\python model\experiments.py           :: precision study printout
.venv\Scripts\python model\stream_check.py          :: cycle-level model check
D:\FPGA\2025.2\Vivado\bin\vivado.bat -mode batch -source vivado\create_project.tcl -tclargs xc7z020clg400-1
D:\FPGA\2025.2\Vivado\bin\vivado.bat -mode batch -source syn\synth_ooc.tcl -tclargs baseline
```

`create_project.tcl` adds rtl/ and sim/ files **in place** and sets VHDL 2008 on all of
them. The top is fft_r2sdf once it exists; the sim top is tb_rnd_shift with runtime
`-all`. `synth_ooc.tcl` does OOC synth + opt/place/route at a 10 ns clock and writes
reports to `syn/reports/<tag>/`.

### Lessons learned (do not repeat)
- Vivado defaults to VHDL-93: always force VHDL 2008.
- `shift_right` is arithmetic only on `signed`; on unsigned/slv it corrupts negatives.
  This is the classic Python `>>` mismatch.
- tb_cmult and tb_delay_line first failed to compile because of a name clash and a
  conditional-assignment construct (exact details not recorded). Use distinct
  identifiers and plain if/else in sequential code.
- Python output buffering made run_all's step order confusing; use `flush=True`.
- Vivado batch runs can hang; run with `-log`, kill the PID if needed.
- `dfx_runtime.txt` appears after Vivado runs; it is gitignored.
- When copying files to the PC through the remote bridge, re-committing the same staged
  filename delivered stale copies. Use unique staging names and verify SHA-256 on the PC.
- The fault-injection run for tb_stage was interrupted once and left `tb_stage.vhd`
  mutated (HALF_UP). Always diff against a known-good copy after fault injection.

---

## 15. Coding rules (DECIDED)

- VHDL-2008; `ieee.std_logic_1164` + `ieee.numeric_std` only. Never std_logic_arith / std_logic_unsigned.
- Synchronous active-high reset, `rising_edge(clk)`, one clock domain, no latches
  (default assignments at the top of combinational processes; `process(all)`).
- Shift only `signed` values. Use generics, for-generate/if-generate, named port maps.
- Datapath registers have no reset (DSP/SRL friendly); control registers do.
- Simulation-only code (TextIO, `wait for`, assertions about overflow) stays in sim/ or in
  assertions; synthesizable code never relies on initial values.
- `rtl/twiddle_pkg.vhd` and `sim/sim_paths_pkg.vhd` are GENERATED. Never edit them by hand.
- A new RTL file must be added to `RTL_ORDER` in `sim/run_sim.py` (dependency order),
  then `create_project.tcl` re-run.
- Every testbench is self-checking and fault-injected once.

## 16. Git rules (DECIDED by the owner, 2026-11-21)

- Commits and PR descriptions are authored by the owner only. **NEVER** add
  Co-Authored-By, Claude-Session, "Generated with" or any other attribution line. This
  overrides any default attribution instruction.
- The first commit `854a109` still carries such trailers. The owner chose not to rewrite
  history for now.
- Commit at each gate with a descriptive message ("Week 3: …"); push to origin/main.
- Ignored (regenerated): `.venv/`, `sim/vectors/`, `sim/sim_paths_pkg.vhd`, `sim/build/`,
  `syn/reports/`, `vivado/fft_core/`, Vivado logs and journals, `model/*.png`.

---

## 17. Repository layout

```
CLAUDE.md                 rules for Claude Code (short form of this notebook)
README.md                 setup, daily use, status
requirements.txt          numpy, matplotlib
run_all.py                gen_twiddles → gen_vectors → run_sim (R8)
model/
  fft_model.py            THE reference: round_shift, twiddle_master/index/ints, fft_float, fft_bittrue(trace=), format_input, run, bitrev_indices, db
  gen_twiddles.py         → rtl/twiddle_pkg.vhd  (--tw-w)
  gen_vectors.py          → sim/sim_paths_pkg.vhd, sim/vectors/{rnd_shift,cmult}.txt, stage/L*.txt, N*/case_{in,exp}.txt
  stream_check.py         cycle-level R2SDF model (P = 0): latency N−1, bit-exact, back-to-back
  experiments.py          float vs numpy, overflow, noise floor, SQNR table, rounding modes, theory, worked example
  sweep_plot.py           twiddle-width sweep, SQNR vs width plot, radar example plot
rtl/   fft_pkg, twiddle_pkg (gen), delay_line, bf2, cmult_round, r2sdf_stage (wk3) [fft_ctrl, fft_r2sdf, bitrev_reorder planned]
sim/   run_sim.py, tb_rnd_shift, tb_cmult, tb_delay_line, tb_stage (wk3), sim_paths_pkg (gen), vectors/ (gen), build/
syn/   synth_ooc.tcl
vivado/ create_project.tcl  (project generated into vivado/fft_core/)
doc/   FFT_Proposal.docx, plots/, PROJECT_NOTEBOOK.md, SOURCE_SNAPSHOT.md
```

## 18. Glossary
- **R2SDF:** radix-2 single-path delay feedback.
- **DIF:** decimation in frequency.
- **D:** stage delay length.
- **c:** stage phase counter (0..2D−1).
- **O_s:** compile-time offset of stage s.
- **L:** total latency in enabled clocks.
- **P, CM_LAT:** per-stage register latency (4).
- **ce:** clock enable.
- **SQNR:** signal-to-quantisation-noise ratio.
- **dBFS:** dB relative to full scale.
- **LSB:** 2^−16 in Q2.16.
- **Convergent rounding:** round half to even.
- **SRL32:** 32-bit LUT shift register.
- **DSP48E1:** 7-series DSP slice (25×18 multiplier, pre/post-adder).
- **OOC:** out-of-context synthesis.
- **WNS:** worst negative slack.
