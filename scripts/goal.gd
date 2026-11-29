@tool
class_name Goal
extends Area2D
##
## 到達するとゲームクリアになるゴール。
##
## 設計方針:
##   - 判定形状は子の Sprite2D のテクスチャから実行時に組み立てる。
##     画像を差し替えてもシーンを触らずに追従する（@tool なのでエディタでも即反映）
##   - クリアの見せ方は built_in_overlay を false にすれば差し替えられる。
##     その場合は reached シグナルを拾って自前のUIを出すこと
##

## 到達した瞬間に飛ぶ。引数は開始からの経過秒
signal reached(clear_time: float)

## 判定範囲からこれだけ外に中心があっても「触れている」とみなす (px)。
## プレイヤーはカプセルなので、中心が矩形の外でも体は入っている
const BODY_SLACK := 64.0

# ─────────────────────────────── 設定
## 判定範囲。スプライトの見た目に対する倍率。
## 1.0 だと絵の端をかすめただけでクリアになるので、既定では少し内側に絞る
@export_range(0.1, 2.0, 0.05) var hit_scale := 0.7:
	set(value):
		hit_scale = value
		_apply_shape()

## クリア時に組み込みのオーバーレイを出すか
@export var built_in_overlay := true

## アイテムの絵を黒いシルエットにし、白い縁と光を付けて逆光のように見せる。
## 何のアイテムかが分かるとシナリオのネタバレになるため。
## ゲーム中だけ効く（エディタでは元の絵のまま見える）
@export var silhouette := true

const SILHOUETTE_SHADER := preload("res://resources/shader/goal_silhouette.gdshader")
## 縁と光を描くために、絵の周りへ足す透明な余白（テクスチャのpx）。
## シェーダーの glow_width より大きくする
const SILHOUETTE_PAD := 12
## クリア表示の見出しのフォント（Noto Sans JP Black）
const HEADING_FONT := preload("res://resources/font/font_heading.tres")

# ─────────────────────────────── 内部状態
var _sprite: Sprite2D
var _shape_node: CollisionShape2D
var _rect: RectangleShape2D
## 判定の大きさに使う1コマの大きさ。シルエット用に余白付きの絵へ差し替えたあとも、
## 元の絵の大きさで判定を作るために覚えておく
var _frame_size := Vector2.ZERO
var _reached := false
## 経過時間。実時間ではなく物理ステップの積算で測る
var _elapsed := 0.0
var _overlay: CanvasLayer
## ツリーに入って最初の物理フレームを終えるまでは判定を受け付けない。
## ステージ差し替えの瞬間に、前のステージでの立ち位置で計算された
## 接触通知が遅れて届くため
var _armed := false


# ═══════════════════════════════ ライフサイクル

func _ready() -> void:
	_apply_shape()
	set_physics_process(not Engine.is_editor_hint())
	if Engine.is_editor_hint():
		return
	if silhouette:
		_apply_silhouette()
	body_entered.connect(_on_body_entered)


## クリアタイムは実時間ではなく物理ステップの積算で測る。
##   - 表示FPSや処理落ちでタイムが変わらない（非力なマシンが不利にならない）
##   - ツリーを止めている間は進まないので、イベント・見出し・復帰の暗転が
##     自動的にタイムから除外される
func _physics_process(delta: float) -> void:
	if _reached:
		return
	if not _armed:
		_armed = true          # 差し替え直後の1フレームは判定も時間も動かさない
		return
	_elapsed += delta


func _unhandled_input(event: InputEvent) -> void:
	if not _reached or Engine.is_editor_hint():
		return
	if event.is_action_pressed(&"pogo_retry"):
		get_viewport().set_input_as_handled()
		get_tree().reload_current_scene()


# ═══════════════════════════════ 到達判定

## デバッグ用。触れたときと同じ処理をそのまま走らせる。
## 判定を迂回した別処理にすると、デバッグと本番で挙動がずれるので通常経路を使う
func force_reach(body: Node2D) -> void:
	_on_body_entered(body, true)


## forced はデバッグの強制クリア用。位置に関係なく通す
func _on_body_entered(body: Node2D, forced := false) -> void:
	if _reached or not body.is_in_group(&"player"):
		return
	if not forced and (not _armed or not _really_overlaps(body)):
		return
	_reached = true

	var clear_time := _elapsed
	print("[Goal] クリア %.2f 秒" % clear_time)

	# プレイヤーを止める。velocity を残すと見た目側が振れ続ける
	var player := body as PogoPlayer
	if player:
		player.velocity = Vector2.ZERO
		player.set_physics_process(false)
		# 傾いたまま止まると、勝利モーションも斜めのまま踊り続けるのでまっすぐに戻す
		player.reset_tilt()

	reached.emit(clear_time)
	if built_in_overlay:
		_show_overlay(clear_time)


