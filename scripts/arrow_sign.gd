@tool
class_name ArrowSign
extends TerrainSprite
##
## 矢印の看板（電光掲示板ふう）。TerrainSprite に、光の色と流れる速さの設定を足したもの。
##
## 中身は resources/shader/arrow_sign.gdshader が描く（LED の点の並びと、矢印の先へ流れる「>」の帯）。
## ここの値を変えると、エディタでもその場で変わる。矢印ごとに別の色・速さにできる。
## 何本かまとめて変えたいときは、矢印を複数選んでからインスペクターで変える。
##
## 形はローカル座標で先が +X 側になるように描き、向きは回転で付ける。
## 縁取り・影などは TerrainSprite の設定がそのまま使える
##

const SIGN_SHADER := preload("res://resources/shader/arrow_sign.gdshader")

@export_group("矢印の看板")
## 光の帯の先頭の色
@export var head_color := Color(1.0, 0.85, 0.3):
	set(value):
		head_color = value
		_apply_sign()

## 光の帯の後ろの色（先頭からこの色へ変わりながら暗くなる）
@export var tail_color := Color(1.0, 0.38, 0.05):
	set(value):
		tail_color = value
		_apply_sign()

## 消えている点の色
@export var off_color := Color(0.16, 0.1, 0.04):
	set(value):
		off_color = value
		_apply_sign()

## 地の板の色（点の無い所）
@export var panel_color := Color(0.03, 0.035, 0.05):
	set(value):
		panel_color = value
		_apply_sign()

## 流れる速さ (px/秒)。マイナスにすると矢印の根元の方へ流れる。0 で止まる
@export_range(-400.0, 400.0, 1.0, "or_greater", "or_less") var speed := 90.0:
	set(value):
		speed = value
		_apply_sign()

## 光っている点の明るさ。1 を超えた分が画面のグレアでにじむ
@export_range(0.0, 4.0, 0.05) var emission := 1.8:
	set(value):
		emission = value
		_apply_sign()


func _ready() -> void:
	super._ready()
	_apply_sign()


## 自分のマテリアルへ値を書く。マテリアルが看板のシェーダーでなければ作り直す。
## TerrainSprite が _ready でマテリアルを自分専用に複製してから書くので、
## ほかの矢印には乗らない（読み込み前の setter では書かない）
func _apply_sign() -> void:
	if not is_node_ready():
		return
	var mat := material as ShaderMaterial
	if mat == null or mat.shader != SIGN_SHADER:
		mat = ShaderMaterial.new()
		mat.shader = SIGN_SHADER
		material = mat
	mat.set_shader_parameter(&"head_color", head_color)
	mat.set_shader_parameter(&"tail_color", tail_color)
	mat.set_shader_parameter(&"off_color", off_color)
	mat.set_shader_parameter(&"panel_color", panel_color)
	mat.set_shader_parameter(&"speed", speed)
	mat.set_shader_parameter(&"emission", emission)
