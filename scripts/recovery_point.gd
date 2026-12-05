@tool
class_name RecoveryPoint
extends Marker2D
##
## 復帰地点の印。RecoveryPoints の下に、ふつうの Marker2D と混ぜて置く。
##
## easy_only を入れた点は、難易度 EASY のときだけ使う（Settings.Difficulty）。
## 通る順に並べること。並び順がそのまま「先へ進んだ順」になる（Game._update_checkpoint）。
## ふつうの点は Marker2D のままでよい（このスクリプトが無い点は easy_only = false 扱い）。
##
## エディタでは EASY 用の点を緑の丸と「E」で描く。ゲーム中は何も描かない
##

## 難易度 EASY のときだけ使う
@export var easy_only := true:
	set(value):
		easy_only = value
		queue_redraw()

const EASY_COLOR := Color(0.3, 1.0, 0.45)
const NORMAL_COLOR := Color(1.0, 0.85, 0.3)


func _draw() -> void:
	if not Engine.is_editor_hint():
		return
	var c := EASY_COLOR if easy_only else NORMAL_COLOR
	draw_arc(Vector2.ZERO, 28.0, 0.0, TAU, 32, c, 4.0)
	var font := ThemeDB.fallback_font
	var text := "E" if easy_only else "N"
	draw_string(font, Vector2(-10, -36), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 28, c)


## 点が EASY 用か。スクリプトの付いていない Marker2D はふつうの点
static func is_easy_only(point: Node) -> bool:
	return point is RecoveryPoint and (point as RecoveryPoint).easy_only
