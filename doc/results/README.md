# Results

One short markdown file per synthesis or SQNR run, named by tag (for example `baseline.md`).
Each file records the commit, part, Vivado version, generics, command and the numbers.
The report and slides quote only these files. Raw Vivado reports stay in `syn/reports/` (not committed).

Template:

| Field | Value |
| --- | --- |
| Commit | short hash, clean tree |
| Part | xc7a100tcsg324-1 (or the stand-in, labelled) |
| Vivado | 2025.2 |
| Generics | LOG2N=8 DATA_W=18 TW_W=18 RND_MODE=CONVERGENT |
| Command | the exact command line |
| WNS post-route | ... ns at 10 ns |
| LUT / FF / DSP48E1 / BRAM | ... |
| SQNR (Python, seed ...) | ... dB measured, ... dB theory |
