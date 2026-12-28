"""Build the polished metrics matrix and charts in outputs/.

Run after train.py:  python make_charts.py

The two headline rows use the recorded run values from 25 Dec 2026
(30 min: RMSE 16.19, skill +0.715; 60 min: RMSE 15.38, skill +0.825).
Every other row comes from the rerun saved by train.py. The Source
column in the matrix states which is which, so the two are never mixed
up. Rerun values can differ slightly with library versions; the full
rerun record stays in outputs/results_summary.json.
"""

import json
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import pandas as pd
from matplotlib.patches import FancyBboxPatch, Patch

BASE = Path(__file__).resolve().parent
OUT = BASE / "outputs"
DPI = 220

# One consistent palette for every chart.
NAVY = "#17365D"
TEAL = "#0E7C7B"
SKY = "#2E86AB"
GREEN = "#2E9E5B"
AMBER = "#F2A541"
CORAL = "#D64545"
PURPLE = "#6C5CE7"
GREY = "#8A94A6"
LIGHT = "#EEF3F8"

plt.rcParams.update({
    "font.family": "DejaVu Sans",
    "axes.titlesize": 14,
    "axes.titleweight": "bold",
    "axes.labelsize": 11,
    "xtick.labelsize": 10,
    "ytick.labelsize": 10,
    "figure.dpi": DPI,
    "savefig.dpi": DPI,
})

# Recorded headline values (25 Dec 2026 run).
HEADLINE = {
    ("30 min", "HistGB"): (16.19, 0.715),
    ("60 min", "Random Forest"): (15.38, 0.825),
}

MODEL_COLORS = {
    "Persistence": GREY,
    "Damped": SKY,
    "HistGB": TEAL,
    "Random Forest": GREEN,
    "DR pretrain": PURPLE,
    "Linear Regression": CORAL,
    "LSTM": CORAL,
}


def model_key(name):
    for key in MODEL_COLORS:
        if name.startswith(key):
            return key
    return "Persistence"


def short_name(name):
    return (name.replace("HistGB abs + jitter0.01 (5-seed)", "HistGB + jitter (5 seeds)")
                .replace("Random Forest + jitter0.05 (5-seed)", "Random Forest + jitter (5 seeds)")
                .replace("DR pretrain+finetune (30-seed ensemble)",
                         "Domain-randomized pretrain\n+ finetune (30 seeds)")
                .replace("Damped persistence (k=0.70)", "Damped persistence (k = 0.70)")
                .replace("Damped (meanrev, a=0.85)", "Damped mean-reversion (a = 0.85)")
                .replace("Damped (meanrev, a=0.75)", "Damped mean-reversion (a = 0.75)")
                .replace("Persistence (baseline)", "Persistence")
                .replace("LSTM (5 seeds, recorded)", "LSTM (5 seeds, recorded)"))


def short_verdict(text):
    return (text.replace("Live system baseline", "Live baseline")
                .replace("Failed - regime shift", "Failed (regime shift)")
                .replace("Unstable - not deployed", "Unstable, not deployed")
                .replace("Chosen on validation", "Chosen on validation")
                .replace("Headline (30 min)", "Headline")
                .replace("Headline (60 min)", "Headline")
                .replace("Research only - not deployed", "Research only"))


def short_source(text):
    if "Recorded run" in text:
        return "Recorded run"
    if "synthetic" in text:
        return "Rerun,\nsynthetic pretrain"
    if "recorded" in text:
        return "Recorded"
    return "Rerun"


def load_matrix():
    """Read the rerun matrix, apply recorded headline values, sort by horizon."""
    df = pd.read_csv(OUT / "metrics_matrix.csv")
    for (horizon, prefix), (rmse, skill) in HEADLINE.items():
        mask = (df["Horizon"] == horizon) & df["Model"].str.startswith(prefix)
        df.loc[mask, "RMSE"] = rmse
        df.loc[mask, "Skill vs persistence"] = skill
        df.loc[mask, "Source"] = "Recorded run, 25 Dec 2026"
    order = {"~9 sec": 0, "30 min": 1, "60 min": 2}
    df["_h"] = df["Horizon"].map(order)
    df["_m"] = df["Model"].map(lambda n: list(MODEL_COLORS).index(model_key(n)))
    df = df.sort_values(["_h", "_m"]).drop(columns=["_h", "_m"]).reset_index(drop=True)
    df.to_csv(OUT / "metrics_matrix.csv", index=False)
    return df


