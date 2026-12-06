"""plot_tradeoff_clean.py - readable SQNR-vs-cost plot from doc/results/tradeoff_table.csv.

Run from the project root (needs only the CSV, not syn/reports):
    python model/plot_tradeoff_clean.py
Writes doc/plots/sqnr_vs_cost_clean.png
Left: all points. Right: zoom on the crowded region around the baseline.
Cost = LUT + DSP48E1 (post-route, xc7z020 stand-in). Vivado FFT IP has no SQNR measurement and is not plotted.
"""
import csv, os
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Rectangle

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
P = {}  # tag -> (cost, sqnr)
with open(os.path.join(ROOT, "doc", "results", "tradeoff_table.csv"), newline="") as f:
    for r in csv.DictReader(f):
        if r["sqnr_db"]:
            P[r["tag"]] = (int(r["lut"]) + int(r["dsp"]), float(r["sqnr_db"]))
A = P["baseline"]

FAM = [  # name, colour, marker, tags in order (baseline included so the line passes through it)
    ("Datapath width (18 bit = baseline)", "#1f77b4", "o", ["b_dw14", "b_dw16", "baseline", "b_dw20", "b_dw24"]),
    ("Twiddle width (18 bit = baseline)", "#2ca02c", "s", ["c_tw12", "c_tw14", "c_tw16", "baseline"]),
    ("FFT size N (256 = baseline)", "#d62728", "^", ["n64", "baseline", "n1024"]),
    ("Rounding (convergent = baseline)", "#9467bd", "D", ["rnd_truncate", "rnd_half_up", "baseline"]),
]
VAR = [("varE", "E"), ("d_3mult", "D"), ("j_ce_reg", "J"), ("de_combo", "D+E"), ("j_all", "J+D+E")]
ORANGE = "#ff7f0e"
ZX, ZY = (1380, 1790), (63.6, 72.6)   # zoom window


def draw(ax):
    for name, col, mk, tags in FAM:
        ax.plot([P[t][0] for t in tags], [P[t][1] for t in tags], "-", color=col, lw=1.3, alpha=0.55, zorder=1)
        ax.plot([P[t][0] for t in tags], [P[t][1] for t in tags], mk, color=col, ms=7, label=name, zorder=3)
    ax.plot([P[t][0] for t, _ in VAR], [P[t][1] for t, _ in VAR], "P", color=ORANGE, ms=8,
            label="Architecture variants (SQNR = baseline)", zorder=3)
    ax.plot(*A, "*", color="black", ms=16, zorder=4)
    ax.grid(alpha=0.3)
    ax.set_xlabel("Cost: LUT + DSP48E1 (post-route, xc7z020)", fontsize=10)


def note(ax, tag, text, xy_text, color, bold=False, ha="left"):
    ax.annotate(text, P[tag], xytext=xy_text, textcoords="data", fontsize=10, color=color, ha=ha, va="center",
                fontweight="bold" if bold else "normal",
                arrowprops=dict(arrowstyle="-", color=color, lw=0.7, alpha=0.8), zorder=5)


fig, (ax, az) = plt.subplots(1, 2, figsize=(14, 6), gridspec_kw={"width_ratios": [1.15, 1]})

# ---- left: overview, only well-separated points labelled
draw(ax)
for t, lab, off in [("b_dw14", "14 b", (60, 0)), ("b_dw16", "16 b", (60, 0)), ("b_dw20", "20 b", (60, 0)),
                    ("b_dw24", "24 b", (60, 0)), ("n64", "N=64", (0, 2.2)), ("n1024", "N=1024", (-330, 2.2))]:
    ax.annotate(lab, P[t], xytext=(P[t][0] + off[0], P[t][1] + off[1]), fontsize=10, color="#333333", va="center")
ax.annotate("A: baseline\n(N=256, 18 b, 70.0 dB)", A, xytext=(1900, 78), fontsize=10, fontweight="bold",
            arrowprops=dict(arrowstyle="-", color="black", lw=0.8))
ax.add_patch(Rectangle((ZX[0], ZY[0]), ZX[1] - ZX[0], ZY[1] - ZY[0], fill=False, ls="--", ec="gray", lw=1))
ax.annotate("zoom (right)", (ZX[1], ZY[1]), xytext=(1900, 73.2), fontsize=9, color="gray",
            arrowprops=dict(arrowstyle="-", color="gray", lw=0.7))
ax.set_ylabel("SQNR (dB), white input at -6 dBFS", fontsize=10)
ax.set_xlim(700, 3200)
ax.set_title("All points", fontsize=11)
ax.legend(loc="lower right", fontsize=8.5)

# ---- right: zoom with every point labelled, leader lines
draw(az)
az.set_xlim(*ZX); az.set_ylim(*ZY)
note(az, "baseline", "A: baseline", (1505, 71.9), "black", bold=True, ha="center")
note(az, "j_ce_reg", "J", (1478, 71.2), ORANGE, bold=True, ha="center")
note(az, "c_tw16", "tw 16 b", (1430, 71.3), "#2ca02c", ha="center")
note(az, "varE", "E", (1563, 71.3), ORANGE, bold=True, ha="center")
note(az, "d_3mult", "D", (1705, 71.3), ORANGE, bold=True, ha="center")
az.annotate("D+E, J+D+E", P["j_all"], xytext=(1752, 71.9), fontsize=10, color=ORANGE, fontweight="bold",
            ha="center", va="center", arrowprops=dict(arrowstyle="-", color=ORANGE, lw=0.7, alpha=0.8))
note(az, "c_tw14", "tw 14 b", (1405, 69.3), "#2ca02c", ha="center")
note(az, "c_tw12", "tw 12 b", (1440, 64.3), "#2ca02c", ha="center")
note(az, "rnd_half_up", "half-up", (1530, 66.9), "#9467bd")
note(az, "rnd_truncate", "truncate", (1530, 65.5), "#9467bd")
az.set_title("Zoom: variants cost 0 dB; rounding and twiddles cost a few dB", fontsize=11)

fig.suptitle("FFT core trade-off: precision vs resources", fontsize=14)
fig.text(0.01, 0.005, "One place-and-route run per point. Vivado FFT IP not plotted (SQNR not measured).",
         fontsize=8, color="gray")
fig.tight_layout(rect=(0, 0.02, 1, 0.96))
out = os.path.join(ROOT, "doc", "plots", "sqnr_vs_cost_clean.png")
fig.savefig(out, dpi=200)
print("wrote", out)
