import numpy as np
from fft_model import *

rng = np.random.default_rng(1)
out = {}

# 1. float model == numpy (algorithm + bit-reversal correctness)
for N in (8, 64, 256, 1024):
    x = rng.uniform(-1, 1, N) + 1j * rng.uniform(-1, 1, N)
    y = fft_float(x)[bitrev_indices(N)]
    err = np.max(np.abs(y - np.fft.fft(x) / N))
    print(f"[1] float DIF vs numpy N={N}: max err {err:.2e}")

# 2. overflow worst case: all samples at the corner (-1,-1) and alternating patterns
N = 256
for name, x in {
    "corner -1-1j const": np.full(N, -1 - 1j),
    "max +/- alternating": np.where(np.arange(N) % 2, 1, -1) * (1 - 2**-15) * (1 + 1j),
    "random +/-1 corners": rng.choice([-1, 1 - 2**-15], N) + 1j * rng.choice([-1, 1 - 2**-15], N),
}.items():
    xr, xi, _ = format_input(x)
    trace = []
    fft_bittrue(xr, xi, trace=trace)
    peak = max(max(np.abs(r).max(), np.abs(i).max()) for r, i in trace) / 2**16
    print(f"[2] {name}: no overflow, peak component {peak:.4f} (limit < 2.0)")

# 3. noise floor for a coherent complex tone (on-bin), per bin, dBFS
def tone_test(N, A=0.9, F=16, mode="convergent"):
    # off-bin tone (k = N/8 + 3.37): leakage exercises every butterfly, like a real radar beat
    k0 = N / 8 + 3.37
    n = np.arange(N)
    x = A * np.exp(2j * np.pi * k0 * n / N)
    y, ref = run(x, F=F, mode=mode)
    e = y - ref
    floor = np.mean(np.abs(e)**2)
    return db(floor), db(np.max(np.abs(ref))**2 / floor), np.max(np.abs(e)) * 2**F

for N in (64, 256, 1024):
    f, snr, mx = tone_test(N)
    print(f"[3] tone N={N}: noise floor {f:.1f} dBFS/bin, peak-bin SNR {snr:.1f} dB, max err {mx:.2f} LSB")

# 4. broadband (white) SQNR vs N and datapath width
def white_sqnr(N, F=16, mode="convergent", trials=20, a=np.sqrt(0.375)):
    num = den = 0.0
    for _ in range(trials):
        x = rng.uniform(-a, a, N) + 1j * rng.uniform(-a, a, N)    # sigma_x^2 = 0.25
        y, ref = run(x, F=F, mode=mode)
        num += np.sum(np.abs(ref)**2); den += np.sum(np.abs(y - ref)**2)
    return db(num / den)

print("[4] broadband SQNR (sigma_x^2 = 0.25), rows F (datapath W=F+2), cols N")
table = {}
for F in (14, 15, 16, 18, 20):
    row = [white_sqnr(N, F=F) for N in (64, 256, 1024)]
    table[F] = row
    print(f"    F={F:2d} W={F+2}: " + "  ".join(f"{v:6.1f}" for v in row))

# 5. rounding mode comparison: bias shows up in bin 0 (DC)
N = 256
for mode in ("convergent", "half_up", "truncate"):
    dc = []; tot = []
    for _ in range(50):
        x = rng.uniform(-0.6, 0.6, N) + 1j * rng.uniform(-0.6, 0.6, N)
        y, ref = run(x, mode=mode)
        e = y - ref
        dc.append(e[0]); tot.append(np.mean(np.abs(e[1:])**2))
    print(f"[5] {mode:10s}: mean DC error {np.abs(np.mean(dc))*2**16:6.2f} LSB, "
          f"other-bin floor {db(np.mean(tot)):.1f} dBFS, white SQNR {white_sqnr(N, mode=mode):.1f} dB")

# 6. theory check
q = 2.0**-16
print(f"[6] theory noise floor (q^2/3): {db(q**2/3):.1f} dBFS/bin")
for N in (64, 256, 1024):
    print(f"    theory white SQNR N={N}: {db(0.25 / (N * q**2 / 3)):.1f} dB")

# 7. worked example: stage 1, i = 1, a = 0.5, b = 0.25
wr, wi = twiddle_ints(256, 1)
a, b = 32768, 16384
print(f"[7] W_256^1 ints: ({wr[1]}, {wi[1]}); u = {round_shift(np.array([a+b]),1)[0]}, "
      f"v = ({round_shift(np.array([(a-b)*wr[1]]),17)[0]}, {round_shift(np.array([(a-b)*wi[1]]),17)[0]})")
print(f"    exact v = {0.25*np.exp(-2j*np.pi/256)/2:.6f}")
