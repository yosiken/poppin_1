@tool
class_name ScreenFilter
extends Resource
##
## ステージの色調補正（スクリーンフィルター）の値をまとめて持つ。
##
## ステージ（Stage）の screen_filter にこの .tres を割り当てると、そのステージの
## 背景と地形だけに色調補正が掛かる。プレイヤー・イベント・UI には掛からない。
## 同じ .tres を何ステージに割り当ててもよい（夕暮れ、夜、など使い回す）。
##
## 掛け方は resources/shader/screen_filter.gdshader。値を変えるとゲーム中でもその場で変わる。
##

## 明るさで色を寄せる（グラデーションマップ）。暗い所はこの色に
@export var shadow_color := Color(0.10, 0.06, 0.22):
	set(value):
		shadow_color = value
		emit_changed()

## 中くらいの明るさの所はこの色に
@export var midtone_color := Color(0.50, 0.36, 0.58):
	set(value):
		midtone_color = value
		emit_changed()

## 明るい所はこの色に
@export var highlight_color := Color(1.0, 0.72, 0.62):
	set(value):
		highlight_color = value
		emit_changed()

## 色を寄せる強さ。0 で元の色、1 で明るさだけ残して全部この3色の間の色になる
@export_range(0.0, 1.0, 0.01) var tone_strength := 0.85:
	set(value):
		tone_strength = value
		emit_changed()

## 鮮やかさ。1 で元のまま、0 で白黒
@export_range(0.0, 2.0, 0.01) var saturation := 1.0:
	set(value):
		saturation = value
		emit_changed()

## コントラスト。1 で元のまま
@export_range(0.0, 2.0, 0.01) var contrast := 1.1:
	set(value):
		contrast = value
		emit_changed()

## 明るさ。0 で元のまま
@export_range(-1.0, 1.0, 0.01) var brightness := -0.04:
	set(value):
		brightness = value
		emit_changed()

## 全体に色をかぶせる（乗算）。白で何もしない
@export var tint := Color(1.0, 1.0, 1.0):
	set(value):
		tint = value
		emit_changed()

## 周辺を暗くする強さ。0 で何もしない
@export_range(0.0, 1.0, 0.01) var vignette := 0.25:
	set(value):
		vignette = value
		emit_changed()

## 周辺を暗くするときの色
@export var vignette_color := Color(0.12, 0.05, 0.16):
	set(value):
		vignette_color = value
		emit_changed()
