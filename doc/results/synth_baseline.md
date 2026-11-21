# Baseline synthesis (variant A), week 6

Part: **xc7z020clg400-1** (stand-in for xc7a100tcsg324-1; Artix-7 files not installed). Vivado 2025.2,
out-of-context, synth + opt + place + route, clock 10.0 ns. Config: LOG2N = 8 (N = 256), convergent rounding.
Reports: `syn/reports/baseline/`.

| Metric | Result |
|---|---|
| WNS (setup) / WHS (hold) | +0.718 ns / +0.122 ns, 0 failing endpoints of 4362 |
| DSP48E1 | 28 (7 multiplying stages x 4 products; last stage none) |
| Slice LUTs | 1484 (1149 logic + 335 as shift register) |
| Slice registers | 787 |
| BRAM | 0 |
| Delay lines | SRL32 (SRLC32E 275 + SRL16E 114 cells); stages with D = 2 and 1 use flip-flops |

Per block (LUT / SRL-LUT / FF / DSP): stage1 219/152/74/4, stage2 126/76/74/4, stage3 86/38/74/4,
stage4 104/20/74/4, stage5 110/20/74/4, stage6 106/20/74/4, stage7 105/0/112/4, stage8 59/0/188/0,
fft_ctrl 568/0/41/0.

Critical path (92 % routing, 1 LUT level): `ctrl/FSM state -> zero_in -> LUT2 (ce) -> ce of every register`,
fanout 1134 on `ce`, 8.2 ns of net delay. Only +0.718 ns of margin comes from this one net.

Caveats:
- OOC: 35 inputs have no input delay and 46 outputs no output delay, so `in_valid -> ce` is NOT timed. In a real
  design that path adds the upstream clock-to-out and routing to the same fanout.
- fft_ctrl shows 568 LUTs, far more than a counter plus FSM needs. Not yet explained (likely logic that Vivado
  attributes to ctrl across the hierarchy, e.g. stage phase and position arithmetic). Check before the report.
- Numbers are for the xc7z020; do not quote them as xc7a100t.
