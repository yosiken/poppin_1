@tool
class_name Stage
extends Node2D
##
## 1ステージぶんの地形・ゴール・開始位置をまとめたもの。
##
## 構成:
##   Stage (このスクリプト)
##   ├── Terrain (StaticBody2D)
##   │   └── CollisionPolygon2D × N
##   ├── Goal (Area2D)
##   └── Spawn (Marker2D)   ← プレイヤーの開始位置
##
## Game 側がこれを読み込み、Spawn へプレイヤーを置いて Goal を監視する。
##

## ステージ選択に出す表示名。空ならシーン名が使われる
@export var display_name := ""

## この面が自前の背景を持つか。入れると Main の共通背景(Background)を隠す。
## 背景はこのシーンの中に置くこと（遊んでいる間だけ出て、抜ければ元に戻る）
@export var hide_world_background := false

## カメラの可動範囲。シーン内の CameraBounds（4点のポリゴン）の外接矩形。
## エディタで頂点をドラッグすれば範囲が変わるので、数値を打ち込む必要がない。
## ノードが無い場合はサイズ0を返し、カメラ制限も落下判定も掛からなくなる
var camera_bounds: Rect2:
	get:
		return _camera_bounds()

@export_group("Look")
## このステージの色調補正（ScreenFilter の .tres）。背景と地形だけに掛かり、
## プレイヤー・イベント・UI には掛からない。空なら補正しない。
## 例: resources/screen_filter_dusk.tres（夕暮れ）
@export var screen_filter: ScreenFilter
## 地形の縁取りの線（縞の線）に色調補正を掛けない（補正のあとに描いたのと同じ色で見える）。
## screen_filter があるときだけ効く。線より手前の絵（岩の壁・ゴールなど）に隠れている所は隠れたまま。
## 滑る面の線と、奥の飾り（BackGraphics など z_index がマイナスの所）の線は補正が掛かったまま
@export var outline_unfiltered := true
## ゲーム中は地形の塗りつぶし（TerrainPolygon の緑や茶色）を描かない。
## 見た目の絵（TerrainSprite）で覆われている地形だけが対象で、
## ハザードと、絵の付いていない地形は描いたまま残す（見えない床・壁にしないため）。
## エディタでは常に描く
@export var hide_terrain_fill := true

@export_group("Event")
## ステージ開始時に再生するイベント
@export var intro: CutsceneData
## ゴール到達後に再生するイベント
@export var outro: CutsceneData


## CameraBounds はカメラの範囲を決めるための目印で、エディタで範囲が見えるよう
## 黄色く（15%）塗ってある。ゲーム中も見えていると、その下に描かれる背景やゴールの絵が
## 黄色く濁るので隠す。範囲はポリゴンの頂点から読むので、隠しても変わらない
func _ready() -> void:
	if Engine.is_editor_hint():
		return
	var bounds := get_node_or_null(^"CameraBounds") as CanvasItem
	if bounds:
		bounds.visible = false
	if hide_terrain_fill:
		_hide_covered_terrain_fill()
	if screen_filter != null and outline_unfiltered:
		_mark_outlines_unfiltered()


## 地形の縁取りの線に色調補正を掛けないようにする（TerrainSprite.outline_unfiltered）。
## 奥の飾り（z がマイナス）は背景の一部なので、補正を掛けたままにする
func _mark_outlines_unfiltered() -> void:
	for n in find_children("*", "TerrainSprite", true, false):
		var s := n as TerrainSprite
		if s != null and _absolute_z(s) >= 0:
			s.outline_unfiltered = true


## 親をたどって、実際に描かれる z_index を出す
static func _absolute_z(item: CanvasItem) -> int:
	var z := 0
	var n: Node = item
	while n != null:
		var c := n as CanvasItem
		if c != null:
			z += c.z_index
			if not c.z_as_relative:
				break
		n = n.get_parent()
	return z


