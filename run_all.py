"""
run_all.py - one command for the whole regression (requirement R8):
  1. regenerate rtl/twiddle_pkg.vhd and all test vectors from the Python model
  2. compile and run every sim/tb_*.vhd (Vivado xsim, or GHDL with --ghdl)

Usage (from the project root, venv active):  python run_all.py  [--ghdl]
Exit code 0 = everything passed.
"""
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
py = sys.executable
steps = [
    [py, str(ROOT / "model" / "gen_twiddles.py")],
    [py, str(ROOT / "model" / "gen_vectors.py")],
    [py, str(ROOT / "sim" / "run_sim.py"), *sys.argv[1:]],
]
for cmd in steps:
    print(f"\n== {' '.join(Path(c).name if i < 2 else c for i, c in enumerate(cmd))}", flush=True)
    if subprocess.run(cmd, cwd=ROOT).returncode != 0:
        sys.exit(1)
