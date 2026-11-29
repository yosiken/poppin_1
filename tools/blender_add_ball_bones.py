# ボール（ball）の羽と尾に、2本ずつボーンを足して重みを付ける Blender スクリプト。
#
# 使い方: Blender で player_8.blend を開き、Scripting タブのテキストエディタで
#         このファイルを開いて「スクリプト実行」（Alt+P）。保存は自分でする。
#
# 足すボーン（どれも、ボールを動かしている根のボーン "Bone" の子）
#   wing.L → wing.L.001   左の羽（+X 側）
#   wing.R → wing.R.001   右の羽（-X 側）
#   tail   → tail.001     尾（後ろ、+Y 側）
# どのボーンも Z 軸が上を向くようにしてある（Y 軸はボーンの向き）。
#   羽を上下にはばたかせる: X 軸まわり（左右とも + で上がる）
#   尾を左右に振る: Z 軸まわり
#   （Y 軸まわりはボーンの向きを軸にしたねじれになる）
#
# 重みは、羽・尾の付け根から先へ向かって Bone → 1本目 → 2本目 と移る。
# 体の球の部分と足・目・くちばしは、今までどおり Bone だけ。
# 何度実行しても同じ結果になる（前に足したボーンと重みは作り直す）。
#
# ゲームの PlayerVisual は「ボールのスケルトンの0番のボーン（根）」を伸び縮みさせて
# いるので、根の Bone は先頭のまま残す。子のボーンは一緒に伸び縮みする。

import bpy
from mathutils import Vector

ARMATURE_NAME = "Armature"
BALL_NAME = "ball"
ROOT_BONE = "Bone"

# ボーンの位置（ワールド座標。ボールの形から測った値）
# 羽: 付け根は体の横、先は外側・少し後ろ・少し上
WING_L = [Vector((0.56, 0.06, 0.60)), Vector((0.69, 0.15, 0.64)), Vector((0.82, 0.25, 0.69))]
# 尾: 体の後ろの下から、後ろへまっすぐ
TAIL = [Vector((0.0, 0.44, 0.21)), Vector((0.0, 0.72, 0.17)), Vector((0.0, 1.01, 0.16))]


def mirror_x(points):
    return [Vector((-p.x, p.y, p.z)) for p in points]


CHAINS = {
    "wing.L": WING_L,
    "wing.R": mirror_x(WING_L),
    "tail": TAIL,
}


def connected_parts(me):
    """つながった頂点のかたまりごとに、頂点番号の集合を返す"""
    adj = [[] for _ in me.vertices]
    for e in me.edges:
        a, b = e.vertices
        adj[a].append(b)
        adj[b].append(a)
    seen = [False] * len(me.vertices)
    parts = []
    for s in range(len(me.vertices)):
        if seen[s]:
            continue
        seen[s] = True
        stack, comp = [s], []
        while stack:
            i = stack.pop()
            comp.append(i)
            for j in adj[i]:
                if not seen[j]:
                    seen[j] = True
                    stack.append(j)
        parts.append(set(comp))
    return parts


def ramp(x, a, b):
    """x が a 以下で 0、b 以上で 1、その間はなめらかに"""
    if x <= a:
        return 0.0
    if x >= b:
        return 1.0
    t = (x - a) / (b - a)
    return t * t * (3 - 2 * t)


def chain_weights(s):
    """付け根(0)〜先(1)の位置 s から、根・1本目・2本目の重み"""
    w1 = ramp(s, 0.0, 0.3)          # 付け根を少し出たら1本目
    w2 = ramp(s, 0.4, 0.7)          # 半分を過ぎたら2本目
    root = 1.0 - w1
    first = w1 * (1.0 - w2)
    second = w1 * w2
    return root, first, second


def main():
    arm = bpy.data.objects[ARMATURE_NAME]
    ball = bpy.data.objects[BALL_NAME]
    view_layer = bpy.context.view_layer

    if bpy.context.object and bpy.context.object.mode != 'OBJECT':
        bpy.ops.object.mode_set(mode='OBJECT')

    # ── ボーンを作る ──
    for ob in view_layer.objects:
        ob.select_set(False)
    arm.hide_set(False)
    arm.select_set(True)
    view_layer.objects.active = arm
    bpy.ops.object.mode_set(mode='EDIT')
    eb = arm.data.edit_bones
    inv = arm.matrix_world.inverted()
    root = eb[ROOT_BONE]
    for name in list(CHAINS) + [n + ".001" for n in CHAINS]:
        if name in eb:
            eb.remove(eb[name])
    for name, pts in CHAINS.items():
        parent = root
        for k, bname in enumerate([name, name + ".001"]):
            b = eb.new(bname)
            b.head = inv @ pts[k]
            b.tail = inv @ pts[k + 1]
            b.align_roll(inv.to_3x3() @ Vector((0, 0, 1)))
            b.parent = parent
            b.use_connect = k == 1
            b.use_deform = True
            parent = b
    bpy.ops.object.mode_set(mode='OBJECT')

    # ── ボールをアーマチュアで動くようにする（まだなら） ──
    if ball.parent != arm:
        mw = ball.matrix_world.copy()
        ball.parent = arm
        ball.parent_type = 'OBJECT'
        ball.matrix_parent_inverse = arm.matrix_world.inverted()
        ball.matrix_world = mw
    mod = next((m for m in ball.modifiers if m.type == 'ARMATURE'), None)
    if mod is None:
        mod = ball.modifiers.new("Armature", 'ARMATURE')
    mod.object = arm

    # ── 重みを付ける ──
    me = ball.data
    mw = ball.matrix_world
    world = [mw @ v.co for v in me.vertices]
    groups = {}
    for gname in [ROOT_BONE] + list(CHAINS) + [n + ".001" for n in CHAINS]:
        g = ball.vertex_groups.get(gname)
        if g is None:
            g = ball.vertex_groups.new(name=gname)
        groups[gname] = g
    for gname, g in groups.items():
        g.remove(list(range(len(me.vertices))))

    parts = connected_parts(me)
    body = max(parts, key=lambda p: max(world[i].x for i in p) - min(world[i].x for i in p))
    tail_part = max(parts, key=lambda p: sum(world[i].y for i in p) / len(p))

    def chain_s(p, pts):
        d = pts[2] - pts[0]
        return (p - pts[0]).dot(d) / d.length_squared

    counts = {n: 0 for n in groups}
    for i, p in enumerate(world):
        name = None
        if i in tail_part:
            name = "tail"
        elif i in body and abs(p.x) > 0.45:
            name = "wing.L" if p.x > 0 else "wing.R"
        if name is None:
            groups[ROOT_BONE].add([i], 1.0, 'REPLACE')
            counts[ROOT_BONE] += 1
            continue
        s = chain_s(p, CHAINS[name])
        r, a, b = chain_weights(s)
        for gname, w in ((ROOT_BONE, r), (name, a), (name + ".001", b)):
            if w > 0.001:
                groups[gname].add([i], w, 'REPLACE')
                counts[gname] += 1
    print("ball bones added. vertices per group:", counts)


main()
