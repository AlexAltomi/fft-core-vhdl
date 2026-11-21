"""tradeoff_sqnr.py - SQNR (and DC bias) of the bit-true model for trade-off variants B, C, G, H.

Writes doc/results/sqnr.csv. Run from the project root:  python model/tradeoff_sqnr.py
B uses the 18-bit twiddle of the hardware (a 24-bit twiddle does not fit the DSP48E1 18-bit B port).
Input: white complex noise, sigma_x^2 = 0.25 (-6 dBFS), 20 trials per point, seed 2026.
SQNR = sum|ref|^2 / sum|y - ref|^2 (broadband, all bins). DC error = |mean error of bin 0| in LSB of Q2.16
(50 trials, uniform +-0.6), the bias that separates the rounding modes.
"""
import csv, os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(__file__))
from fft_model import run, db

A = np.sqrt(0.375)
OUT = os.path.join(os.path.dirname(__file__), "..", "doc", "results", "sqnr.csv")


def sqnr(N, F=16, TW_F=16, mode="convergent", trials=20, seed=2026):
    rng = np.random.default_rng(seed + N)
    num = den = 0.0
    for _ in range(trials):
        x = rng.uniform(-A, A, N) + 1j * rng.uniform(-A, A, N)
        y, ref = run(x, F=F, TW_F=TW_F, mode=mode)
        num += np.sum(np.abs(ref) ** 2); den += np.sum(np.abs(y - ref) ** 2)
    return db(num / den)


def dc_error_lsb(N=256, mode="convergent", trials=50, seed=2026):
    rng = np.random.default_rng(seed + 1)
    e0 = []
    for _ in range(trials):
        x = rng.uniform(-0.6, 0.6, N) + 1j * rng.uniform(-0.6, 0.6, N)
        y, ref = run(x, mode=mode)
        e0.append((y - ref)[0])
    return abs(np.mean(e0)) * 2 ** 16


rows = []
def add(variant, param, value, N, s, dc=""):
    rows.append(dict(variant=variant, param=param, value=value, N=N, sqnr_db=f"{s:.2f}", dc_err_lsb=dc))
    print(f"{variant} {param}={value:<10} N={N:<5} SQNR {s:6.2f} dB  {('DC ' + format(dc, '.2f') + ' LSB') if dc != '' else ''}")

for N in (64, 256, 1024):                      # H: size (A is N = 256 row)
    add("H", "LOG2N", int(np.log2(N)), N, sqnr(N))
for mode in ("convergent", "half_up", "truncate"):   # G: rounding mode
    add("G", "RND_MODE", mode, 256, sqnr(256, mode=mode), dc_error_lsb(mode=mode))
for F in (12, 14, 15, 16, 18, 20, 22):         # B: datapath width W = F + 2, twiddle fixed at 18 bit (TW_F = 16)
    add("B", "DATA_W", F + 2, 256, sqnr(256, F=F, TW_F=16))   # a wider twiddle would not fit the 18-bit DSP48E1 port
for T in (10, 12, 14, 16):                     # C: twiddle width = TW_F + 2, datapath 18 bit
    add("C", "TW_W", T + 2, 256, sqnr(256, TW_F=T))

os.makedirs(os.path.dirname(OUT), exist_ok=True)
with open(OUT, "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=list(rows[0])); w.writeheader(); w.writerows(rows)
print("wrote", os.path.normpath(OUT))
