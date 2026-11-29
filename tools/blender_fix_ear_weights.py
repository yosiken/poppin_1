# キャラクター（body）の耳の重みを付け直す Blender スクリプト。
#
# 使い方: Blender で resources/model/player_8.blend を開き、Scripting タブの
#         テキストエディタでこのファイルを開いて「スクリプト実行」（Alt+P）。保存は自分でする。
#
# 直す理由: 前の重みは ear.L / ear.R が帽子の上半分（頭頂からおでこまで）に広く付いていて、
#   耳のボーンを回すと帽子全体がゆがんでいた。先の ear.L.001 / ear.R.001 は先端しか持っていなかった。
#
# 新しい重み:
#   - 耳の出っ張り（ボーンの軸のまわり）だけに付ける。軸から離れるほど、また付け根より
#     下へ行くほど薄くして、帽子へなめらかにつなぐ
#   - 付け根に近い所は ear.L、先へ行くほど ear.L.001 へ移る
#   - 耳から外した分の重みは、その頂点がもともと持っていた耳以外のボーン
#     （face / spine.006 など）へ配り直す。髪の重みは触らない
# 何度実行しても同じ結果になる。

import bpy
from mathutils import Vector

BODY_NAME = "body"
ARMATURE_NAME = "metarig"
HEAD_GROUP = "face"           # 耳以外のボーンを持っていない頂点の受け皿

# 耳の太さ（ワールド単位）。軸からこの距離までは耳そのもの、その外側で帽子へなじませる
EAR_CORE = 0.13
EAR_FADE = 0.30
# 付け根の少し下から耳とみなす（付け根(0)〜先端(1)の割合）
BASE_FADE_FROM = -0.7
BASE_FADE_TO = 0.15
# 先のボーンへ移り始める所と移り終わる所
TIP_FROM = 0.45
TIP_TO = 0.85


def ramp(x, a, b):
    if x <= a:
        return 0.0
    if x >= b:
        return 1.0
    t = (x - a) / (b - a)
    return t * t * (3 - 2 * t)


def main():
    body = bpy.data.objects[BODY_NAME]
    arm = bpy.data.objects[ARMATURE_NAME]
    if bpy.context.object and bpy.context.object.mode != 'OBJECT':
        bpy.ops.object.mode_set(mode='OBJECT')
    bones = arm.data.bones
    sides = {}
    for side in ("L", "R"):
        root, tip = bones[f"ear.{side}"], bones[f"ear.{side}.001"]
        base = arm.matrix_world @ root.head_local
        end = arm.matrix_world @ tip.tail_local
        sides[side] = (base, end)

    vg = body.vertex_groups
    ear_names = ["ear.L", "ear.L.001", "ear.R", "ear.R.001"]
    for n in ear_names + [HEAD_GROUP]:
        if vg.get(n) is None:
            vg.new(name=n)
    ear_idx = {vg[n].index for n in ear_names}
    mw = body.matrix_world
    me = body.data
    changed = 0
    for v in me.vertices:
        p = mw @ v.co
        side = "L" if p.x > 0 else "R"
        base, end = sides[side]
        axis = end - base
        s = (p - base).dot(axis) / axis.length_squared
        d = (p - (base + axis * max(min(s, 1.0), 0.0))).length
        f = (1.0 - ramp(d, EAR_CORE, EAR_FADE)) * ramp(s, BASE_FADE_FROM, BASE_FADE_TO)

        old = {e.group: e.weight for e in v.groups}
        had_ear = any(g in ear_idx for g in old)
        if f <= 0.001 and not had_ear:
            continue
        # 耳以外の重みを、合計が (1 - f) になるよう配り直す
        rest = {g: w for g, w in old.items() if g not in ear_idx and w > 0.0}
        hair = {g: w for g, w in rest.items() if vg[g].name.startswith("hair")}
        others = {g: w for g, w in rest.items() if g not in hair}
        hair_sum = sum(hair.values())
        room = max(1.0 - f - hair_sum, 0.0)
        f = min(f, 1.0 - hair_sum)
        tot = sum(others.values())
        for g in ear_idx:
            vg[g].remove([v.index])
        if tot > 0.0:
            for g, w in others.items():
                vg[g].add([v.index], w / tot * room, 'REPLACE')
        elif room > 0.0:
            vg[HEAD_GROUP].add([v.index], room, 'REPLACE')
        if f > 0.001:
            w_tip = ramp(s, TIP_FROM, TIP_TO)
            if f * (1.0 - w_tip) > 0.001:
                vg[f"ear.{side}"].add([v.index], f * (1.0 - w_tip), 'REPLACE')
            if f * w_tip > 0.001:
                vg[f"ear.{side}.001"].add([v.index], f * w_tip, 'REPLACE')
        changed += 1

    counts = {n: 0 for n in ear_names}
    for v in me.vertices:
        for e in v.groups:
            n = vg[e.group].name
            if n in counts and e.weight > 0.01:
                counts[n] += 1
    print("ear weights rebuilt. vertices touched:", changed, "per group:", counts)


main()
