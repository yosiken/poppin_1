"""
書き出しに入れる画像の点検。

    python tools/check_export_images.py

書き出し設定（export_presets.cfg）は「全リソース」なので、使っていない画像も
除外フィルターに書かない限り exe に入る。そこで次の 2 つを調べて表示する。

  A. どこからも使われていないのに、除外されていない画像（容量の無駄）
  B. 除外しているのに、どこかで使われている画像（書き出すと絵が消える。こちらは必ず直す）

「使われている」は、シーン・リソース・スクリプトなどにパスか uid かファイル名が
書かれていること。次のものは名前を組み立てて読むので、別に扱う。

  - 立ち絵の「OB_a_eye.png」「OB_a_mouth.png」（cutscene.gd）。元の「OB_a.png」が
    使われていれば使われているとみなす
  - 3D モデル（.fbx / .blend など）が中で名前を持っている画像（skin.png など）と、
    モデルと同じフォルダの画像（取り込みで取り出されたテクスチャ）

除外フィルターに足すときは、export_presets.cfg の exclude_filter に
カンマ区切りで書く（Windows Desktop と Web の両方）。
"""
import fnmatch
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
IMG = {".png", ".jpg", ".jpeg", ".webp", ".svg", ".bmp", ".tga", ".exr", ".hdr"}
SKIP_DIRS = {".godot", ".git", "build", "Blender", "tools"}
TEXT_EXT = (".tscn", ".tres", ".gd", ".gdshader", ".cfg", ".godot", ".json", ".gdextension")
MODEL_EXT = (".fbx", ".blend", ".glb", ".gltf", ".obj")


def walk(skip=SKIP_DIRS):
    for dp, dn, fn in os.walk(ROOT):
        dn[:] = [d for d in dn if d not in skip]
        if (Path(dp) / ".gdignore").exists():
            dn[:] = []
            continue
        for f in fn:
            yield Path(dp) / f


def rel(p: Path) -> str:
    return p.relative_to(ROOT).as_posix()


def read_presets() -> dict[str, list[str]]:
    text = (ROOT / "export_presets.cfg").read_text(encoding="utf-8")
    out = {}
    for m in re.finditer(r'^\[preset\.\d+\]\s*\nname="([^"]*)"(.*?)^exclude_filter="([^"]*)"',
                         text, re.S | re.M):
        out[m.group(1)] = [s.strip() for s in m.group(3).split(",") if s.strip()]
    return out


def excluded(path: str, patterns: list[str]) -> bool:
    return any(fnmatch.fnmatchcase(path, pat) for pat in patterns)


def main() -> int:
    texts: list[tuple[str, str]] = []      # (パス, 中身)
    models: list[tuple[str, bytes]] = []
    for p in walk():
        if p.name == "export_presets.cfg":
            continue
        if p.suffix in TEXT_EXT:
            texts.append((rel(p), p.read_text(encoding="utf-8", errors="ignore")))
        elif p.suffix == ".efkefc":
            texts.append((rel(p), p.read_bytes().decode("utf-16-le", errors="ignore")))
        elif p.suffix.lower() in MODEL_EXT:
            models.append((rel(p), p.read_bytes()))
    images = [p for p in walk(SKIP_DIRS | {"addons"}) if p.suffix.lower() in IMG]

    bad = 0
    for name, pats in read_presets().items():
        # 除外したファイルの中に書かれていても「使われている」には数えない
        # （Web 版は Effekseer ごと外しているので、エフェクトの画像も要らない）
        big = "\n".join(t for r, t in texts if not excluded(r, pats))
        live_models = [(r, b) for r, b in models if not excluded(r, pats)]
        model_dirs = {str(Path(r).parent) for r, _ in live_models}

        def used(p: Path) -> bool:
            r = rel(p)
            imp = p.with_name(p.name + ".import")
            uid = None
            if imp.exists():
                m = re.search(r'uid="(uid://[^"]+)"', imp.read_text(encoding="utf-8"))
                uid = m and m.group(1)
            if ("res://" + r) in big or (uid and uid in big) or p.name in big:
                return True
            # モデルが中で名前を持っている画像と、モデルの取り込みで取り出された画像
            # （player_8_LOW_basecolor.png.png のように、モデルの横に置かれる）
            if any(p.name.encode("utf-8") in b for _, b in live_models):
                return True
            if str(Path(r).parent) in model_dirs:
                return True
            m = re.match(r"(.+)_(eye|mouth)(\.\w+)$", p.name)
            if m:
                return used(p.with_name(m.group(1) + m.group(3)))
            return False

        unused = [p for p in images if not used(p) and not excluded(rel(p), pats)]
        broken = [p for p in images if used(p) and excluded(rel(p), pats)]
        print(f"== {name}")
        if unused:
            size = sum(p.stat().st_size for p in unused) / 1e6
            print(f"  A. 使っていないのに書き出しに入る画像 {len(unused)} 個 ({size:.1f}MB)")
            for p in sorted(unused, key=lambda p: -p.stat().st_size):
                print(f"     {p.stat().st_size / 1e6:6.2f}MB  {rel(p)}")
        else:
            print("  A. 使っていない画像はすべて除外済み")
        if broken:
            bad += len(broken)
            print(f"  B. 【要修正】除外しているのに使われている画像 {len(broken)} 個")
            for p in broken:
                print(f"     {rel(p)}")
        else:
            print("  B. 除外した画像はどれも使われていない")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
