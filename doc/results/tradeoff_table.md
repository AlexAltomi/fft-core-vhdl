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
