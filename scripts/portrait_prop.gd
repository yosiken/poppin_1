@tool
class_name PortraitProp
extends Resource
##
## イベントの間だけ立ち絵に重ねる絵（手に持った物の差し替えなど）。
##
## CutsceneData の props に入れると、そのイベントで targets の立ち絵が出ている間、
## この絵を上に重ねる。ほかのイベントでは重ならない。
## 例: resources/portrait_prop_ob_beer.tres（OP だけ、OB のおちょこを缶ビールにする）
##
## 位置と倍率は立ち絵の元の絵（キャンバス）のピクセルで決める。
## 立ち絵が画面でどんな大きさになっても、絵と一緒に拡大縮小される
##

## 重ねる絵
@export var texture: Texture2D
## 重ねる相手の立ち絵。ここにある絵が出ているときだけ重ねる
@export var targets: Array[Texture2D] = []
## 重ねる絵の左上の位置。立ち絵のキャンバスのピクセル
@export var position := Vector2.ZERO
## 重ねる絵の倍率（重ねる絵の元の大きさに対して）
@export_range(0.01, 4.0, 0.01) var scale := 1.0
