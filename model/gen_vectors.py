"""
gen_vectors.py - writes test vectors for the VHDL testbenches into sim/vectors/.

  sim/sim_paths_pkg.vhd              VEC_DIR constant (absolute path of sim/vectors)
  sim/vectors/rnd_shift.txt          unit test for fft_pkg.rnd_shift (tb_rnd_shift)
      line format:  <v: 10 hex digits, 40-bit two's complement> <k> <mode> <expected: 10 hex>
      mode 0 = CONVERGENT, 1 = HALF_UP, 2 = TRUNCATE  (same order as rnd_mode_t)

  sim/vectors/cmult.txt              unit test for cmult_round (tb_cmult), decimal integers:
      y_re y_im w_re w_im  z_re z_im (CONVERGENT)  z_re z_im (HALF_UP)  z_re z_im (TRUNCATE)

  sim/vectors/stage/L<k>.txt         per-stage test for r2sdf_stage (tb_stage), D = 2**k, k = 0..9:
      in_re in_im exp_re exp_im   (stage input and model stage output, Q2.16 integers)

  sim/vectors/N<N>/<case>_in.txt     FFT input, one sample per line: "re im" (Q1.15 integers)
  sim/vectors/N<N>/<case>_exp.txt    bit-true output in HARDWARE ORDER (bit-reversed),
                                     one line per sample: "re im" (Q2.16 integers)

Usage:  python model/gen_vectors.py              (N = 8, 64, 256, 1024, then 16, 32, 128, 512)
        python model/gen_vectors.py --n 8 256
"""
import argparse
from pathlib import Path
import numpy as np
from fft_model import round_shift, fft_bittrue, twiddle_master

ROOT = Path(__file__).resolve().parent.parent
VEC = ROOT / "sim" / "vectors"
MODES = ["convergent", "half_up", "truncate"]
IN_F, F = 15, 16
TW_F = 16        # twiddle fraction bits (TW_W - 2); --tw-w changes it for the width study


def hex40(v):
    return f"{int(v) & ((1 << 40) - 1):010X}"


def gen_rnd_shift(rng, count=3000):
    lines = []
    # random 38-bit values (the widest product sum in the datapath), k = 1 and 17
    for _ in range(count):
        v = int(rng.integers(-(1 << 37), 1 << 37))
        k = int(rng.choice([1, 17]))
        m = int(rng.integers(0, 3))
        e = round_shift(np.array([v], dtype=np.int64), k, MODES[m])[0]
        lines.append(f"{hex40(v)} {k} {m} {hex40(e)}")
    # exact ties and near-ties, positive and negative, odd and even quotients
    for k in (1, 2, 17):
        for q in (-3, -2, -1, 0, 1, 2, 3, 12345, -12345):
            for off in (-1, 0, 1):
                v = (q << k) + (1 << (k - 1)) + off
                for m in range(3):
                    e = round_shift(np.array([v], dtype=np.int64), k, MODES[m])[0]
                    lines.append(f"{hex40(v)} {k} {m} {hex40(e)}")
    return lines


def gen_cmult(rng, count=10000, tw_f=16):
    """Vectors for tb_cmult: y (Q3.16, 19 bit) x w (master-table twiddle or 1.0, Q2.16),
    expected z = round_shift(y*w, tw_f+1) for CONVERGENT, HALF_UP, TRUNCATE.
    |y| <= 2*sqrt(2) as in the datapath (a - b with |a|, |b| <= sqrt(2))."""
    wr_t, wi_t = twiddle_master(tw_f)
    one = 1 << tw_f
    rows = []

    def add(yr, yi, wr, wi):
        pr = np.array([yr * wr - yi * wi], dtype=np.int64)
        pi = np.array([yr * wi + yi * wr], dtype=np.int64)
        z = []
        for m in MODES:
            z += [round_shift(pr, tw_f + 1, m)[0], round_shift(pi, tw_f + 1, m)[0]]
        rows.append(" ".join(str(int(v)) for v in (yr, yi, wr, wi, *z)))

    # corner cases: extreme magnitudes on both axes and the diagonals, with w = 1, -j, table ends
    lim = int(2 * np.sqrt(2) * one) - 1
    corners = [(lim, 0), (-lim, 0), (0, lim), (0, -lim),
               (int(2 * one) - 1, int(2 * one) - 1), (-2 * one, -2 * one),
               (1, 1), (-1, -1), (1, -1), (0, 0)]
    for yr, yi in corners:
        for idx in (0, 1, 255, 256, 511):
            add(yr, yi, int(wr_t[idx]), int(wi_t[idx]))
        add(yr, yi, one, 0)
    # random: 30 % with w = 1.0 (butterfly phase, many exact ties), 70 % table twiddles
    for _ in range(count):
        rad = rng.uniform(0, 2 * np.sqrt(2)) * one
        ang = rng.uniform(0, 2 * np.pi)
        yr, yi = int(rad * np.cos(ang)), int(rad * np.sin(ang))
        if rng.random() < 0.3:
            add(yr, yi, one, 0)
        else:
            idx = int(rng.integers(0, len(wr_t)))
            add(yr, yi, int(wr_t[idx]), int(wi_t[idx]))
    return rows


