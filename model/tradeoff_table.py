"""tradeoff_table.py - builds the trade-off table and the SQNR-vs-(LUT+DSP) plot from the Vivado reports.

Run from the project root (needs syn/reports/<tag>/ on this machine, which are not in git):
    python model/tradeoff_table.py
Reads  syn/reports/<tag>/post_route_util.rpt, post_route_timing.rpt and doc/results/sqnr.csv
Writes doc/results/tradeoff_table.md, doc/results/tradeoff_table.csv, doc/plots/sqnr_vs_cost.png
Add a variant by adding its tag to TAGS (tag -> label, (csv variant, param, value)).
Fmax is an estimate 1000 / (10 - WNS): out-of-context, reg-to-reg only, one place-and-route run per point.
"""
import csv, os, re, sys
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
REP = os.path.join(ROOT, "syn", "reports")
RES = os.path.join(ROOT, "doc", "results")
CLK_NS = 10.0

# tag -> (variant, description, (sqnr.csv variant, param, value))
TAGS = {
    "baseline":     ("A", "baseline: N=256, 18-bit data/twiddle, convergent", ("G", "RND_MODE", "convergent")),
    "varE":         ("E", "stage D=2 without multiplier (bit-exact)",       ("G", "RND_MODE", "convergent")),
    "n64":          ("H", "size N=64",                                        ("H", "LOG2N", "6")),
    "n1024":        ("H", "size N=1024",                                      ("H", "LOG2N", "10")),
    "rnd_half_up":  ("G", "rounding half-up",                                 ("G", "RND_MODE", "half_up")),
    "rnd_truncate": ("G", "rounding truncate",                                ("G", "RND_MODE", "truncate")),
    "c_tw12":       ("C", "twiddle 12 bit",                                   ("C", "TW_W", "12")),
    "c_tw14":       ("C", "twiddle 14 bit",                                   ("C", "TW_W", "14")),
    "c_tw16":       ("C", "twiddle 16 bit",                                   ("C", "TW_W", "16")),
    "d_3mult":      ("D", "3-multiplier complex multiply (bit-exact)",       ("G", "RND_MODE", "convergent")),
    "de_combo":     ("D+E", "3-multiplier + trivial stage D=2 (bit-exact)",   ("G", "RND_MODE", "convergent")),
    "j0_physopt":   ("J0", "baseline + phys_opt_design (flow only, no RTL change)", ("G", "RND_MODE", "convergent")),
    "j_ce_reg":     ("J", "registered + replicated ce (latency L+1, bit-exact)", ("G", "RND_MODE", "convergent")),
    "j_ce_reg_po":  ("J+PO", "registered ce + phys_opt_design", ("G", "RND_MODE", "convergent")),
    "j_all":        ("J+D+E", "registered ce + 3-multiplier + trivial stage", ("G", "RND_MODE", "convergent")),
    "i_xfft_pipe":  ("I", "Vivado FFT IP xfft 9.1, pipelined streaming, scaled, 16 in/18 tw (vendor, accuracy not measured)", ("I", "", "")),
    "b_dw14":       ("B", "datapath 14 bit",                                  ("B", "DATA_W", "14")),
    "b_dw16":       ("B", "datapath 16 bit",                                  ("B", "DATA_W", "16")),
    "b_dw20":       ("B", "datapath 20 bit",                                  ("B", "DATA_W", "20")),
    "b_dw24":       ("B", "datapath 24 bit",                                  ("B", "DATA_W", "24")),
}


def grab(text, pattern):
    m = re.search(pattern, text)
    return m.group(1) if m else ""


def read_sqnr():
    path = os.path.join(RES, "sqnr.csv")
    out = {}
    with open(path, newline="") as f:
        for r in csv.DictReader(f):
            out[(r["variant"], r["param"], r["value"])] = (r["sqnr_db"], f"{float(r['dc_err_lsb']):.2f}" if r["dc_err_lsb"] else "")
    return out