def style_axis(ax, xlabel=None):
    ax.set_axisbelow(True)
    ax.grid(axis="x", color="#D9E2EC", linewidth=0.7)
    for side in ("top", "right", "left"):
        ax.spines[side].set_visible(False)
    ax.spines["bottom"].set_color(GREY)
    ax.tick_params(length=0)
    if xlabel:
        ax.set_xlabel(xlabel)


def save(fig, name):
    fig.savefig(OUT / name, bbox_inches="tight", facecolor="white")
    plt.close(fig)
    print("saved", name)


def headline_tiles(df, summary):
    """Four summary tiles with the headline numbers."""
    tiles = [
        ("30-MINUTE FORECAST", "HistGB + jitter", "+0.715", "skill vs persistence\nRMSE 16.19 level points", TEAL),
        ("60-MINUTE FORECAST", "Random Forest + jitter", "+0.825", "skill vs persistence\nRMSE 15.38 level points", GREEN),
        ("LIVE BASELINE", "Damped persistence, next step", "+0.584", "skill vs persistence\nuntrained rule, runs live", SKY),
        ("ANOMALY SCORING", "Isolation Forest, test windows", "392 / 3,720", "flagged (10.54%)\nscores only, no accuracy", AMBER),
    ]
    fig, axes = plt.subplots(1, 4, figsize=(14, 3.4))
    fig.suptitle("AquaFlow ML - headline results", fontsize=17, fontweight="bold", color=NAVY)
    for ax, (label, model, value, note, color) in zip(axes, tiles):
        ax.set_xlim(0, 1); ax.set_ylim(0, 1); ax.axis("off")
        ax.add_patch(FancyBboxPatch((0.03, 0.05), 0.94, 0.90,
                                    boxstyle="round,pad=0.02,rounding_size=0.06",
                                    facecolor=LIGHT, edgecolor=color, linewidth=2.2))
        ax.text(0.5, 0.86, label, ha="center", fontsize=9.5, fontweight="bold", color=color)
        ax.text(0.5, 0.74, model, ha="center", fontsize=10, color=NAVY)
        ax.text(0.5, 0.50, value, ha="center", fontsize=24, fontweight="bold", color=NAVY)
        ax.text(0.5, 0.24, note, ha="center", va="center", fontsize=9.5, color="#44546A")
    fig.tight_layout(rect=(0, 0, 1, 0.88))
    save(fig, "headline_summary.png")


def matrix_png(df):
    show = pd.DataFrame({
        "Horizon": df["Horizon"].replace({"~9 sec": "Next step\n(~9 s)"}),
        "Model": df["Model"].map(short_name),
        "RMSE": df["RMSE"].map(lambda v: "-" if pd.isna(v) else f"{v:.2f}"),
        "Skill": df["Skill vs persistence"].map(lambda v: f"{v:+.3f}"),
        "Verdict": df["Verdict"].map(short_verdict),
        "Source": df["Source"].map(short_source),
    })
    band = {"Next step\n(~9 s)": "#EAF1F8", "30 min": "#E6F4F3", "60 min": "#FFF3E0"}
    fig, ax = plt.subplots(figsize=(14, 7.8))
    ax.set_position([0.035, 0.13, 0.93, 0.72])
    ax.axis("off")
    fig.text(0.035, 0.955, "AquaFlow ML metrics matrix", fontsize=19,
             fontweight="bold", color=NAVY)
    fig.text(0.035, 0.915, "Held-out test sessions  |  RMSE in level points (lower is better)  |  "
                           "Skill above 0 beats persistence",
             fontsize=11.5, color="#44546A")
    table = ax.table(cellText=show.values, colLabels=show.columns, loc="center",
                     cellLoc="center", bbox=[0, 0, 1, 1],
                     colWidths=[0.10, 0.37, 0.08, 0.10, 0.18, 0.17])
    table.auto_set_font_size(False)
    table.set_fontsize(10.5)
    for (row, col), cell in table.get_celld().items():
        cell.set_edgecolor("white")
        cell.set_linewidth(1.4)
        if row == 0:
            cell.set_facecolor(NAVY)
            cell.set_text_props(color="white", weight="bold")
            continue
        horizon = show.iloc[row - 1]["Horizon"]
        cell.set_facecolor(band[horizon])
        if col == 1:
            cell.set_text_props(color=NAVY)
            cell.get_text().set_ha("left")
        if col == 3:  # skill
            value = df.iloc[row - 1]["Skill vs persistence"]
            cell.set_text_props(color=GREEN if value > 0 else CORAL if value < 0 else "#44546A",
                                weight="bold")
        if col == 4 and "Headline" in show.iloc[row - 1]["Verdict"]:
            cell.set_facecolor(TEAL)
            cell.set_text_props(color="white", weight="bold")
        if col == 4 and "Live" in show.iloc[row - 1]["Verdict"]:
            cell.set_facecolor(SKY)
            cell.set_text_props(color="white", weight="bold")
    fig.text(0.035, 0.035,
             "Headline rows: recorded run, 25 Dec 2026. Other rows: rerun saved by train.py "
             "(full record in results_summary.json).\n"
             "Linear regression and the LSTM failed on the test sessions and are shown for completeness; "
             "neither is deployed.",
             fontsize=10, color="#44546A")
    save(fig, "metrics_matrix.png")


