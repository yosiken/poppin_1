class_name ScreenFilterRect
extends ColorRect
##
## ステージの色調補正を掛ける、画面を覆う板。Main（game.gd）が1枚作って、
## StageHost のすぐ後ろ（Player より前）に置く。
##
## 画面の絵を読んで補正するシェーダー（screen_filter.gdshader）を貼ってあるので、
## この板より先に描かれたもの（背景・ステージ）だけが補正される。
## カメラが動いても画面を覆い続けるよう、毎フレーム見えている範囲に合わせる。
##

const SHADER := preload("res://resources/shader/screen_filter.gdshader")

var _filter: ScreenFilter
var _mat: ShaderMaterial
## 画面のいちばん奥に敷く、背景色の板。transparent_bg にすると、背景の絵の隙間
## （空の切れ目など）が背景色（game.gd の PLAY_CLEAR_COLOR）ではなく透明の黒になる。
## 透明度 0 は線の「補正しない」印と同じなので、補正も掛からず黒く抜けていた。
## 背景色で塗りつぶしておけば、今までどおり背景色に補正が掛かる
var _backdrop: ColorRect

## 補正の直前で画面の写しを取り直す BackBufferCopy（game.gd が作って、この板のすぐ前に置く）。
## 補正を掛けていない間は消しておき、写しの手間を省く
var back_buffer: BackBufferCopy


func _ready() -> void:
	# ツリーが止まっている間（ステージ開始の見出し・会話）も画面に合わせ続ける。
	# 止まったままだと、読み込み直後の見出しの間は大きさ 0 のままで、補正が掛からなかった
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	color = Color.WHITE
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	material = _mat
	_backdrop = ColorRect.new()
	_backdrop.name = "Backdrop"
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrop.z_as_relative = false
	_backdrop.z_index = RenderingServer.CANVAS_ITEM_Z_MIN
	_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_backdrop)
	visible = false


## 掛けるフィルターを替える。null で外す
func apply(filter: ScreenFilter) -> void:
	if _filter == filter:
		return
	if _filter != null and _filter.changed.is_connected(_push):
		_filter.changed.disconnect(_push)
	_filter = filter
	if _filter != null:
		_filter.changed.connect(_push)
	_push()


func _push() -> void:
	visible = _filter != null
	if back_buffer != null:
		back_buffer.visible = visible
	# 補正を掛けている間だけ、画面を「透明にできる」扱いにする。
	# Godot は透明にできない画面だと、絵を描いても画面の透明度を書き換えない。
	# 地形の縁取りの線は透明度 0 を「補正しない」印にしていて（outline_unfiltered.gdshader）、
	# 線の上に絵が重なったら透明度が 1 に戻ってほしいので、書き換わる設定にする。
	# 背景の絵が画面全体を覆い、この板も透明度 1 で上書きするので、見た目は変わらない
	var vp := get_viewport()
	if vp != null:
		vp.transparent_bg = visible
	if _filter == null or _mat == null:
		return
	_mat.set_shader_parameter(&"shadow_color", _filter.shadow_color)
	_mat.set_shader_parameter(&"midtone_color", _filter.midtone_color)
	_mat.set_shader_parameter(&"highlight_color", _filter.highlight_color)
	_mat.set_shader_parameter(&"tone_strength", _filter.tone_strength)
	_mat.set_shader_parameter(&"saturation", _filter.saturation)
	_mat.set_shader_parameter(&"contrast", _filter.contrast)
	_mat.set_shader_parameter(&"brightness", _filter.brightness)
	_mat.set_shader_parameter(&"tint", _filter.tint)
	_mat.set_shader_parameter(&"vignette", _filter.vignette)
	_mat.set_shader_parameter(&"vignette_color", _filter.vignette_color)


## 見えている範囲をぴったり覆う（ワールド座標）
func _process(_delta: float) -> void:
	if not visible:
		return
	var inv := get_viewport().get_canvas_transform().affine_inverse()
	var view := get_viewport_rect().size
	global_position = inv.origin
	size = view * inv.get_scale()
	_backdrop.color = RenderingServer.get_default_clear_color()