def read_run(tag):
    d = os.path.join(REP, tag)
    u = open(os.path.join(d, "post_route_util.rpt")).read()
    t = open(os.path.join(d, "post_route_timing.rpt")).read()
    row = dict(
        lut=grab(u, r"\| Slice LUTs\s+\|\s+(\d+)"),
        srl=grab(u, r"\|\s+LUT as Shift Register\s+\|\s+(\d+)"),
        ff=grab(u, r"\| Slice Registers\s+\|\s+(\d+)"),
        dsp=grab(u, r"\| DSPs\s+\|\s+(\d+)"),
        bram=grab(u, r"\| Block RAM Tile\s+\|\s+([\d.]+)"),
        wns=grab(t, r"WNS\(ns\)[^\n]*\n\s*-+[^\n]*\n\s*(-?\d+\.\d+)"),
    )
    row["fmax"] = f"{1000.0 / (CLK_NS - float(row['wns'])):.0f}" if row["wns"] else ""
    return row


def main():
    sq = read_sqnr()
    rows = []
    for tag, (var, desc, key) in TAGS.items():
        if not os.path.isfile(os.path.join(REP, tag, "post_route_util.rpt")):
            print("skip (no report):", tag); continue
        r = read_run(tag)
        s, dc = sq.get(key, ("", ""))
        rows.append(dict(variant=var, tag=tag, description=desc, sqnr_db=s, dc_err_lsb=dc, **r))
    if not rows:
        sys.exit("no reports found under syn/reports")
    order = {v: i for i, v in enumerate(["A", "B", "C", "D", "E", "F", "G", "H", "I", "J0", "J"])}
    rows.sort(key=lambda r: (order.get(r["variant"].split("+")[0], 99), "+" in r["variant"], r["tag"]))

    cols = ["variant", "tag", "description", "sqnr_db", "dc_err_lsb", "lut", "srl", "ff", "dsp", "bram", "wns", "fmax"]
    with open(os.path.join(RES, "tradeoff_table.csv"), "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=cols); w.writeheader(); w.writerows(rows)
    hdr = ["Var", "Config", "SQNR dB", "DC err LSB", "LUT", "(SRL)", "FF", "DSP48E1", "BRAM", "WNS ns", "Fmax est MHz"]
    lines = ["| " + " | ".join(hdr) + " |", "|" + "---|" * len(hdr)]
    for r in rows:
        lines.append("| " + " | ".join([r["variant"], r["description"], r["sqnr_db"], r["dc_err_lsb"], r["lut"],
                                        r["srl"], r["ff"], r["dsp"], r["bram"], r["wns"], r["fmax"]]) + " |")
    note = ("\nPart xc7z020clg400-1 (stand-in for xc7a100t), Vivado 2025.2 out-of-context, 10 ns clock, one place-and-route per row.\n"
            "SQNR: bit-true model, white input at -6 dBFS (see sqnr.csv). Fmax est = 1000/(10-WNS), reg-to-reg only.\n")
    with open(os.path.join(RES, "tradeoff_table.md"), "w") as f:
        f.write("\n".join(lines) + "\n" + note)
    print("\n".join(lines))

    import matplotlib; matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    pts = [(int(r["lut"]) + int(r["dsp"]), float(r["sqnr_db"]), r["variant"], r["tag"]) for r in rows if r["sqnr_db"]]
    fig, ax = plt.subplots(figsize=(7, 4.2))
    for x, y, v, tag in pts:
        ax.plot(x, y, "o"); ax.annotate(f"{v}: {tag}", (x, y), textcoords="offset points", xytext=(5, 4), fontsize=8)
    ax.set_xlabel("LUT + DSP48E1 (post-route, xc7z020)"); ax.set_ylabel("Broadband SQNR (dB)")
    ax.set_title("Trade-off: precision vs resources"); ax.grid(alpha=0.3)
    fig.tight_layout()
    os.makedirs(os.path.join(ROOT, "doc", "plots"), exist_ok=True)
    fig.savefig(os.path.join(ROOT, "doc", "plots", "sqnr_vs_cost.png"), dpi=150)
    print("wrote tradeoff_table.md/.csv and doc/plots/sqnr_vs_cost.png")


main()
