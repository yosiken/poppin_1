"""
BGM（resources/sound/bgm/*.ogg）を、容量を減らすために圧縮し直す。

    python tools/compress_bgm.py            # 品質 3（約 110kbps）
    python tools/compress_bgm.py -q 2       # もっと小さく（約 96kbps）
    python tools/compress_bgm.py --dry-run  # 書き換えずに大きさだけ見る
    python tools/compress_bgm.py new_song.ogg  # 新しく足した曲だけにかける

ffmpeg（libvorbis 入り）を使う。

ループの位置（.import の loop_offset）は秒で持っているので、圧縮し直しても
音の位置がずれていないことを確かめてから置き換える。次のどちらかなら置き換えない。

  - 長さ（サンプル数）が変わった
  - 頭の位置がずれた（元の音と重ねて、一番よく重なる位置が 0 でない）

小さくならない曲（元から低いビットレートのもの）もそのままにする。
圧縮し直すたびに音は少しずつ劣化するので、同じ曲に何度もかけないこと。
元の音は git の履歴に残っている。
"""
import argparse
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
BGM_DIR = ROOT / "resources/sound/bgm"
# 新しい大きさが元のこの割合より大きければ、置き換える意味がないので残す
KEEP_RATIO = 0.9


def decode(path: Path) -> np.ndarray:
    """ステレオ 16bit の PCM を返す（形は [サンプル数, 2]）"""
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", str(path), "-f", "s16le", "-ac", "2", "-"],
        capture_output=True, check=True).stdout
    return np.frombuffer(raw, dtype=np.int16).reshape(-1, 2).astype(np.float32)


def best_lag(a: np.ndarray, b: np.ndarray, rate: int) -> int:
    """a と b を重ねて、一番よく重なるずれ（サンプル数）を返す"""
    mono_a, mono_b = a.mean(axis=1), b.mean(axis=1)
    # 音の鳴っている所で比べる（頭の無音どうしだと、どのずれでも重なってしまう）
    loud = np.flatnonzero(np.abs(mono_a) > 1000)
    if loud.size == 0:
        return 0
    start = int(loud[0])
    n = rate * 2
    win = 2048
    seg_a = mono_a[start:start + n]
    best, best_score = 0, -np.inf
    for lag in range(-win, win + 1):
        s = start + lag
        if s < 0 or s + seg_a.size > mono_b.size:
            continue
        score = float(np.dot(seg_a, mono_b[s:s + seg_a.size]))
        if score > best_score:
            best, best_score = lag, score
    return best


def sample_rate(path: Path) -> int:
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries", "stream=sample_rate",
         "-of", "csv=p=0", str(path)], capture_output=True, text=True, check=True).stdout
    return int(out.strip())


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("-q", type=float, default=3.0, help="Vorbis の品質（2 で約 96kbps、3 で約 110kbps）")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("files", nargs="*", help="かける曲のファイル名（省くと bgm フォルダの全曲）")
    args = ap.parse_args()

    total_before = total_after = 0
    with tempfile.TemporaryDirectory() as tmp:
        targets = [BGM_DIR / Path(f).name for f in args.files] or sorted(BGM_DIR.glob("*.ogg"))
        for src in targets:
            out = Path(tmp) / src.name
            subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(src), "-map_metadata", "-1",
                            "-c:a", "libvorbis", "-q:a", str(args.q), str(out)], check=True)
            before, after = src.stat().st_size, out.stat().st_size
            a, b = decode(src), decode(out)
            lag = best_lag(a, b, sample_rate(src))
            if a.shape[0] != b.shape[0] or lag != 0:
                note = f"置き換えない（長さ {a.shape[0]} → {b.shape[0]}、ずれ {lag}）"
                after = before
            elif after > before * KEEP_RATIO:
                note = "置き換えない（ほとんど小さくならない）"
                after = before
            elif args.dry_run:
                note = "置き換えられる"
            else:
                shutil.copyfile(out, src)
                note = "置き換えた"
            total_before += before
            total_after += after
            print(f"{src.name:28s} {before / 1e6:6.2f}MB -> {after / 1e6:6.2f}MB  {note}")
    print(f"合計 {total_before / 1e6:.1f}MB -> {total_after / 1e6:.1f}MB")
    if not args.dry_run:
        print("Godot のエディタで開き直すか、--import で取り込み直すこと")
    return 0


if __name__ == "__main__":
    sys.exit(main())
