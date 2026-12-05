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

## 区間が始まるときのカメラの高さ。follow_up を切るとこの高さに固定する
@export var fixed_y := 0.0

## 上下に付いていくか。上下の行き過ぎはステージの camera_bounds で止める
## （範囲の外を映さない）。範囲が無いステージでは fixed_y より下へは下げない
@export var follow_up := true
## 着地した足場からカメラの中心までの高さ。プレイヤーは画面中央よりこれだけ下に立つ。
## 跳ねている最中の高さではなく、最後に着地した高さに合わせるので、
## 跳ねるたびに画面が上下に揺れることはない
@export_range(0.0, 400.0, 5.0) var ground_offset := 85.0
## 上下に付いていく速さ。大きいほど早く追いつく
@export_range(0.5, 20.0, 0.5) var follow_speed := 3.0
## 空中で画面の上端からこれだけの所まで来たら、着地を待たずに付いていく
@export_range(0.0, 300.0, 5.0) var top_margin := 90.0
## 落ちていて画面の下端からこれだけの所まで来たら、遅れずにすぐ付いていく。
## 下の足場へ跳び降りるとき、降りる先が画面の外に隠れないようにする
@export_range(0.0, 350.0, 5.0) var bottom_margin := 200.0

## プレイヤーが画面の中央からこれだけ右へ出たら、カメラを押して前へ進める。
## スクロールより速く進んだ人を止めずに、画面のほうを追いつかせる。
## 止めると見えない壁に当たったように感じる（右へ跳んだ瞬間に弾かれる）
@export_range(0.0, 600.0, 10.0) var push_from := 200.0

## 復帰したとき、戻った地点を画面のどのあたりに置くか（0=左端 1=右端）
@export_range(0.0, 1.0, 0.05) var respawn_bias := 0.35

## 区間が終わってプレイヤーのカメラへ渡すとき、画面を寄せていく時間 (秒)。
## 0 ならその場で切り替える
@export_range(0.0, 3.0, 0.05) var handoff_time := 0.8

## 区間が終わったことを知らせる。普通の区間へ渡すときの合図に使える
signal section_finished

var _player: Node2D
var _player_cam: Camera2D
var _active := false
var _handoff: Tween
## 最後に着地した高さ（プレイヤーの中心）
var _ground_y := INF
## カメラの中心が動いてよい高さ（画面がステージの範囲の外を映さない所まで）
var _min_y := -INF
var _max_y := INF


func _ready() -> void:
	# 設定前のカメラが current を奪わないようにしておく。
	# 無効な Camera2D は current にならない
	enabled = false
	if end_x <= start_x:
		# 区間が設定されていない。何もしない。
		# エディタで保存したときに値が落ちて、気づかずにスクロールが止まったことがあるので知らせる
		push_warning("ScrollCamera: start_x (%s) >= end_x (%s) なので動きません" % [start_x, end_x])
		return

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
	_ground_y = fixed_y + ground_offset
	_max_y = fixed_y
	var bounds: Variant = get_parent().get(&"camera_bounds") if get_parent() else null
	if bounds is Rect2 and (bounds as Rect2).size.y > 0.0:
		var b := bounds as Rect2
		_min_y = b.position.y + _half_height()
		_max_y = maxf(_min_y, b.end.y - _half_height())
	enabled = true
	make_current()
	_active = true


func _process(delta: float) -> void:
	if not _active:
		return

	position.x += scroll_speed * delta
	# 先へ進んだプレイヤーに押されて進む。戻ることはないので、
	# 押されたぶんスクロールが先へ進み、区間は早く終わる
	if _player and _player.global_position.x > position.x + push_from:
		position.x = _player.global_position.x - push_from
	_follow_y(delta)
	if position.x >= end_x:
		position.x = end_x
		_finish()


## 上下の追従。最後に着地した高さに合わせてゆっくり動かす
func _follow_y(delta: float) -> void:
	if not follow_up or _player == null:
		position.y = fixed_y
		return
	var py := _player.global_position.y
	var grounded := _player is PogoPlayer and (_player as PogoPlayer).is_grounded()
	if grounded:
		_ground_y = py
	var target := _ground_y - ground_offset
	# 高く跳んで画面の上端に近づいたら、着地を待たずに上へ
	if py < position.y - _half_height() + top_margin:
		target = minf(target, py + _half_height() - top_margin)
	# 跳んだ足場より下へ落ちていったら、着地を待たずに下へ
	if not grounded and py > _ground_y:
		target = maxf(target, py - ground_offset)
	position.y += (target - position.y) * (1.0 - exp(-follow_speed * delta))
	# 速く落ちていて画面の下端に近づいたら、遅れずにその場で合わせる
	position.y = maxf(position.y, py - _half_height() + bottom_margin)
	position.y = clampf(position.y, _min_y, _max_y)


## 区間の終わり。プレイヤーのカメラへ返す
func _finish() -> void:
	if not _active:
		return
	_active = false
	_release(true)
	section_finished.emit()


func _exit_tree() -> void:
	# ステージごと消えるときの取りこぼしを塞ぐ。
	# 返さないまま消えると、次のステージでカメラが動かない。
	# 止めておかないと、ツリーから外れたあとも次のステージの開始位置への
	# teleport を受けて _recenter が走り、画面の大きさを取れずにエラーになる
	_active = false
	_release()


func _release(smooth := false) -> void:
	enabled = false
	# ゲームを閉じるときはプレイヤーのカメラが先にツリーから外れていることがある
	if _player_cam == null or not is_instance_valid(_player_cam) \
			or not _player_cam.is_inside_tree():
		return
	var from := get_screen_center_position()
	if _handoff:
		_handoff.kill()         # 寄せている途中でステージを読み直したとき
		_handoff = null
	_player_cam.make_current()
	_player_cam.reset_smoothing()
	if not smooth or handoff_time <= 0.0:
		_player_cam.offset = Vector2.ZERO
		return
	# いきなりプレイヤーの位置へ飛ぶと、区間の終わりで画面が跳ねる。
	# いま見えている位置から offset で寄せていき、0 に戻してなめらかに渡す
	_player_cam.force_update_scroll()
	_player_cam.offset = from - _player_cam.get_screen_center_position()
	_handoff = _player_cam.create_tween()
	_handoff.tween_property(_player_cam, ^"offset", Vector2.ZERO, handoff_time) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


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
	# 高さも戻った地点に合わせてその場で置く（ゆっくり寄せると、戻った直後に下が見えない）
	_ground_y = _player.global_position.y
	if follow_up:
		position.y = clampf(_ground_y - ground_offset, _min_y, _max_y)


## 画面に映る高さの半分
func _half_height() -> float:
	return get_viewport_rect().size.y * 0.5 / maxf(zoom.y, 0.01)


## 画面に映る横幅の半分。zoom を掛けているので実寸とは違う
func _half_width() -> float:
	return get_viewport_rect().size.x * 0.5 / maxf(zoom.x, 0.01)
