"""Build static-weight DM Sans files from the bundled variable font.

Flutter does not map FontWeight onto a variable font's `wght` axis, so the
app ships one file per weight. Each file keeps the `opsz` axis, which the
theme still drives through FontVariation('opsz', size).

Usage: python -I tools/fonts/build_dm_sans_static.py
Requires fontTools. Source: assets/fonts/source/DMSans-Variable.ttf (OFL).
"""
from pathlib import Path

from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "assets/fonts/source/DMSans-Variable.ttf"
OUT = ROOT / "assets/fonts"
WEIGHTS = {400: "Regular", 500: "Medium", 600: "SemiBold", 700: "Bold"}

for weight, style in WEIGHTS.items():
    font = instantiateVariableFont(
        TTFont(SOURCE), {"wght": weight}, updateFontNames=True
    )
    font["OS/2"].usWeightClass = weight
    path = OUT / f"DMSans-{style}.ttf"
    font.save(path)
    print(f"{path.relative_to(ROOT)}: {path.stat().st_size} bytes")