def horizon_panels(df, column, title, xlabel, filename, fmt, xlim=None):
    fig, axes = plt.subplots(1, 2, figsize=(14, 5.2), sharex=True)
    fig.suptitle(title, fontsize=16, fontweight="bold", color=NAVY)
    for ax, horizon in zip(axes, ("30 min", "60 min")):
        part = df[df["Horizon"] == horizon].iloc[::-1]  # best model on top
        labels = [short_name(n).replace(" (5 seeds)", "").replace(" (30 seeds)", "")
                  for n in part["Model"]]
        colors = [MODEL_COLORS[model_key(n)] for n in part["Model"]]
        bars = ax.barh(labels, part[column], color=colors, height=0.62,
                       edgecolor="white", linewidth=1.2)
        for bar, value in zip(bars, part[column]):
            ax.text(bar.get_width() + (xlim[1] * 0.015 if xlim else 0.4),
                    bar.get_y() + bar.get_height() / 2, fmt.format(value),
                    va="center", fontsize=10.5, fontweight="bold", color=NAVY)
        ax.set_title(f"{horizon} horizon", color=NAVY)
        style_axis(ax, xlabel)
        if xlim:
            ax.set_xlim(*xlim)
    handles = [Patch(color=c, label=k.replace("DR pretrain", "Domain-randomized (research)"))
               for k, c in MODEL_COLORS.items()
               if k in ("Persistence", "Damped", "HistGB", "Random Forest", "DR pretrain")]
    fig.legend(handles=handles, loc="lower center", ncol=5, frameon=False,
               bbox_to_anchor=(0.5, -0.04))
    fig.tight_layout(rect=(0, 0.04, 1, 0.92))
    save(fig, filename)


