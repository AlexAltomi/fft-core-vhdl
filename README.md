# Fixed-point R2SDF FFT core in VHDL

Streaming radix-2 single-path delay feedback FFT, N = 256 by default (8 to 1024),
16-bit Q1.15 input, 18-bit Q2.16 datapath, verified bit-exactly against a Python model.
Target: xc7a100tcsg324-1 (Nexys 4 DDR part), simulation + synthesis only, no board.
Full proposal: `doc/FFT_Proposal.docx` (add the file from the proposal doc).
Project notes: `doc/PROJECT_NOTEBOOK.md`; every source file verbatim: `doc/SOURCE_SNAPSHOT.md`.

## Layout

```
model/    Python golden model, generators, analysis
  fft_model.py      bit-true + float models (THE reference)
  gen_twiddles.py   -> rtl/twiddle_pkg.vhd
  gen_vectors.py    -> sim/vectors/, sim/sim_paths_pkg.vhd
  stream_check.py   cycle-level R2SDF model, checks latency and ordering
  experiments.py    overflow, noise floor, SQNR, rounding-mode checks
  sweep_plot.py     SQNR vs width sweep + plots
rtl/      synthesizable VHDL-2008 (fft_pkg, twiddle_pkg, ... fft_r2sdf)
sim/      self-checking testbenches, run_sim.py, generated vectors
syn/      synth_ooc.tcl (out-of-context synthesis + implementation, reports)
vivado/   create_project.tcl (project is generated into vivado/fft_core/)
doc/      proposal, plots, report
run_all.py  regenerate everything + run all testbenches
```

## Setup (once)

```bat
cd D:\UNI\YEAR_4\SEM1\VHDL\project
python -m venv .venv
.venv\Scripts\activate
python -m pip install -r requirements.txt
```

Vivado 2025.2 lives in `D:\FPGA\2025.2\Vivado\bin` (not on PATH). The scripts use that
path by default; set `VIVADO_BIN` if it moves.

## Daily use

```bat
.venv\Scripts\activate
python run_all.py                       :: twiddles + vectors + all testbenches (xsim)
python sim\run_sim.py tb_rnd_shift      :: one testbench
D:\FPGA\2025.2\Vivado\bin\vivado.bat -mode batch -source vivado\create_project.tcl -tclargs xc7z020clg400-1
```

**Device files:** this Vivado install has no Artix-7 parts, so the project uses the
stand-in `xc7z020clg400-1` (Zynq-7020 programmable logic is Artix-7 fabric). To use the
real target, add Artix-7 via *Help > Add Design Tools or Devices*, then re-run
`create_project.tcl` without `-tclargs`. For synthesis set `FFT_PART` the same way.

Open `vivado\fft_core\fft_core.xpr` in the GUI for waveforms. Re-run
`create_project.tcl` after adding a new .vhd file, and add the file to
`RTL_ORDER` in `sim/run_sim.py` (dependency order).

## Pass criterion

VHDL output must equal the bit-true Python model with **0 LSB difference**.
Precision against floating point is measured separately (SQNR), never by tolerance.

## Status

- [x] Python bit-true model, cycle-level check, precision study
- [x] fft_pkg (rounding, bitrev) + tb_rnd_shift, 3 243 vectors
- [x] cmult_round, bf2, delay_line + unit tests (week 2): tb_cmult 10 060 products x 3
      rounding modes with ce stalls; tb_delay_line depths 1/2/5/128. Synthesis check on
      xc7z020: cmult_round = 4 DSP48E1, WNS +5.8 ns at 100 MHz; delay_line 128 x 38 = 152 SRL32
- [x] r2sdf_stage + tb_stage (week 3): all 10 stage sizes (D = 1..512), 51 200 samples, 0 LSB
      difference vs the bit-true model (xsim)
- [x] fft_ctrl + fft_r2sdf + tb_fft (week 4): xsim pass at N = 8, 64, 256, 1024 (10 cases each,
      0 LSB difference vs the bit-true model, measured L = 19, 87, 287, 1063 = (N-1) + 4*LOG2N)
- [x] robustness (week 5): tb_fft for N = 8..1024 (all 8 sizes), 29 runs each: random in_valid gaps with junk
      inputs, back-to-back frames, flush mid-frame (zero-padded), in_valid during drain ignored, reset mid-frame
      and during drain; 0 LSB difference (GHDL; xsim run_all to confirm)
- [x] baseline synthesis (week 6), xc7z020 stand-in, 100 MHz: WNS +0.718 ns, 28 DSP48E1, 1484 LUT
      (335 as SRL), 787 FF, 0 BRAM (N = 1024: WNS +1.309 ns, 36 DSP48E1, 3013 LUT); critical path is the clock-enable fanout (`doc/results/synth_baseline.md`)
- [x] trade-off study (week 7), xc7z020 stand-in: variants A-J measured (`doc/results/tradeoff_table.md`,
      `doc/plots/sqnr_vs_cost.png`); registered clock enable (J) raises WNS from +0.718 to +2.580 ns for +62 FF and
      latency L+1; run_all 25/25 on xsim (2026-12-06)
- [ ] report and presentation (week 8)

## Git flow

One short branch per week (`week5-robust`), merged into `main` with `git merge --no-ff`, tagged
at each gate (`week3`, `week4`, ...). Run `python run_all.py` before every commit. Commits are
authored by the owner only. After cloning, install the hook once:
`copy scripts\commit-msg .git\hooks\commit-msg` (it strips AI attribution lines).
Numbers for the report live in `doc/results/`.
