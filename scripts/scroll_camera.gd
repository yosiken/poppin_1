class_name ScrollCamera
extends Camera2D
##
## 強制スクロール区間のカメラ。ステージの一部だけを横スクロールにする。
##
## 設計方針:
##   - 足場は動かさない。カメラが動けば、ワールド座標に固定した足場が
##     勝手に「前方から現れる」。地形の作り方は他のステージと同じでよい
##   - 置いてけぼりの判定はこのスクリプトでは持たない。
##     子として Hazard（Area2D）を置けば、カメラと一緒に動く死の壁になる。
##     Stage.get_hazards() が再帰で拾うので、Game 側は無改造で落下として扱う
##   - 区間が終わったらプレイヤーのカメラへ主導権を返す。
##     返し忘れるとカメラが止まったまま進むことになるので、
##     終了時と、ツリーから外れるときの両方で返す
##
## 置き方:
##   ステージ直下に Camera2D を足してこのスクリプトを付け、
##   start_x と end_x を入れる。end_x <= start_x の間は何もしない（既定）。
##   区間の左端に Hazard を子として置くと、追いつけないと死ぬようになる。
##
##   Stage10 (Node2D)
##   ├── ScrollCamera (このスクリプト)
##   │   └── LeftKill (Area2D + hazard.gd)   ← 画面左端。形は子の TerrainPolygon
##   ├── Spawn        ← 区間の開始位置へ移すこと
##   └── Terrain / Hazards / ...
##
## 速度の目安（tools/sim_bounce.py の計算値）:
##   右を押しっぱなしで進み続けられるのが 142 px/秒、ため続けて 239 px/秒。
##   90〜110 px/秒にしておくと、足を止めても取り返せる余裕が残る
##

## 1秒あたり何px右へ動かすか
@export_range(0.0, 400.0, 5.0) var scroll_speed := 100.0

## 区間の開始と終了（カメラ中心のx座標）。
## end_x <= start_x なら区間が無いものとして、このカメラは一切動かない
@export var start_x := 0.0
@export var end_x := 0.0

## カメラの高さ。区間中は固定する（縦に動かすと足場の見え方が安定しない）
@export var fixed_y := 0.0

## プレイヤーを画面右端のこれだけ内側で止める。
## ためジャンプを続けるとスクロールより速いので、止めないと画面外へ出てしまう
@export_range(0.0, 600.0, 10.0) var right_margin := 160.0

## 復帰したとき、戻った地点を画面のどのあたりに置くか（0=左端 1=右端）
@export_range(0.0, 1.0, 0.05) var respawn_bias := 0.35

## 区間が終わったことを知らせる。普通の区間へ渡すときの合図に使える
signal section_finished

var _player: Node2D
var _player_cam: Camera2D
var _active := false


func _ready() -> void:
	# 設定前のカメラが current を奪わないようにしておく。
	# 無効な Camera2D は current にならない
	enabled = false
	if end_x <= start_x:
		return          # 区間が設定されていない。何もしない

	_player = get_tree().get_first_node_in_group(&"player") as Node2D
	if _player == null:
		push_warning("ScrollCamera: プレイヤーが見つかりません")
		return
	_player_cam = _player.get_node_or_null(^"Camera2D") as Camera2D

	# 復帰（teleport）に合わせてスクロール位置も巻き戻す。
	# 巻き戻さないと、戻った瞬間にまた死の壁に当たる
	if _player.has_signal(&"teleported"):
		_player.teleported.connect(_on_player_teleported)

	position = Vector2(start_x, fixed_y)
	enabled = true
	make_current()
	_active = true


func _process(delta: float) -> void:
	if not _active:
		return

	position.x += scroll_speed * delta
	position.y = fixed_y
	if position.x >= end_x:
		position.x = end_x
		_finish()
		return

	_clamp_player()


## 画面右端より先へ行かせない。
## 壁（StaticBody2D）で止めると 32°より急な面は「壁」扱いになり、
## 滑落音が鳴って 0.39 倍に減速してしまう。座標で止めるほうが素直
func _clamp_player() -> void:
	if _player == null:
		return
	var limit := position.x + _half_width() - right_margin
	if _player.global_position.x <= limit:
		return
	_player.global_position.x = limit
	if _player is PogoPlayer and (_player as PogoPlayer).velocity.x > 0.0:
		(_player as PogoPlayer).velocity.x = 0.0


## 区間の終わり。プレイヤーのカメラへ返す
func _finish() -> void:
	if not _active:
		return
	_active = false
	_release()
	section_finished.emit()


func _exit_tree() -> void:
	# ステージごと消えるときの取りこぼしを塞ぐ。
	# 返さないまま消えると、次のステージでカメラが動かない。
	# 止めておかないと、ツリーから外れたあとも次のステージの開始位置への
	# teleport を受けて _recenter が走り、画面の大きさを取れずにエラーになる
	_active = false
	_release()


func _release() -> void:
	enabled = false
	if _player_cam and is_instance_valid(_player_cam):
		_player_cam.make_current()
		_player_cam.reset_smoothing()


## 復帰地点までスクロールを巻き戻す。
## teleport() は signal を出してから座標を書くので、1フレーム遅らせて読む
func _on_player_teleported() -> void:
	if _active:
		_recenter.call_deferred()


func _recenter() -> void:
	if not _active or _player == null:
		return
	var w := _half_width() * 2.0
	position.x = clampf(_player.global_position.x - w * (respawn_bias - 0.5),
		start_x, end_x)


## 画面に映る横幅の半分。zoom を掛けているので実寸とは違う
func _half_width() -> float:
	return get_viewport_rect().size.x * 0.5 / maxf(zoom.x, 0.01)
