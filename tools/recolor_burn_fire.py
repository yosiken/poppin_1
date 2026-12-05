"""
burn の炎の画像（fire_tex.png）を作り直す。

    python tools/recolor_burn_fire.py

元の絵は burn.efkpkg の中の fire_tex.png（黒地の加算用、透明度なし）。そこから:

  1. 明るさを透明度にする（黒 = 透明）。burn.efk は加算をやめたので、
     黒地のままだと炎のまわりが黒い四角になる
  2. 色を明るさに合わせて溶岩の色（lava_block.gdshader の hot_color あたり）へ寄せる。
     元は橙赤で、溶岩の黄色と並ぶと赤く浮いていた

色を変えたいときは STOPS を直して走らせ直す。
"""
import io
import json
import zipfile
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
PKG = ROOT / "resources/effects/burn.efkpkg"
DST = ROOT / "resources/effects/burn/Texture/fire_tex.png"

# 明るさ(0〜1) → 色 (0〜255)。暗い所は橙、明るい所は溶岩の黄色から白っぽい黄色へ
STOPS = [
    (0.00, (235, 120, 35)),
    (0.45, (255, 185, 70)),
    (0.75, (255, 220, 115)),   # 溶岩の hot_color (1.0, 0.86, 0.45)
    (1.00, (255, 245, 190)),
]


def read_original() -> Image.Image:
    with zipfile.ZipFile(PKG) as z:
        meta = json.loads(z.read("metafile.json").decode("utf-8-sig"))
        for key, info in meta["files"].items():
            if info["relative_path"].endswith("fire_tex.png"):
                return Image.open(io.BytesIO(z.read(key))).convert("RGB")
    raise SystemExit("fire_tex.png が burn.efkpkg に見つかりません")


def main() -> None:
    rgb = np.asarray(read_original()).astype(np.float32) / 255.0
    alpha = rgb.max(axis=2)
    lum = rgb @ np.array([0.299, 0.587, 0.114], dtype=np.float32)
    # 明るさは「その画素の明るさ ÷ 透明度」で見る。薄い所も芯と同じ色合いにするため
    t = np.clip(lum / np.maximum(alpha, 1e-4) / 0.8, 0.0, 1.0)
    xs = [s[0] for s in STOPS]
    col = np.stack([np.interp(t, xs, [s[1][c] / 255.0 for s in STOPS]) for c in range(3)], axis=2)
    out = np.dstack([col, alpha])
    Image.fromarray((np.clip(out, 0, 1) * 255 + 0.5).astype(np.uint8), "RGBA").save(DST)
    print(f"{DST.relative_to(ROOT)} を作り直した")


if __name__ == "__main__":
    main()
