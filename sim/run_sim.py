"""
run_sim.py - compile and run the self-checking VHDL testbenches.

Usage (from the project root, venv active):
  python sim/run_sim.py                    all sim/tb_*.vhd with Vivado xsim
  python sim/run_sim.py tb_rnd_shift       one testbench
  python sim/run_sim.py --ghdl             use GHDL instead of xsim (if installed)

Vivado is found via the VIVADO_BIN environment variable, else xvhdl on PATH,
else D:/FPGA/2025.2/Vivado/bin. Build output and logs go to sim/build/<tb>/.
A testbench passes only if it prints "PASS" and nothing reports an error or failure.
Exit code 0 = every testbench passed.
"""
import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RTL, SIM = ROOT / "rtl", ROOT / "sim"
BUILD = SIM / "build"
DEFAULT_VIVADO_BIN = r"D:\FPGA\2025.2\Vivado\bin"

# Analysis order matters in VHDL. Packages first, then leaf modules before the
# modules that instantiate them. ADD NEW RTL FILES HERE as they are written.
RTL_ORDER = [
    "fft_pkg.vhd",
    "twiddle_pkg.vhd",
    "delay_line.vhd",
    "bf2.vhd",
    "cmult_round.vhd",
    "r2sdf_stage.vhd",
    "fft_ctrl.vhd",
    "fft_r2sdf.vhd",
    "bitrev_reorder.vhd",
]
SIM_PKGS = ["sim_paths_pkg.vhd"]
BAD = ("FAIL", "Error:", "ERROR:", "Failure", "failure)", "error)")


def source_list(tb):
    rtl = [RTL / f for f in RTL_ORDER if (RTL / f).exists()]
    extra = sorted(p for p in RTL.glob("*.vhd") if p.name not in RTL_ORDER)
    if extra:
        print(f"  note: not in RTL_ORDER, analysed last: {[p.name for p in extra]}")
    pkgs = [SIM / f for f in SIM_PKGS]
    if not pkgs[0].exists():
        sys.exit("sim/sim_paths_pkg.vhd missing - run: python model/gen_vectors.py")
    return rtl + extra + pkgs + [SIM / f"{tb}.vhd"]


def vivado_tool(name):
    env = os.environ.get("VIVADO_BIN")
    found = shutil.which("xvhdl")
    bin_dir = Path(env) if env else Path(found).parent if found else Path(DEFAULT_VIVADO_BIN)
    for ext in (".bat", ".exe", ""):
        p = bin_dir / f"{name}{ext}"
        if p.exists():
            return str(p)
    sys.exit(f"{name} not found in {bin_dir} - set VIVADO_BIN to your Vivado bin folder")


def run(cmd, cwd, log):
    r = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    out = (r.stdout or "") + (r.stderr or "")
    with open(log, "a", encoding="utf-8") as fh:
        fh.write(f"$ {' '.join(map(str, cmd))}\n{out}\n")
    return r.returncode, out


def sim_xsim(tb, files, d):
    steps = [
        [vivado_tool("xvhdl"), "--2008", *map(str, files)],
        [vivado_tool("xelab"), "-debug", "off", "-s", f"{tb}_snap", f"work.{tb}"],
        [vivado_tool("xsim"), f"{tb}_snap", "-R"],
    ]
    return run_steps(steps, d)


def sim_ghdl(tb, files, d):
    g = shutil.which("ghdl") or sys.exit("ghdl not found on PATH")
    common = ["--std=08", f"--workdir={d}"]
    steps = [
        [g, "-a", *common, *map(str, files)],
        [g, "-e", *common, tb],
        [g, "-r", *common, tb],
    ]
    return run_steps(steps, d)


def run_steps(steps, d):
    log = d / "run.log"
    log.write_text("", encoding="utf-8")
    out_all = ""
    for cmd in steps:
        rc, out = run(cmd, d, log)
        out_all += out
        if rc != 0 and cmd is not steps[-1]:
            return False, out_all, log
    ok = "PASS" in out_all and not any(b in out_all for b in BAD)
    return ok, out_all, log


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("tbs", nargs="*", help="testbench names (default: all sim/tb_*.vhd)")
    ap.add_argument("--ghdl", action="store_true", help="simulate with GHDL instead of xsim")
    a = ap.parse_args()
    tbs = a.tbs or sorted(p.stem for p in SIM.glob("tb_*.vhd"))
    results = []
    for tb in tbs:
        d = BUILD / tb
        d.mkdir(parents=True, exist_ok=True)
        ok, out, log = (sim_ghdl if a.ghdl else sim_xsim)(tb, source_list(tb), d)
        summary = [ln.strip() for ln in out.splitlines() if "PASS" in ln or "FAIL" in ln]
        print(f"{'PASS' if ok else 'FAIL'}  {tb}  {summary[-1] if summary else ''}")
        if not ok:
            print(f"      log: {log}")
        results.append(ok)
    print(f"\n{sum(results)}/{len(results)} testbenches passed")
    sys.exit(0 if all(results) else 1)


if __name__ == "__main__":
    main()
