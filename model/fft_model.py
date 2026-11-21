"""
fft_model.py - Golden models for the R2SDF fixed-point FFT core.

Two models of the same radix-2 decimation-in-frequency (DIF) FFT:
  * fft_float()   : floating-point reference, same algorithm, checked against numpy
  * fft_bittrue() : integer, bit-exact model of the VHDL datapath (same widths,
                    same rounding, same twiddle integers). The VHDL output must
                    match this model with ZERO LSB difference.

Number formats (defaults):
  input    : Q1.15, 16-bit signed   (IN_W=16, IN_F=15)
  datapath : Q2.16, 18-bit signed   (F=16, W=F+2)   1 guard bit
  twiddle  : Q2.16, 18-bit signed   (TW_F=16)       +1.0 exactly representable
  output   : Q2.16, 18-bit, value = X[k] / N, BIT-REVERSED order

Per stage: u = round((a+b)/2),  v = round((a-b)*W/2)  - one rounding per output.
"""
import numpy as np


# ----------------------------------------------------------------- helpers
def bitrev_indices(N):
    M = N.bit_length() - 1
    return np.array([int(format(k, f"0{M}b")[::-1], 2) for k in range(N)])


def round_shift(v, k, mode="convergent"):
    """Integer divide by 2**k with rounding. v is an int64 numpy array."""
    if k == 0:
        return v.copy()
    q = v >> k                      # floor division (arithmetic shift)
    if mode == "truncate":
        return q
    r = v - (q << k)                # remainder in [0, 2**k)
    half = 1 << (k - 1)
    if mode == "half_up":
        return q + (r >= half)
    if mode == "convergent":        # round half to even
        return q + ((r > half) | ((r == half) & ((q & 1) == 1)))
    raise ValueError(mode)


NMAX = 1024   # largest supported FFT; all twiddles come from one master table


def twiddle_master(TW_F=16):
    """Master table W_NMAX^i, i = 0..NMAX/2-1, as integers in Q2.TW_F.
    gen_twiddles.py writes exactly these integers into rtl/twiddle_pkg.vhd."""
    i = np.arange(NMAX // 2)
    w = np.exp(-2j * np.pi * i / NMAX)
    wr = np.round(w.real * (1 << TW_F)).astype(np.int64)   # numpy round = half-even
    wi = np.round(w.imag * (1 << TW_F)).astype(np.int64)
    return wr, wi


def twiddle_index(N, s):
    """Master-table index of W_N^(i*2^(s-1)) for stage s (1-based), i = 0..D-1."""
    D = N >> s
    return np.arange(D) * (1 << (s - 1)) * (NMAX // N)


def twiddle_ints(N, s, TW_F=16):
    """Integer twiddles for stage s (1-based): W_N^(i*2^(s-1)), i = 0..D-1."""
    if N > NMAX:
        raise ValueError(f"N={N} exceeds NMAX={NMAX}")
    wr, wi = twiddle_master(TW_F)
    idx = twiddle_index(N, s)
    return wr[idx], wi[idx]


# ----------------------------------------------------------------- float model
def fft_float(x):
    """Radix-2 DIF, scaled by 1/2 per stage -> X/N, output in bit-reversed order."""
    N = len(x)
    M = N.bit_length() - 1
    y = x.astype(complex).copy()
    for s in range(1, M + 1):
        D = N >> s
        b = y.reshape(-1, 2, D)
        a_, b_ = b[:, 0, :], b[:, 1, :]
        w = np.exp(-2j * np.pi * np.arange(D) * (1 << (s - 1)) / N)
        u = (a_ + b_) / 2
        v = (a_ - b_) * w / 2
        y = np.stack([u, v], axis=1).reshape(-1)
    return y


# ----------------------------------------------------------------- bit-true model
def fft_bittrue(xr, xi, F=16, TW_F=16, mode="convergent", check=True, trace=None):
    """xr, xi: int64 arrays already in Q2.F. Returns (yr, yi) Q2.F, bit-reversed."""
    N = len(xr)
    M = N.bit_length() - 1
    W = F + 2
    lo, hi = -(1 << (W - 1)), (1 << (W - 1)) - 1
    re, im = xr.astype(np.int64).copy(), xi.astype(np.int64).copy()
    for s in range(1, M + 1):
        D = N >> s
        R, I = re.reshape(-1, 2, D), im.reshape(-1, 2, D)
        ar, br, ai, bi = R[:, 0, :], R[:, 1, :], I[:, 0, :], I[:, 1, :]
        sr, si = ar + br, ai + bi          # W+1 bits
        dr, di = ar - br, ai - bi          # W+1 bits (stored in the delay line)
        wr, wi = twiddle_ints(N, s, TW_F)
        # upper output: multiply by exactly 1.0 == shift by 1 with the same rounding
        ur, ui = round_shift(sr, 1, mode), round_shift(si, 1, mode)
        # lower output: complex multiply, then one rounding (drop TW_F + 1 bits)
        pr = dr * wr - di * wi
        pi = dr * wi + di * wr
        vr, vi = round_shift(pr, TW_F + 1, mode), round_shift(pi, TW_F + 1, mode)
        re = np.stack([ur, vr], axis=1).reshape(-1)
        im = np.stack([ui, vi], axis=1).reshape(-1)
        if check:
            for name, arr in (("re", re), ("im", im)):
                if arr.min() < lo or arr.max() > hi:
                    raise OverflowError(f"stage {s} {name} out of {W}-bit range")
        if trace is not None:
            trace.append((re.copy(), im.copy()))
    return re, im


def format_input(x, IN_F=15, F=16):
    """Quantise complex float input to Q1.IN_F ints, then align to Q2.F."""
    lim = (1 << IN_F)
    qr = np.clip(np.round(x.real * lim), -lim, lim - 1).astype(np.int64)
    qi = np.clip(np.round(x.imag * lim), -lim, lim - 1).astype(np.int64)
    if F >= IN_F:
        return qr << (F - IN_F), qi << (F - IN_F), (qr + 1j * qi) / lim
    sr, si = round_shift(qr, IN_F - F), round_shift(qi, IN_F - F)   # narrower datapath
    return sr, si, (sr + 1j * si) / (1 << F)


def run(x, F=16, TW_F=16, mode="convergent"):
    """Returns natural-order fixed output, float reference of the quantised input."""
    N = len(x)
    xr, xi, xq = format_input(x, F=F)
    yr, yi = fft_bittrue(xr, xi, F=F, TW_F=TW_F, mode=mode)
    br = bitrev_indices(N)
    y = (yr + 1j * yi)[br] / (1 << F)          # natural order: X[k] = y_br[bitrev(k)]
    ref = np.fft.fft(xq) / N
    return y, ref


def db(p):
    return 10 * np.log10(p)
