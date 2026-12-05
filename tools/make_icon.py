"""
タイトルロゴから exe とウィンドウのアイコンを作る。

    python tools/make_icon.py

ロゴの「OB」（泡つき）だけを取り出し、ロゴと同じ茶色と白のふちを付け直して
正方形に置く。ロゴは横長で、そのまま縮めると 16〜32px では読めないため。

  - OB と泡は logo_liquid.png に入っている（ぴょんぴょん・livion は logo_text.png）
  - ロゴのふちは全部の文字で一続きの形なので、ふちは OB の形から作り直す

出力
  icon.png  … 512×512。プロジェクト設定の Icon（他の環境の予備）
  icon.ico  … 16・32・48・64・128・256 を入れたもの。書き出し設定の Icon と、
               プロジェクト設定の Windows Native Icon（ウィンドウとタスクバー）
"""
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage

ROOT = Path(__file__).resolve().parent.parent
LIQUID = ROOT / "resources/title/logo/logo_liquid.png"
OUT_PNG = ROOT / "icon.png"
OUT_ICO = ROOT / "icon.ico"

# OB と泡と、そのまわりの泡の粒がある範囲（logo_liquid.png の上の位置、ピクセル）
OB_BOX = (0, 260, 1030, 860)          # 左, 上, 右, 下
BROWN = (58, 24, 2)                   # ロゴのふちの茶色（logo_frame.png から）
WHITE = (251, 251, 250)
BROWN_WIDTH = 22                      # 元の大きさでのふちの太さ
WHITE_WIDTH = 14
SIZE = 512
MIN_PIECE = 2000                      # これより小さい塊は外す（ピクセル数）
MARGIN = 0.04                         # 正方形の端からの余白（割合）
ICO_SIZES = [16, 32, 48, 64, 128, 256]


def disk(r: int) -> np.ndarray:
    y, x = np.ogrid[-r:r + 1, -r:r + 1]
    return x * x + y * y <= r * r


def main() -> None:
    src = np.asarray(Image.open(LIQUID).convert("RGBA"))
    alpha = src[..., 3] > 20
    lab, _ = ndimage.label(alpha)
    l, t, r, b = OB_BOX
    # 範囲の中に収まっている塊だけ残す（下線や、右の泡しぶきは外す）
    keep = np.zeros_like(alpha)
    sizes = ndimage.sum(alpha, lab, range(1, lab.max() + 1))
    for i, sl in enumerate(ndimage.find_objects(lab), start=1):
        # 小さなかけら（泡のふちの飛び散り）は外す。縮めると点のゴミになる
        if sizes[i - 1] < MIN_PIECE:
            continue
        if sl and sl[1].start >= l and sl[1].stop <= r and sl[0].start >= t and sl[0].stop <= b:
            keep |= lab == i
    body = src.copy()
    body[~keep] = 0
    # 泡のまわりに灰色の細い線のかけらが残っている（ロゴでは上のふちの絵に隠れる部分）。
    # アイコンでは茶色のふちの上に浮いて見えるので消す。泡の白（明るい）とビールの黄色は残る
    rgb = body[..., :3].astype(np.float32)
    lum = rgb.mean(axis=2)
    sat = rgb.max(axis=2) - rgb.min(axis=2)
    a8 = body[..., 3]
    grey = (((sat < 30) & (lum < 215)) | ((a8 < 200) & (lum < 200))) & (a8 > 0)
    body[grey] = 0
    # ふちを付けると左の泡が絵の端からはみ出すので、まわりに余白を足しておく
    pad = BROWN_WIDTH + WHITE_WIDTH + 30
    body = np.pad(body, ((pad, pad), (pad, pad), (0, 0)))

    shape = body[..., 3] > 20
    brown = ndimage.binary_dilation(shape, structure=disk(BROWN_WIDTH))
    white = ndimage.binary_dilation(brown, structure=disk(WHITE_WIDTH))
    # 泡の粒どうしのすき間を埋めて、ひとまとまりのシールの形にする
    white = ndimage.binary_closing(white, structure=disk(20))
    brown = ndimage.binary_closing(brown, structure=disk(12))

    h, w = shape.shape
    out = np.zeros((h, w, 4), np.uint8)
    out[white] = (*WHITE, 255)
    out[brown] = (*BROWN, 255)
    img = Image.alpha_composite(Image.fromarray(out), Image.fromarray(body))

    # 端をなめらかにするため、いったん大きいまま切り出してから縮める
    img = img.crop(img.getbbox())
    side = max(img.size)
    square = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    square.paste(img, ((side - img.width) // 2, (side - img.height) // 2))
    inner = round(SIZE * (1 - MARGIN * 2))
    small = square.resize((inner, inner), Image.LANCZOS)
    canvas = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    canvas.paste(small, ((SIZE - inner) // 2, (SIZE - inner) // 2))
    canvas.save(OUT_PNG)
    canvas.save(OUT_ICO, sizes=[(s, s) for s in ICO_SIZES])
    print(f"{OUT_PNG.name} と {OUT_ICO.name} を作った")


if __name__ == "__main__":
    main()
