"""
make_snapshot.py - writes doc/SOURCE_SNAPSHOT.md: every source file of the project, verbatim,
so the repository can be rebuilt from the notebook (doc/PROJECT_NOTEBOOK.md) alone.

Generated files (rtl/twiddle_pkg.vhd, sim/sim_paths_pkg.vhd, sim/vectors/) are not copied in
full: they are recreated by `python run_all.py`. Binary files (docx, png) are listed only.

Usage, from the project root:  python doc/make_snapshot.py
"""
import datetime
import hashlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FILES = [
    "CLAUDE.md", "README.md", "requirements.txt", ".gitignore", "run_all.py",
    "model/fft_model.py", "model/gen_twiddles.py", "model/gen_vectors.py",
    "model/stream_check.py", "model/experiments.py", "model/sweep_plot.py",
    "rtl/fft_pkg.vhd", "rtl/delay_line.vhd", "rtl/bf2.vhd", "rtl/cmult_round.vhd",
    "rtl/r2sdf_stage.vhd", "rtl/fft_ctrl.vhd", "rtl/fft_r2sdf.vhd", "rtl/bitrev_reorder.vhd",
    "sim/run_sim.py", "sim/tb_rnd_shift.vhd", "sim/tb_cmult.vhd", "sim/tb_delay_line.vhd",
    "sim/tb_stage.vhd", "sim/tb_fft.vhd",
    "vivado/create_project.tcl", "syn/synth_ooc.tcl", "doc/make_snapshot.py",
]
GENERATED = ["rtl/twiddle_pkg.vhd", "sim/sim_paths_pkg.vhd"]
BINARY = ["doc/FFT_Proposal.docx", "doc/plots/sqnr_vs_width.png", "doc/plots/radar_example.png"]
LANG = {".py": "python", ".vhd": "vhdl", ".tcl": "tcl", ".md": "markdown", ".txt": "text"}


def fence(text):
    """A code fence longer than any backtick run inside the file."""
    n = 3
    while "`" * n in text:
        n += 1
    return "`" * n


def main():
    out = [
        "# FFT core: source snapshot",
        "",
        f"Generated {datetime.date.today().isoformat()} by `doc/make_snapshot.py`. Every file below is",
        "verbatim. Recreate a file by copying the block content to the path in its heading.",
        "Then run `python run_all.py` to regenerate twiddles and vectors and run all testbenches.",
        "",
        "## Contents",
        "",
    ]
    present = [f for f in FILES if (ROOT / f).exists()]
    for f in present:
        out.append(f"- `{f}`")
    out += ["", "## Generated files (not copied; recreate with run_all.py)", ""]
    for f in GENERATED:
        p = ROOT / f
        head = ""
        if p.exists():
            head = p.read_text(encoding="utf-8").splitlines()[0]
        out.append(f"- `{f}`: {head}")
    out += ["- `sim/vectors/`: written by model/gen_vectors.py (seed 2026)", "",
            "## Binary files (not reproducible from text)", ""]
    for f in BINARY:
        p = ROOT / f
        out.append(f"- `{f}`" + ("" if p.exists() else " (lives on the owner's PC / in git)"))
    out.append("")
    for f in present:
        text = (ROOT / f).read_text(encoding="utf-8").replace("\r\n", "\n")
        sha = hashlib.sha256(text.encode()).hexdigest()[:12]
        lang = LANG.get(Path(f).suffix, "")
        fc = fence(text)
        out += [f"## `{f}`", "",
                f"{len(text.splitlines())} lines, sha256(LF) {sha}", "",
                f"{fc}{lang}", text.rstrip("\n"), fc, ""]
    dst = ROOT / "doc" / "SOURCE_SNAPSHOT.md"
    dst.write_text("\n".join(out), encoding="utf-8", newline="\n")
    print(f"wrote {dst}: {len(present)} files")


if __name__ == "__main__":
    main()
