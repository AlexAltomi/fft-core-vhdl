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
import time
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
# testbenches that are run once per generic set (gen_vectors.py writes N = 8 .. 1024)
SWEEPS = {
    "tb_fft": [{"LOG2N": m} for m in range(3, 11)]                        # N = 8 .. 1024, vectors for every N
              + [{"LOG2N": m, "TRIVIAL_STAGE": 1} for m in (3, 8, 10)]               # variant E: stage D = 2 without multiplier
              + [{"LOG2N": m, "THREE_MULT": 1} for m in (3, 8, 10)]                 # variant D: 3 multipliers
              + [{"LOG2N": m, "CE_REG": 1} for m in (3, 8, 10)]               # variant J: registered ce, L + 1
              + [{"LOG2N": 8, "CE_REG": 1, "THREE_MULT": 1, "TRIVIAL_STAGE": 1}],   # J + D + E together
    "tb_stage": [{"TRIVIAL": "false"}, {"TRIVIAL": "true"}, {"THREE_MULT": "true"}],
    "tb_cmult": [{}, {"THREE_MULT": 1}],               # variant D: Gauss form is integer-identical
}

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


STEP_TIMEOUT = 600   # seconds per compile / elaborate / simulate step


def run(cmd, cwd, log):
    """Run one step. stdin is closed (a .bat must never wait for a keypress), the log gets the
    command line BEFORE the step starts, progress is printed, and a step that exceeds
    STEP_TIMEOUT is killed together with its children (Vivado starts them through cmd)."""
    if isinstance(cmd, str):                      # a ready-made Windows command line
        name = Path(cmd.split('"')[1] if cmd.startswith('"') else cmd.split()[0]).stem
        shown = cmd
    else:
        name = Path(str(cmd[0])).stem
        shown = " ".join(map(str, cmd))
    with open(log, "a", encoding="utf-8") as fh:
        fh.write(f"$ {shown}\n")
    print(f"    {name} ...", end="", flush=True)
    t0 = time.time()
    proc = subprocess.Popen(cmd, cwd=cwd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)
    try:
        out, _ = proc.communicate(timeout=STEP_TIMEOUT)
        rc = proc.returncode
        print(f" {time.time() - t0:.1f} s")
    except subprocess.TimeoutExpired:
        if os.name == "nt":
            subprocess.run(["taskkill", "/T", "/F", "/PID", str(proc.pid)], capture_output=True)
        else:
            proc.kill()
        out, _ = proc.communicate()
        out = (out or "") + f"\nERROR: step timed out after {STEP_TIMEOUT} s and was killed\n"
        rc = 124
        print(f" TIMEOUT after {STEP_TIMEOUT} s (killed)")
    with open(log, "a", encoding="utf-8") as fh:
        fh.write(f"{out}\n")
    return rc, out


def compile_chunks(files, d, limit=360):
    """Paths relative to the build folder, split so that one xvhdl command line stays short.
    Measured on the owner's PC (Vivado 2025.2): xvhdl.bat hangs forever when the command line
    reaches about 600 characters (547 ok, 603 hangs) - loader.bat does not cope with it."""
    rels = []
    for f in files:
        try:
            rels.append(os.path.relpath(f, d))
        except ValueError:                       # different drive: keep the absolute path
            rels.append(str(f))
    chunks, cur, n = [], [], 0
    for r in rels:
        if cur and n + len(r) + 1 > limit:
            chunks.append(cur)
            cur, n = [], 0
        cur.append(r)
        n += len(r) + 1
    if cur:
        chunks.append(cur)
    return chunks


def sim_xsim(tb, files, d, gen=None):
    steps = [[vivado_tool("xvhdl"), "--2008", *c] for c in compile_chunks(files, d)]
    # xelab.bat splits an unquoted K=V at the '=' (measured: LOG2N=3 arrives as "LOG2N 3"), so
    # the elaboration command is passed as one string with every generic in double quotes.
    elab = f'"{vivado_tool("xelab")}" -debug off -s {tb}_snap work.{tb}'
    elab += "".join(f' -generic_top "{k}={v}"' for k, v in (gen or {}).items())
    steps += [elab, [vivado_tool("xsim"), f"{tb}_snap", "-R"]]
    return run_steps(steps, d)


def sim_ghdl(tb, files, d, gen=None):
    g = shutil.which("ghdl") or sys.exit("ghdl not found on PATH")
    common = ["--std=08", f"--workdir={d}"]
    steps = [
        [g, "-a", *common, *map(str, files)],
        [g, "-e", *common, tb],
        [g, "-r", *common, tb] + [f"-g{k}={v}" for k, v in (gen or {}).items()],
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
        for gen in SWEEPS.get(tb, [None]):
            tag = "_".join(f"{k}{v}" for k, v in gen.items()) if gen else ""
            d = BUILD / (f"{tb}_{tag}" if tag else tb)
            d.mkdir(parents=True, exist_ok=True)
            ok, out, log = (sim_ghdl if a.ghdl else sim_xsim)(tb, source_list(tb), d, gen)
            summary = [ln.strip() for ln in out.splitlines() if "PASS" in ln or "FAIL" in ln]
            name = f"{tb}[{tag}]" if tag else tb
            print(f"{'PASS' if ok else 'FAIL'}  {name}  {summary[-1] if summary else ''}")
            if not ok:
                print(f"      log: {log}")
            results.append(ok)
    print(f"\n{sum(results)}/{len(results)} testbenches passed")
    sys.exit(0 if all(results) else 1)


if __name__ == "__main__":
    main()