## 本当に判定範囲へ入っているかを座標で確かめる。
##
## ステージを差し替えた直後、前のステージでの立ち位置を元に計算された
## body_entered が1フレーム遅れて届くことがある。ステージ1とステージ2の
## ゴールは世界座標で重なっているため、これを信じると2面が始まった瞬間に
## クリアになっていた
func _really_overlaps(body: Node2D) -> bool:
	if _rect == null or _shape_node == null:
		return true
	var local := to_local(body.global_position) - _shape_node.position
	var half := _rect.size * _shape_node.scale * 0.5 + Vector2(BODY_SLACK, BODY_SLACK)
	return absf(local.x) <= half.x and absf(local.y) <= half.y


# ═══════════════════════════════ 形状構築

## Sprite2D のテクスチャサイズから判定用の矩形を組み立てる
func _apply_shape() -> void:
	# エクスポートの setter はシーン読み込み中にも呼ばれる。その時点では
	# 子ノードがまだ無いので、Sprite が見つからない間は何もしない
	if not is_inside_tree():
		return
	if _sprite == null:
		_sprite = get_node_or_null(^"Sprite") as Sprite2D
	if _sprite == null or _sprite.texture == null:
		return

	# 名前ではなく型で既存の形状を探す。名前で引くと、取りこぼしたときに
	# Godot が "Hit2" のような別名で二つ目を作ってしまう
	if _shape_node == null or not is_instance_valid(_shape_node):
		for c in get_children():
			if c is CollisionShape2D:
				_shape_node = c as CollisionShape2D
				break
	if _shape_node == null:
		_shape_node = CollisionShape2D.new()
		_shape_node.name = "Hit"
		add_child(_shape_node)
		if Engine.is_editor_hint() and get_tree():
			_shape_node.owner = get_tree().edited_scene_root

	if _rect == null:
		_rect = _shape_node.shape as RectangleShape2D
	if _rect == null:
		_rect = RectangleShape2D.new()
		_shape_node.shape = _rect

	# スプライトシートの場合、見えているのは1コマぶんなので frame の大きさで測る
	if _frame_size == Vector2.ZERO:
		_frame_size = _sprite.texture.get_size()
		_frame_size.x /= float(maxi(_sprite.hframes, 1))
		_frame_size.y /= float(maxi(_sprite.vframes, 1))
	_rect.size = _frame_size * _sprite.scale * hit_scale
	_shape_node.position = _sprite.position


# ═══════════════════════════════ シルエット

## 見えている1コマを切り出し、周りに余白を足したテクスチャへ差し替えて、
## シルエットのシェーダーを掛ける。
##
## 食べ物の絵（foods.png）は1コマ 80px で、絵がコマの端まで届いている。
## そのままだと縁と光を描く場所が無く、隣のコマの絵も拾ってしまうので切り出す
func _apply_silhouette() -> void:
	if _sprite == null or _sprite.texture == null:
		return
	var src := _sprite.texture.get_image()
	if src == null:
		return
	if src.is_compressed():
		src.decompress()
	src.convert(Image.FORMAT_RGBA8)
	var cols := maxi(_sprite.hframes, 1)
	var rows := maxi(_sprite.vframes, 1)
	var fw := src.get_width() / cols
	var fh := src.get_height() / rows
	var region := Rect2i(_sprite.frame_coords.x * fw, _sprite.frame_coords.y * fh, fw, fh)
	if _sprite.region_enabled:
		region = Rect2i(_sprite.region_rect)
	var out := Image.create(region.size.x + SILHOUETTE_PAD * 2, region.size.y + SILHOUETTE_PAD * 2,
		false, Image.FORMAT_RGBA8)
	out.blit_rect(src, region, Vector2i(SILHOUETTE_PAD, SILHOUETTE_PAD))
	# 余白は上下左右に同じだけ足すので、中心（＝見た目の位置）は変わらない
	_sprite.region_enabled = false
	_sprite.hframes = 1
	_sprite.vframes = 1
	_sprite.frame = 0
	_sprite.texture = ImageTexture.create_from_image(out)
	var mat := ShaderMaterial.new()
	mat.shader = SILHOUETTE_SHADER
	_sprite.material = mat


# ═══════════════════════════════ クリア表示

func _show_overlay(clear_time: float) -> void:
	_overlay = CanvasLayer.new()
	_overlay.layer = 64          # チューナー(128)より下、ゲーム画面より上
	add_child(_overlay)

	var back := ColorRect.new()
	back.color = Color(0.05, 0.06, 0.09, 0.55)
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.add_child(back)

	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 16)
	_overlay.add_child(box)

	_add_label(box, "GAME CLEAR", 64, Color(1.0, 0.92, 0.4), HEADING_FONT)
	_add_label(box, "TIME  %.2f" % clear_time, 32, Color(0.9, 0.94, 1.0), HEADING_FONT)
	_add_label(box, "[R / △] RETRY", 20, Color(0.65, 0.7, 0.8))


func _add_label(parent: Node, text: String, size: int, color: Color, font: Font = null) -> void:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if font:
		label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	parent.add_child(label)