## 見た目の絵で覆われている地形の塗りつぶしを消す。
##
## 地形ごとに、ステージ内の TerrainSprite を全部くり抜いてみて、
## 元の面積の 75% 以上が隠れていれば「絵で覆われている」とみなす。
## 絵は角を丸めたり端を細くしたりしていて、当たり判定より数 px 内側にある。
## そのすき間（全体の数 %）から塗りつぶしが覗いていたので、ぴったり覆われていなくても消す。
## 絵の無い地形はほぼ 0% なので取り違えない
## ハザード（Hazard の子）は溶岩のマテリアルをこの塗りつぶしに掛けて見せているので触らない。
## 覆われていない地形は名前を出しておく（絵を足せばそこも消える）
func _hide_covered_terrain_fill() -> void:
	var visuals: Array[PackedVector2Array] = []
	for n in find_children("*", "TerrainSprite", true, false):
		var spr := n as TerrainSprite
		if spr.is_visible_in_tree() and spr.polygon.size() >= 3:
			visuals.append(spr.global_transform * spr.polygon)
	var left: Array[String] = []
	for n in find_children("*", "TerrainPolygon", true, false):
		var tp := n as TerrainPolygon
		if tp.get_parent() is Hazard or tp.material != null or tp.polygon.size() < 3:
			continue
		if _covered(tp.global_transform * tp.polygon, visuals):
			tp.fill_hidden = true
		else:
			left.append(str(get_path_to(tp)))
	if not left.is_empty():
		print("Stage: %s の地形のうち、見た目の絵が無いので塗りつぶしを残したもの: %s" % [name, ", ".join(left)])


static func _covered(poly: PackedVector2Array, visuals: Array[PackedVector2Array]) -> bool:
	var area := absf(_area(poly))
	if area <= 0.0:
		return true
	var rest: Array[PackedVector2Array] = [poly]
	for v in visuals:
		var next: Array[PackedVector2Array] = []
		for r in rest:
			next.append_array(Geometry2D.clip_polygons(r, v))
		rest = next
		if rest.is_empty():
			return true
	# くり抜いた残りには外形と穴が混ざる。向きが逆なので、符号付きで足せば穴のぶんが引かれる
	var remain := 0.0
	for r in rest:
		remain += _area(r)
	return absf(remain) < area * 0.25


static func _area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		a += p.x * q.y - q.x * p.y
	return a * 0.5


## CameraBounds のポリゴンを囲む矩形を返す。
## 頂点は4点を想定しているが、回転や余分な頂点があっても外接矩形として扱う
func _camera_bounds() -> Rect2:
	var node := get_node_or_null(^"CameraBounds") as Polygon2D
	if node == null or node.polygon.size() < 3:
		push_warning("Stage: %s に CameraBounds（4点のポリゴン）がありません" % name)
		return Rect2()
	var rect := Rect2(node.to_global(node.polygon[0]), Vector2.ZERO)
	for i in range(1, node.polygon.size()):
		rect = rect.expand(node.to_global(node.polygon[i]))
	return rect


## 復帰地点の一覧。RecoveryPoints の下に Marker2D を進行順に並べる。
## 無ければ空。その場合は落下時に Spawn へ戻る
func get_recovery_points() -> Array[Marker2D]:
	var out: Array[Marker2D] = []
	# 直下とは限らない（Spawn の子に置かれているステージがある）ので探して回る。
	# 直下だけを見ていた頃は、そのステージだけ復帰地点が無い扱いになっていた
	var host := find_child("RecoveryPoints", true, false)
	if host == null:
		return out
	for c in host.get_children():
		if c is Marker2D:
			out.append(c as Marker2D)
	return out


## 触れると死亡する床の一覧
func get_hazards() -> Array[Hazard]:
	var out: Array[Hazard] = []
	_collect_hazards(self, out)
	return out


func _collect_hazards(n: Node, out: Array[Hazard]) -> void:
	if n is Hazard:
		out.append(n as Hazard)
	for c in n.get_children():
		_collect_hazards(c, out)


## プレイヤーの開始位置。Spawn が無ければ原点
func get_spawn_position() -> Vector2:
	var marker := get_node_or_null(^"Spawn") as Marker2D
	return marker.global_position if marker else global_position


## このステージのゴール。無ければ null
func get_goal() -> Goal:
	return _find_goal(self)


func _find_goal(n: Node) -> Goal:
	if n is Goal:
		return n as Goal
	for c in n.get_children():
		var found := _find_goal(c)
		if found:
			return found
	return null


func get_display_name() -> String:
	return display_name if display_name != "" else name