def align(q):
    """Q1.IN_F integers -> Q2.F datapath: shift left, or one rounding when the datapath is narrower
    (same as model format_input; the core does it with rnd_shift, convergent)."""
    return q << (F - IN_F) if F >= IN_F else round_shift(q, IN_F - F)


def quant_in(x):
    lim = 1 << IN_F
    qr = np.clip(np.round(x.real * lim), -lim, lim - 1).astype(np.int64)
    qi = np.clip(np.round(x.imag * lim), -lim, lim - 1).astype(np.int64)
    return qr, qi


def cases(N, rng):
    n = np.arange(N)
    one = 1 - 2 ** -IN_F
    c = {
        "impulse": np.where(n == 0, one, 0).astype(complex),
        "dc": np.full(N, 0.5 + 0j),
        "tone_on": 0.9 * np.exp(2j * np.pi * (N // 8) * n / N),
        "tone_off": 0.9 * np.exp(2j * np.pi * (N / 8 + 3.37) * n / N),
        "fmcw": (0.40 * np.cos(2 * np.pi * (0.080 * N) * n / N)
                 + 0.15 * np.cos(2 * np.pi * (0.186 * N) * n / N + 1)
                 + 0.03 * np.cos(2 * np.pi * (0.352 * N) * n / N + 2)) * np.hanning(N) + 0j,
        "white": rng.uniform(-0.61, 0.61, N) + 1j * rng.uniform(-0.61, 0.61, N),
        "corners": rng.choice([-1, one], N) + 1j * rng.choice([-1, one], N),
        "nyquist": np.where(n % 2, -1, one) + 0j,
        "zeros": np.zeros(N, complex),
    }
    # three back-to-back random frames in one file (streaming / control tests)
    c["stream3"] = rng.uniform(-1, 1, 3 * N) + 1j * rng.uniform(-1, 1, 3 * N)
    return c


def gen_stage_vectors(seed, N=1024, frames=("white", "corners", "tone_off", "fmcw", "impulse")):
    """Per-stage vectors for tb_stage: sim/vectors/stage/L<k>.txt, k = log2(D) = 0..9.
    An r2sdf_stage depends on D only (twiddle index i * 2**(9-k)), so the N = 1024 trace
    covers every k exactly once (stage s = 10 - k). Frames are concatenated back to back.
    line format:  in_re in_im  exp_re exp_im
      in  = stage input sample n of the concatenated stream (Q2.16 integers)
      exp = fft_bittrue(trace) stage output at the same index n (model order, i.e. the
            hardware stream delayed by D; the testbench applies that D + 3 offset)"""
    rng = np.random.default_rng(seed)
    d = VEC / "stage"
    d.mkdir(parents=True, exist_ok=True)
    cs = cases(N, rng)
    M = N.bit_length() - 1
    ins = {s: ([], []) for s in range(1, M + 1)}
    exps = {s: ([], []) for s in range(1, M + 1)}
    for name in frames:
        qr, qi = quant_in(cs[name])
        xr, xi = qr << (F - IN_F), qi << (F - IN_F)
        tr = []
        fft_bittrue(xr, xi, trace=tr)
        for s in range(1, M + 1):
            src = (xr, xi) if s == 1 else tr[s - 2]
            ins[s][0].append(src[0]); ins[s][1].append(src[1])
            exps[s][0].append(tr[s - 1][0]); exps[s][1].append(tr[s - 1][1])
    for s in range(1, M + 1):
        ir, ii = np.concatenate(ins[s][0]), np.concatenate(ins[s][1])
        er, ei = np.concatenate(exps[s][0]), np.concatenate(exps[s][1])
        k = M - s
        (d / f"L{k}.txt").write_text(
            "\n".join(f"{a} {b} {c} {e}" for a, b, c, e in zip(ir, ii, er, ei)) + "\n",
            newline="\n")
    return M, len(frames) * N


def write_fft_case(d, name, x, N):
    qr, qi = quant_in(x)
    exp = []
    for f in range(len(x) // N):
        sl = slice(f * N, (f + 1) * N)
        yr, yi = fft_bittrue(align(qr[sl]), align(qi[sl]), F=F, TW_F=TW_F)
        exp += [f"{a} {b}" for a, b in zip(yr, yi)]
    (d / f"{name}_in.txt").write_text("\n".join(f"{a} {b}" for a, b in zip(qr, qi)) + "\n", newline="\n")
    (d / f"{name}_exp.txt").write_text("\n".join(exp) + "\n", newline="\n")


def write_partial_case(d, N, seed):
    """'partial': one full random frame, then a frame that stops after P = 5N/8 samples.
    flush mid-frame zero-pads that frame to N samples, so the expected output is 2 * N lines
    (the second frame is the FFT of the zero-padded input) while the input has N + P lines."""
    rng = np.random.default_rng(seed + 7 * N)
    P = (5 * N) // 8
    x = rng.uniform(-1, 1, N + P) + 1j * rng.uniform(-1, 1, N + P)
    qr, qi = quant_in(x)
    zr, zi = np.concatenate([qr, np.zeros(N - P, np.int64)]), np.concatenate([qi, np.zeros(N - P, np.int64)])
    exp = []
    for f in range(2):
        sl = slice(f * N, (f + 1) * N)
        yr, yi = fft_bittrue(align(zr[sl]), align(zi[sl]), F=F, TW_F=TW_F)
        exp += [f"{a} {b}" for a, b in zip(yr, yi)]
    (d / "partial_in.txt").write_text("\n".join(f"{a} {b}" for a, b in zip(qr, qi)) + "\n", newline="\n")
    (d / "partial_exp.txt").write_text("\n".join(exp) + "\n", newline="\n")


def main():
    global VEC, TW_F, F
    ap = argparse.ArgumentParser()
    # first four keep the random stream (and therefore the vectors) of weeks 1-4 unchanged
    ap.add_argument("--n", type=int, nargs="+", default=[8, 64, 256, 1024, 16, 32, 128, 512])
    ap.add_argument("--seed", type=int, default=2026)
    # width study (sim/run_variant.py): own twiddle width, own output folders, FFT cases only
    ap.add_argument("--tw-w", type=int, default=18, help="twiddle width, format Q2.(TW_W-2)")
    ap.add_argument("--data-w", type=int, default=18, help="datapath width, format Q2.(DATA_W-2) (variant B)")
    ap.add_argument("--vec-dir", default=str(VEC))
    ap.add_argument("--paths-out", default=str(ROOT / "sim" / "sim_paths_pkg.vhd"))
    ap.add_argument("--fft-only", action="store_true", help="skip the rnd_shift, cmult and stage vectors")
    a = ap.parse_args()
    VEC = Path(a.vec_dir).resolve()
    TW_F = a.tw_w - 2
    F = a.data_w - 2
    rng = np.random.default_rng(a.seed)
    VEC.mkdir(parents=True, exist_ok=True)
    # Absolute vector path for the testbenches (works from xsim CLI and the Vivado GUI alike)
    Path(a.paths_out).write_text(
        "-- sim_paths_pkg.vhd - GENERATED by model/gen_vectors.py. DO NOT EDIT. Machine-specific.\n"
        "package sim_paths_pkg is\n"
        f"  constant VEC_DIR : string := \"{VEC.as_posix()}\";\n"
        "end package sim_paths_pkg;\n", newline="\n")
    if not a.fft_only:
        rs = gen_rnd_shift(rng)
        (VEC / "rnd_shift.txt").write_text("\n".join(rs) + "\n", newline="\n")
        print(f"rnd_shift.txt: {len(rs)} vectors")
        cm = gen_cmult(rng)
        (VEC / "cmult.txt").write_text("\n".join(cm) + "\n", newline="\n")
        print(f"cmult.txt: {len(cm)} vectors")
        M, cnt = gen_stage_vectors(a.seed + 1)
        print(f"stage/L0..L{M - 1}.txt: {cnt} samples each")
    for N in a.n:
        d = VEC / f"N{N}"
        d.mkdir(exist_ok=True)
        cs = cases(N, rng)
        for name, x in cs.items():
            write_fft_case(d, name, x, N)
        write_partial_case(d, N, a.seed)
        print(f"N{N}: {len(cs) + 1} cases -> {d}")


if __name__ == "__main__":
    main()
