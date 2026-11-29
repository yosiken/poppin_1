class_name CreditEntry
extends Resource
##
## クレジットの1画面ぶん。
##
## 「役割」と「名前」を出す。同じ役割に複数人いるときは、名前を改行で並べて
## 1画面にまとめる（プレイテストの2人など）。1人ずつ別の画面にすると、
## 最後のほうに1人ずつ出る名前が監督のような重い役に見えてしまう
##

## 名前の上に小さく出す肩書き。空なら出さない
@export var role := ""
## 画面の中央に大きく出す名前。空なら役割だけの見出しになる。
## 改行で区切ると、何人かを縦に並べて1画面に出す
@export_multiline var person := ""
## この画面だけ出しておく時間を変えたいとき (秒)。0 以下なら CreditsData の既定
@export var hold := 0.0


## 一覧やログに出すときの一行
func to_line() -> String:
	var names := person.replace("\n", " / ")     # 何人かを改行で並べたもの
	if role == "":
		return names
	if person == "":
		return "［%s］" % role
	return "%s … %s" % [role, names]
