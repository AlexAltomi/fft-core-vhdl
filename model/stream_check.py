"""Cycle-level streaming model of the R2SDF pipeline (pipeline regs = 0).
Checks (a) bit-exact equality with fft_bittrue(), (b) latency = N - 1 samples,
(c) back-to-back frames with no gaps."""
import numpy as np
from collections import deque
from fft_model import *


class Stage:
    def __init__(self, N, s, F=16, TW_F=16, mode="convergent"):
        self.D = N >> s
        self.wr, self.wi = twiddle_ints(N, s, TW_F)
        self.fifo = deque([(0, 0)] * self.D)
        self.c = 0
        self.TW_F, self.mode = TW_F, mode

    def step(self, xr, xi):
        D, c = self.D, self.c
        rs = lambda v, k: int(round_shift(np.array([v], dtype=np.int64), k, self.mode)[0])
        if c < D:                                   # phase 0: fill, emit stored diff * W
            hr, hi = self.fifo.popleft()
            self.fifo.append((xr, xi))
            pr = hr * self.wr[c] - hi * self.wi[c]
            pi = hr * self.wi[c] + hi * self.wr[c]
            out = (rs(pr, self.TW_F + 1), rs(pi, self.TW_F + 1))
        else:                                       # phase 1: butterfly
            ar, ai = self.fifo.popleft()
            self.fifo.append((ar - xr, ai - xi))
            out = (rs(ar + xr, 1), rs(ai + xi, 1))
        self.c = (c + 1) % (2 * D)
        return out


def stream(frames, N):
    M = N.bit_length() - 1
    stages = [Stage(N, s) for s in range(1, M + 1)]
    # each stage starts counting when real data reaches it: stage s starts at sum(D_1..D_{s-1})
    starts = np.cumsum([0] + [N >> s for s in range(1, M)])
    x = np.concatenate(frames + [np.zeros(N, complex)])        # one flush frame
    xr_all, xi_all, _ = format_input(x)
    outs = []
    for t in range(len(x)):
        v = (int(xr_all[t]), int(xi_all[t]))
        for st, t0 in zip(stages, starts):
            if t >= t0:
                v = st.step(*v)
            else:
                v = (0, 0)
        outs.append(v)
    return np.array(outs)


rng = np.random.default_rng(7)
for N in (8, 16, 64, 256):
    frames = [rng.uniform(-1, 1, N) + 1j * rng.uniform(-1, 1, N) for _ in range(3)]
    o = stream(frames, N)
    L = N - 1
    ok = True
    for f, x in enumerate(frames):
        xr, xi, _ = format_input(x)
        er, ei = fft_bittrue(xr, xi)
        got = o[L + f * N: L + (f + 1) * N]
        ok &= np.array_equal(got[:, 0], er) and np.array_equal(got[:, 1], ei)
    print(f"N={N:4d}: 3 back-to-back frames, latency {L} samples, bit-exact vs block model: {ok}")
