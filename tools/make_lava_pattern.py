"""
芝の模様の絵から、溶岩寄りの色の模様を作る。

    python tools/make_lava_pattern.py

ドットの配置はそのままに、明るさだけを見て色を置き換える（グラデーションマップ）。
暗い所は冷えた岩の黒赤、明るい所は橙。溶岩の一番熱い黄色は使わない。
足場が溶岩そのものに見えると、踏んでいいのか分からなくなるため。

色を変えたいときは STOPS を直して走らせ直す。
"""
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "resources/texture/pattern/ground_grass_pixel.png"
DST = ROOT / "resources/texture/pattern/ground_lava_pixel.png"

# 明るさ(0〜1) → 色。間は直線でつなぐ
STOPS = [
    (0.00, (24, 10, 12)),
    (0.30, (70, 22, 20)),
    (0.50, (128, 40, 30)),
    (0.70, (182, 74, 36)),
    (1.00, (230, 140, 70)),
]


def ramp(t: float) -> tuple[int, int, int]:
    for (t0, c0), (t1, c1) in zip(STOPS, STOPS[1:]):
        if t <= t1:
            k = (t - t0) / (t1 - t0)
            return tuple(round(a + (b - a) * k) for a, b in zip(c0, c1))
    return STOPS[-1][1]


def main() -> None:
    im = Image.open(SRC).convert("RGB")
    colors = {c for _, c in im.getcolors(1 << 16)}
    lum = {c: 0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2] for c in colors}
    lo, hi = min(lum.values()), max(lum.values())
    table = {c: ramp((lum[c] - lo) / (hi - lo)) for c in colors}
    out = Image.new("RGB", im.size)
    out.putdata([table[p] for p in im.getdata()])
    out.save(DST)
    print(f"{DST.relative_to(ROOT)}: {len(colors)} 色を置き換え")


if __name__ == "__main__":
    main()
