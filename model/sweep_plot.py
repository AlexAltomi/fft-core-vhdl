import numpy as np, matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from fft_model import *

rng = np.random.default_rng(3)
a = np.sqrt(0.375)   # sigma_x^2 = 0.25 (-6 dBFS)

def sqnr(N, F, TW_F, trials=12):
    num = den = 0.0
    for _ in range(trials):
        x = rng.uniform(-a, a, N) + 1j * rng.uniform(-a, a, N)
        y, ref = run(x, F=F, TW_F=TW_F)
        num += np.sum(np.abs(ref)**2); den += np.sum(np.abs(y - ref)**2)
    return db(num / den)

print("Twiddle width sweep, N=256, F=16 (datapath 18 bit):")
for T in (10, 12, 14, 16, 18):
    print(f"  TW_F={T:2d} (twiddle {T+2} bit): {sqnr(256, 16, T):.1f} dB")

Fs = [12, 14, 16, 18, 20, 22]
fig, ax = plt.subplots(figsize=(7, 4.2))
for N in (64, 256, 1024):
    meas = [sqnr(N, F, max(F, 16)) for F in Fs]
    theo = [db(0.25 / (N * (2.0**-F)**2 / 3)) for F in Fs]
    l, = ax.plot([F + 2 for F in Fs], meas, "o-", label=f"N={N} measured")
    ax.plot([F + 2 for F in Fs], theo, "--", color=l.get_color(), alpha=0.6, label=f"N={N} theory")
    print(f"N={N}: " + ", ".join(f"W={F+2}:{m:.1f}" for F, m in zip(Fs, meas)))
ax.set_xlabel("Datapath width W (bits, format Q2.(W-2))")
ax.set_ylabel("Broadband SQNR (dB), input at -6 dBFS")
ax.set_title("R2SDF FFT: SQNR vs datapath width (bit-true model)")
ax.grid(alpha=0.3); ax.legend(fontsize=8, ncol=2)
fig.tight_layout(); fig.savefig("sqnr_vs_width.png", dpi=150)

# Radar-style example: real beat signal, 3 targets + noise, Hann window, N=256
N = 256; n = np.arange(N)
beat = (0.40*np.cos(2*np.pi*20.3*n/N) + 0.15*np.cos(2*np.pi*47.6*n/N + 1)
        + 0.03*np.cos(2*np.pi*90.2*n/N + 2) + 1e-4*rng.standard_normal(N))
x = beat * np.hanning(N)
y, ref = run(x.astype(complex))
fig, ax = plt.subplots(figsize=(7, 3.6))
k = np.arange(N // 2)
ax.plot(k, 20*np.log10(np.abs(ref[:N//2]) + 1e-12), label="float reference", lw=2, alpha=0.6)
ax.plot(k, 20*np.log10(np.abs(y[:N//2]) + 1e-12), label="fixed-point core (bit-true)", lw=1)
ax.plot(k, 20*np.log10(np.abs(y - ref)[:N//2] + 1e-12), label="error", lw=0.8)
ax.set_xlabel("Range bin k"); ax.set_ylabel("dBFS"); ax.set_ylim(-150, 0)
ax.set_title("Simulated FMCW beat signal (3 targets), N = 256")
ax.grid(alpha=0.3); ax.legend(fontsize=8)
fig.tight_layout(); fig.savefig("radar_example.png", dpi=150)
print("radar example SQNR:", round(db(np.sum(np.abs(ref)**2) / np.sum(np.abs(y-ref)**2)), 1))