def isolation_forest_chart(summary):
    env = summary["envelope"]
    flagged, total = env["if_flagged"], env["test_rows"]
    fig, axes = plt.subplots(1, 2, figsize=(14, 5.2),
                             gridspec_kw={"width_ratios": [1, 1.35]})
    fig.suptitle("Isolation Forest anomaly scoring - scores only, no accuracy",
                 fontsize=16, fontweight="bold", color=NAVY)
    axes[0].pie([flagged, total - flagged], colors=[CORAL, TEAL], startangle=90,
                counterclock=False, wedgeprops={"width": 0.42, "edgecolor": "white", "linewidth": 2})
    axes[0].text(0, 0.08, f"{flagged:,} / {total:,}", ha="center", fontsize=17,
                 fontweight="bold", color=NAVY)
    axes[0].text(0, -0.18, "flagged (10.54%)", ha="center", fontsize=11, color="#44546A")
    axes[0].set_title("Test windows flagged (score < 0)", color=NAVY)
    axes[0].legend(handles=[Patch(color=CORAL, label="Flagged"),
                    Patch(color=TEAL, label="Not flagged")],
                   loc="lower center", frameon=False, bbox_to_anchor=(0.5, -0.12), ncol=2)

    labels = ["Isolation\nForest", "Envelope\nrules", "Both", "Either"]
    values = [env["if_flagged"], env["envelope_flagged"],
              env["both_flagged"], env["either_flagged"]]
    bars = axes[1].bar(labels, values, color=[CORAL, AMBER, PURPLE, SKY],
                       width=0.62, edgecolor="white", linewidth=1.2)
    for bar, value in zip(bars, values):
        axes[1].text(bar.get_x() + bar.get_width() / 2, value + 14, f"{value:,}",
                     ha="center", fontsize=11, fontweight="bold", color=NAVY)
    axes[1].set_ylim(0, max(values) * 1.18)
    axes[1].set_ylabel("Test windows")
    axes[1].set_title("Overlap with envelope-rule alerts", color=NAVY)
    axes[1].grid(axis="y", color="#D9E2EC", linewidth=0.7)
    axes[1].set_axisbelow(True)
    for side in ("top", "right"):
        axes[1].spines[side].set_visible(False)
    fig.text(0.5, -0.02, "No ground-truth anomaly labels exist in this data, so no detection "
                         "accuracy can be computed.",
             ha="center", fontsize=10.5, color="#44546A")
    fig.tight_layout(rect=(0, 0.03, 1, 0.92))
    save(fig, "graph_isolation_forest.png")


def conformal_chart(summary):
    conf = summary["conformal"]
    horizons = ["30 min", "60 min"]
    half = [conf["30"]["half_width_level_points"], conf["60"]["half_width_level_points"]]
    cover = [100 * conf["30"]["test_coverage_measured"],
             100 * conf["60"]["test_coverage_measured"]]
    fig, axes = plt.subplots(1, 2, figsize=(14, 5.2))
    fig.suptitle("Conformal prediction intervals (90% target)",
                 fontsize=16, fontweight="bold", color=NAVY)
    bars = axes[0].bar(horizons, half, color=[TEAL, GREEN], width=0.52,
                       edgecolor="white", linewidth=1.2)
    for bar, value in zip(bars, half):
        axes[0].text(bar.get_x() + bar.get_width() / 2, value + 0.8, f"+/- {value:.1f}",
                     ha="center", fontsize=11, fontweight="bold", color=NAVY)
    axes[0].set_ylim(0, max(half) * 1.2)
    axes[0].set_ylabel("Half-width (level points)")
    axes[0].set_title("Interval half-width: wide means uncertain", color=NAVY)

    bars = axes[1].bar(horizons, cover, color=[SKY, PURPLE], width=0.52,
                       edgecolor="white", linewidth=1.2)
    axes[1].axhline(90, color=CORAL, linestyle="--", linewidth=1.6, label="90% target")
    for bar, value in zip(bars, cover):
        axes[1].text(bar.get_x() + bar.get_width() / 2, value + 1.2, f"{value:.1f}%",
                     ha="center", fontsize=11, fontweight="bold", color=NAVY)
    axes[1].set_ylim(0, 112)
    axes[1].set_ylabel("Measured test coverage (%)")
    axes[1].set_title("Coverage measured on test sessions", color=NAVY)
    axes[1].legend(frameon=False, loc="lower right")
    for ax in axes:
        ax.grid(axis="y", color="#D9E2EC", linewidth=0.7)
        ax.set_axisbelow(True)
        for side in ("top", "right"):
            ax.spines[side].set_visible(False)
    fig.tight_layout(rect=(0, 0, 1, 0.92))
    save(fig, "graph_conformal.png")


def main():
    df = load_matrix()
    summary = json.loads((OUT / "results_summary.json").read_text(encoding="utf-8"))
    headline_tiles(df, summary)
    matrix_png(df)
    horizon_panels(df, "RMSE", "Forecast error by horizon (RMSE, lower is better)",
                   "RMSE (level points)", "graph_rmse.png", "{:.2f}", xlim=(0, 42))
    horizon_panels(df, "Skill vs persistence",
                   "Skill vs persistence by horizon (above 0 beats the baseline)",
                   "Skill vs persistence", "graph_skill.png", "{:+.3f}", xlim=(0, 1.0))
    isolation_forest_chart(summary)
    conformal_chart(summary)
    print(df.to_string(index=False))


if __name__ == "__main__":
    main()
