@tool
class_name PogoPlayer
extends CharacterBody2D
##
## ポゴ跳躍プレイヤー。
##
## 設計方針:
##   - 数値は一切ハードコードせず、全て PogoStats から読む
##   - スキル効果は _mods（加算/乗算モディファイア）経由で重ねる。
##     stats リソース自体は書き換えないので、いつでも素の値に戻せる
##   - コリジョン形状は stats から実行時に組み立てる。@tool なのでエディタでも即反映
##

signal bounced(strength: float, normal: Vector2)
signal fell(fall_distance: float, from_position: Vector2)
signal charge_changed(ratio: float)
## 溜めを乗せて発射した瞬間。ratio は消費した溜め量(0〜1)、
## is_super はスーパージャンプが発動したかどうか。
## bounced と違い、溜めていないただのバウンドでは飛ばない
signal charged_jump(ratio: float, is_super: bool)
## teleport() で座標が飛んだ。軌跡のように過去の位置を溜めている側は、
## これを受けて状態を捨てること（捨てないとステージを横断する線が引かれる）
signal teleported()

## 着地の土煙。Effekseer が使えるときだけ読み込む
const LAND_EFFECT_PATH := "res://resources/effects/smoke.efkefc"

const UP := Vector2.UP

# ─────────────────────────────── 設定
@export var stats: PogoStats:
	set(value):
		if stats and stats.changed.is_connected(_on_stats_changed):
			stats.changed.disconnect(_on_stats_changed)
		stats = value
		if stats and not stats.changed.is_connected(_on_stats_changed):
			stats.changed.connect(_on_stats_changed)
		_apply_shape()

## デバッグ描画（傾き軸・接触法線・チャージ）
@export var debug_draw := true

## スーパージャンプ解放フラグ（スキルツリーから設定）
@export var super_jump_unlocked := false

## この値以上のチャージで発射したときだけ掛け声（jump_voice）を重ねる
@export_range(0.0, 1.0, 0.05) var voice_charge_threshold := 0.15

## 高い所から落ちた勢いで、ふだんより高く飛んだときに驚く声（ボイスの big_jump）を鳴らす境目。
## 「ふだん」は、平らな所で満タンのためジャンプを続けたときに落ち着く打ち上げの速さ
## （2回目以降のジャンプの高さ。PogoStats から計算する）。打ち上げの真上向きの速さが
## その何倍を超えたら鳴らすか。1.08 で、今の数値なら 470px ほど（画面の高さの6割ほど）
## 落ちてからのためジャンプが当たる（実測。2026-11-29）。ふだんの連続ジャンプは
## 0.9〜1.04 倍なので鳴らない
@export_range(1.0, 2.0, 0.01) var surprise_jump_ratio := 1.08

## 壁(32°超)の滑落SEを鳴らした後、次に鳴らせるまでのクールタイム (秒)。
## ブロックの継ぎ目などで接触が一瞬途切れても連続で鳴らないようにする
@export_range(0.0, 3.0, 0.05) var slip_se_cooldown := 0.6
## これより切り立った壁（法線の y の絶対値がこれ以下。0.26 でおよそ 75° 以上）は
## 「滑る斜面」ではなく「ぶつかる壁」として扱い、滑る声（slip）は鳴らさない
@export_range(0.0, 1.0, 0.01) var wall_bump_normal_y := 0.26
## ぶつかる壁へこの速さ（px/秒、壁に向かう成分）以上で当たったら、ぶつかった声（bump）を鳴らす
@export_range(0.0, 2000.0, 10.0) var wall_bump_min_speed := 250.0

## 着地時の土煙 (EffekseerEffect)。未設定なら LAND_EFFECT_PATH を実行時に読む。
##
## 型を EffekseerEffect と書いたり preload したりしてはいけない。どちらも解析時に
## 解決されるため、Effekseer が使えない環境ではこのスクリプト自体がコンパイルできず、
## プレイヤーが丸ごと動かなくなる（GDExtension 非対応の Web 書き出しで実際に起きた）
@export var land_effect: Resource
## この速さ(px/s)以上で着地したときだけ出す。
## 通常のバウンドの進入速度は 300px/s 前後なので、既定値ではそれも土煙が立つ。
## 大きく落ちたときだけにしたいなら 400 以上へ上げる
@export_range(0.0, 2000.0, 10.0) var land_effect_min_speed := 150.0
## 土煙の大きさ。エフェクト側のスケール(インポート設定 scale=100)に掛かるので、
## ここが 1.0 でもそれなりの大きさになる。小さく出したいときは 1.0 未満へ
@export_range(0.01, 20.0, 0.01) var land_effect_scale := 2.0

# ─────────────────────────────── 内部状態
var tilt_deg := 0.0            ## 現在の傾き角（右が正）
var charge := 0.0              ## 0.0〜1.0
var last_normal := Vector2.UP  ## 直近の接触法線（デバッグ用）

var _shape_node: CollisionShape2D
var _capsule: CapsuleShape2D
var _mods: Dictionary = {}     ## { "bounce_add": {"add": 0.0, "mul": 1.0}, ... }

var _super_cd := 0.0
var _charge_released_at := -999.0
var _charge_at_release := 0.0
var _apex_y := 0.0             ## 直近の最高到達点（落下距離計測用）
var _was_rising := false
var _snap_hold_timer := 0.0        ## 着地スナップ後、スタビライズを止めておく残り時間
var _charge_hold_timer := 0.0      ## チャージ中にその場で留まれる残り時間
var _charge_pinned := false        ## チャージでその場固定中かどうか
var _pin_impact_velocity := Vector2.ZERO  ## 固定に入った瞬間の進入速度（解除時の反発に使う）

var _sfx_land: AudioStreamPlayer    ## 着地
var _sfx_jump: AudioStreamPlayer    ## 地面を離れる瞬間
var _sfx_voice: AudioStreamPlayer   ## ためジャンプの掛け声
var _sfx_slip: AudioStreamPlayer    ## 壁(32°超)に触れて滑り始めた瞬間
var _sfx_charge: AudioStreamPlayer  ## 溜めている間だけ鳴らす（接地中のみ）
var _charge_sfx_on := false         ## 溜め音を鳴らしている最中か
var _efk: Object                    ## EffekseerSystem。使えない環境では null
var _sfx_sjump: AudioStreamPlayer   ## 溜めジャンプの発射音
var _was_grounded := false          ## 前フレームに接地していたか（着地音の重複防止）
var _grounded_now := false          ## このフレームで接地したか
var _slip_se_timer := 0.0           ## 滑落SEの残りクールタイム


# ═══════════════════════════════ ライフサイクル

func _ready() -> void:
	_apply_shape()
	_apex_y = global_position.y
	if Engine.is_editor_hint():
		set_physics_process(false)
		return
	_sfx_land = get_node_or_null(^"SfxLand") as AudioStreamPlayer
	_sfx_jump = get_node_or_null(^"SfxJump") as AudioStreamPlayer
	_sfx_voice = get_node_or_null(^"SfxVoice") as AudioStreamPlayer
	_sfx_slip = get_node_or_null(^"SfxSlip") as AudioStreamPlayer
	_resolve_effekseer()
	_sfx_charge = get_node_or_null(^"SfxCharge") as AudioStreamPlayer
	_sfx_sjump = get_node_or_null(^"SfxSJump") as AudioStreamPlayer


func _physics_process(delta: float) -> void:
	if stats == null:
		return

	_process_tilt(delta)
	_process_charge(delta)

	_super_cd = maxf(0.0, _super_cd - delta)
	_slip_se_timer = maxf(0.0, _slip_se_timer - delta)

	_apply_gravity(delta)
	_apply_air_control(delta)
	_track_apex()
	_move_and_bounce(delta)

	# 溜め音は接地判定が確定してから決める。_process_charge の時点では
	# _grounded_now がまだ今フレームの結果を持っていない
	_update_charge_sfx()

	# 接地フラグは _move_and_bounce の結果を見てから更新する。
	# チャージ固定中は毎フレーム _resolve_ground を通るが、接地は継続扱いなので着地音は鳴らない
	_was_grounded = _grounded_now
	_grounded_now = false

	if debug_draw:
		queue_redraw()


# ═══════════════════════════════ 入力・角度

func _process_tilt(delta: float) -> void:
	var input := Input.get_axis(&"pogo_left", &"pogo_right")
	var limit := _s("tilt_limit")

	if absf(input) > 0.01:
		tilt_deg += input * _s("tilt_speed") * delta
	elif _snap_hold_timer <= 0.0:
		# 中央へ自動復元。安定性スキルでここが速くなる
		tilt_deg = move_toward(tilt_deg, 0.0, _s("stabilize_rate") * delta)

	# 着地スナップ直後は一定時間スタビライズを止める。経過すると強制解除される
	_snap_hold_timer = maxf(0.0, _snap_hold_timer - delta)

	tilt_deg = clampf(tilt_deg, -limit, limit)


func _process_charge(delta: float) -> void:
	var t := _s("charge_time")
	if Input.is_action_just_pressed(&"pogo_charge"):
		# 押し始めた瞬間にホールド時間を満タンにする（着地済みでも空中先行入力でも同じ）
		_charge_hold_timer = _s("charge_hold_time")

	if Input.is_action_pressed(&"pogo_charge"):
		charge = minf(1.0, charge + delta / maxf(t, 0.001))
	elif charge > 0.0:
		# 離した瞬間の値を入力バッファ用に保持
		_charge_at_release = charge
		_charge_released_at = _now()
		charge = 0.0
	charge_changed.emit(charge)


## 接地時に実際に使うチャージ量。離した直後なら入力バッファで救済する
func _consume_charge() -> float:
	var value := charge
	if value <= 0.0:
		var elapsed := _now() - _charge_released_at
		if elapsed <= _s("input_buffer_time"):
			value = _charge_at_release
	charge = 0.0
	_charge_at_release = 0.0
	_charge_released_at = -999.0
	return value


# ═══════════════════════════════ 移動と反発

func _apply_gravity(delta: float) -> void:
	velocity.y += _s("gravity") * delta
	velocity.y = minf(velocity.y, _s("terminal_velocity"))
	velocity.x = lerpf(velocity.x, 0.0, _s("air_drag") * delta)


## 空中の左右入力で水平方向へ少しだけ押す。
## 傾き入力と同じキーなので「倒した方向へ流れる」挙動になる。
## 上限を設けているのは、跳ね返りで既に速いときにさらに加速して
## 発射速度の設計（max_bounce_speed）を空中制御が上書きしてしまうのを防ぐため
func _apply_air_control(delta: float) -> void:
	if _charge_pinned:
		return          # チャージ固定中は地面に留まっているので効かせない

	var input := Input.get_axis(&"pogo_left", &"pogo_right")
	if absf(input) <= 0.01:
		return

	# 進行方向への加速だけ上限で止める。逆方向＝減速は常に効かせる
	var cap := _s("air_control_max_speed")
	if signf(input) == signf(velocity.x) and absf(velocity.x) >= cap:
		return

	velocity.x += input * _s("air_control") * delta


func _track_apex() -> void:
	var rising := velocity.y < 0.0
	if rising and not _was_rising:
		pass
	if rising:
		_apex_y = minf(_apex_y, global_position.y)
	_was_rising = rising


func _move_and_bounce(delta: float) -> void:
	safe_margin = _s("safe_margin")
	var remaining := delta
	var guard := 0

	while remaining > 0.0 and guard < 4:
		guard += 1
		var col := move_and_collide(velocity * remaining)
		if col == null:
			break

		var normal := col.get_normal()
		last_normal = normal
		remaining -= remaining * col.get_travel().length() / maxf((velocity * remaining).length(), 0.001)
		remaining = maxf(remaining, 0.0)

		if normal.y <= _s("ground_normal_threshold"):
			_resolve_ground(normal, delta)
			break  # 1フレームに複数回バウンドさせない
		elif normal.y >= 0.5:
			_resolve_ceiling(normal)
		else:
			_resolve_wall(normal)


func _resolve_ground(normal: Vector2, delta: float) -> void:
	# ── 着地音と土煙。空中から接地に変わった瞬間の1回だけ出す。
	#    この時点の velocity はまだ反発前＝進入速度なので、そのまま衝撃の強さに使える
	if not _was_grounded:
		_play(_sfx_land)
		_spawn_land_effect(normal, velocity.length())
	_grounded_now = true

	# ── チャージ中（Space押しっぱなし）は跳ねさせず、その場で角度だけ動かせるようにする。
	#    着地スナップより先に抜けないと、静止中は毎フレーム角度を0付近へ戻され続けて
	#    操作不能になる。ただし charge_hold_time が尽きたら、ボタンを押し続けていても
	#    強制的に解除してそのまま通常の反発処理へ流し、貯めた分で発射させる
	if Input.is_action_pressed(&"pogo_charge") and _charge_hold_timer > 0.0:
		if not _charge_pinned:
			# 固定に入る瞬間の進入速度を保存しておく。固定中は速度を毎フレーム殺すので、
			# 保存しないと解除時に反発の元になる勢いが何もない状態になってしまう
			_charge_pinned = true
			_pin_impact_velocity = velocity
		_charge_hold_timer -= delta
		velocity = velocity.slide(normal)
		_apex_y = global_position.y
		return

	# ── 落下判定（反発処理の前に評価する）
	var fall_dist := global_position.y - _apex_y
	if fall_dist >= _s("fall_threshold"):
		fell.emit(fall_dist, global_position)
	_apex_y = global_position.y

	# ── 着地スナップ。スナップした瞬間はスタビライズ補正を一定時間止め、
	#    角度が0度へ引き戻されないようにする（時間経過で強制解除）
	var normal_deg := rad_to_deg(normal.angle_to(UP)) * -1.0
	if absf(tilt_deg - normal_deg) <= _s("landing_snap_angle"):
		tilt_deg = normal_deg
		_snap_hold_timer = _s("landing_snap_hold_time")

	# ── 反発ベクトル合成。チャージ固定明けは、固定中に殺した進入速度の代わりに
	#    接地した瞬間の速度を使う
	var v_in := _pin_impact_velocity if _charge_pinned else velocity
	_charge_pinned = false

	# チャージは最低跳躍量だけでなく地形反射にも掛ける。
	# 反射にも掛けないと進入速度の 82% が常に捨てられ、
	# 「速度を稼いでからチャージ」が報われない
	var c := _consume_charge()
	var mult := lerpf(1.0, _s("charge_mult"), c)
	var rest_mult := lerpf(1.0, _s("charge_restitution_mult"), c)
	var is_super := false
	if super_jump_unlocked and c >= 0.999 and _super_cd <= 0.0:
		mult = _s("super_mult")
		rest_mult = _s("super_mult")
		_super_cd = _s("super_cooldown")
		is_super = true

	var reflected := v_in.bounce(normal) * _s("restitution") * rest_mult
	var dir := UP.rotated(deg_to_rad(tilt_deg))
	var authority := _s("pogo_authority")
	var out := reflected.lerp(dir * reflected.length(), authority)

	# 最低跳躍量は法線と射出方向のブレンド方向へ入れる。純粋な法線方向（＝平地では真上）だと
	# 傾けるほど水平成分が増えても垂直ゲタが変わらず、飛距離が傾き角にほとんど反応しなくなる
	var kick := normal.lerp(dir, _s("bounce_add_authority")).normalized()
	if kick.dot(normal) <= 0.0:
		# 急斜面で傾きを逆に倒した場合、ブレンド結果が地面へ潜る向きになりうる。
		# その時だけは最低跳躍量の役割（必ず面から離れる）を優先して法線に戻す
		kick = normal
	out += kick * _s("bounce_add") * mult
	out = out.limit_length(_s("max_bounce_speed"))

	velocity = out
	# ── 地面を離れる瞬間の音。ためジャンプなら掛け声を重ねる
	_play(_sfx_jump)
	bounced.emit(out.length(), normal)
	if c > 0.0:
		# 溜めを消費して飛んだときだけ鳴らす。ただのバウンドでは鳴らさない。
		# 発射音は毎回。掛け声はボイス（Voice）があればそちらに任せる。
		# ためジャンプは数秒おきに起きるので、声は確率で鳴らして聞き飽きないようにしている
		# （確率は resources/voice_bank_ob.tres の jump）。
		# Voice が居ない画面（サンプルシーンなど）では今までの1本を毎回鳴らす
		_play(_sfx_sjump)
		if Voice.available():
			if is_super:
				Voice.say(&"super_jump")
			elif _is_surprise_jump(out):
				Voice.say(&"big_jump")
			else:
				Voice.say(&"jump")
		else:
			_play(_sfx_voice)
		charged_jump.emit(c, is_super)

	# ── ボタンを離さず押しっぱなしにしていても、発射直後にホールド時間を満タンへ戻す。
	#    こうしないと is_action_just_pressed が二度と発火せず、次の着地でチャージが効かなくなる
	if Input.is_action_pressed(&"pogo_charge"):
		_charge_hold_timer = _s("charge_hold_time")


## ふだんのためジャンプより、はっきり高く打ち上がったか。
##
## 平らな所で満タンのためジャンプを続けると、打ち上げの速さは
## v = 反射(restitution × charge_restitution_mult) × v + bounce_add × charge_mult
## の釣り合う所（v = bounce_add × charge_mult ÷ (1 − 反射)）に落ち着く。これが「ふだんの一番高いジャンプ」。
## 高い所から落ちると進入の速さが大きいぶん、これを超えて打ち上がる
func _is_surprise_jump(launch: Vector2) -> bool:
	var keep := _s("restitution") * _s("charge_restitution_mult")
	if keep >= 1.0:
		return false
	var usual := _s("bounce_add") * _s("charge_mult") / (1.0 - keep)
	return -launch.y > usual * surprise_jump_ratio


## Effekseer が使える環境かを調べ、使えるならエフェクトを読み込む。
##
## Web の書き出しテンプレートは GDExtension に対応しておらず、
## シングルトンもクラスも存在しない。その場合は土煙だけを諦めて先へ進む
func _resolve_effekseer() -> void:
	if not Engine.has_singleton(&"EffekseerSystem"):
		return
	_efk = Engine.get_singleton(&"EffekseerSystem")
	if land_effect == null and ResourceLoader.exists(LAND_EFFECT_PATH):
		land_effect = load(LAND_EFFECT_PATH)


## 着地した位置に土煙を出す。
##
## プレイヤーの子にすると煙が一緒に飛んでいってしまうので、親（ワールド側）へ置く。
## 出したあとは放置でよい（再生し終わると自分で消える）
func _spawn_land_effect(normal: Vector2, impact_speed: float) -> void:
	if _efk == null or land_effect == null or impact_speed < land_effect_min_speed:
		return
	var world := get_parent()
	if world == null or Engine.is_editor_hint():
		return
	# 体の中心ではなく接地している足元へ。法線方向へカプセルの半分だけ下がった点
	var foot := global_position - normal * (_s("body_height") * 0.5)
	# 煙の上方向を地面の法線に合わせる。斜面では斜めに吹き上がる
	var xform := Transform2D(normal.angle() + PI * 0.5, foot)
	# 識別子で直接書くと解析時に解決されてしまうので、シングルトン越しに呼ぶ
	var emitter := _efk.call(&"spawn_effect_2d", land_effect, world, xform) as Node2D
	if emitter:
		emitter.scale = Vector2.ONE * land_effect_scale


func _resolve_wall(normal: Vector2) -> void:
	# ほぼ垂直の壁は「滑る」のではなく「ぶつかる」。速度を変える前に、壁へ向かう速さを測る
	var is_upright := absf(normal.y) <= wall_bump_normal_y
	var impact := -velocity.dot(normal)
	# 滑落SEはクールタイム制。継ぎ目などで接触が一瞬途切れても連続で鳴らないようにする
	if _slip_se_timer <= 0.0:
		_play(_sfx_slip)
		_slip_se_timer = slip_se_cooldown
		# 声は効果音より長い間隔で（VoiceSet の cooldown）。
		# 垂直の壁で「受験生の方」などが鳴るのはおかしいので、壁はぶつかった声だけにする。
		# 壁へそっと触れただけ（沿って落ちているだけ）なら声は出さない
		if not is_upright:
			Voice.say(&"slip")
		elif impact >= wall_bump_min_speed:
			Voice.say(&"bump")

	# 壁は跳ね返さない。沿って滑らせる。
	# めり込む方向の成分だけ軽く押し返して(wall_bounce_scale)めり込みを防ぐ。
	# 速度全体に掛けると、沿って滑る分（重力で毎フレーム自然に加速するはずの
	# 落下速度）まで一緒に削られてしまい、ずるずると遅い滑落になっていた
	var into_wall := normal * velocity.dot(normal)
	var along_wall := velocity - into_wall
	velocity = along_wall - into_wall * _s("wall_bounce_scale")


func _resolve_ceiling(normal: Vector2) -> void:
	velocity = velocity.slide(normal) * _s("ceiling_keep")
	_apex_y = global_position.y


# ═══════════════════════════════ スキル用モディファイア

## 最終値 = (base + add) * mul
func set_modifier(param: StringName, add: float = 0.0, mul: float = 1.0) -> void:
	_mods[param] = {"add": add, "mul": mul}


func clear_modifiers() -> void:
	_mods.clear()


## パラメータ取得。スキル補正込み
func _s(param: StringName) -> float:
	var base: float = stats.get(param)
	var m: Variant = _mods.get(param)
	if m == null:
		return base
	return (base + float(m["add"])) * float(m["mul"])


# ═══════════════════════════════ 外部から呼ぶユーティリティ

## 接地しているか。通常のバウンドでは接地した瞬間に跳ね返るので1フレームしか true に
## ならないが、チャージ固定中は押している間ずっと true になる
func is_grounded() -> bool:
	return _grounded_now or _was_grounded


## 傾きを既定（まっすぐ）に戻す。ゴールに触れて止めたときに呼ぶ。
## 止めたあとは _process_tilt が回らないので、自動で起き上がることもない
func reset_tilt() -> void:
	tilt_deg = 0.0
	_snap_hold_timer = 0.0


func teleport(to: Vector2) -> void:
	teleported.emit()
	_stop(_sfx_charge)          # 溜め中にリスポーンしても音を残さない
	_charge_sfx_on = false
	global_position = to
	velocity = Vector2.ZERO
	tilt_deg = 0.0
	charge = 0.0
	_apex_y = to.y
	_was_grounded = false
	_grounded_now = false


# ═══════════════════════════════ 形状構築

func _apply_shape() -> void:
	if stats == null:
		return

	if _shape_node == null:
		_shape_node = get_node_or_null(^"Body") as CollisionShape2D
	if _shape_node == null:
		_shape_node = CollisionShape2D.new()
		_shape_node.name = "Body"
		add_child(_shape_node)
		if Engine.is_editor_hint() and is_inside_tree():
			_shape_node.owner = get_tree().edited_scene_root

	if _capsule == null:
		_capsule = _shape_node.shape as CapsuleShape2D
	if _capsule == null:
		_capsule = CapsuleShape2D.new()
		_shape_node.shape = _capsule

	_capsule.radius = stats.body_radius
	_capsule.height = maxf(stats.body_height, stats.body_radius * 2.0 + 0.1)
	_shape_node.position = stats.body_offset
	safe_margin = stats.safe_margin


func _on_stats_changed() -> void:
	_apply_shape()


# ═══════════════════════════════ 補助

func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


## SE 再生。ノードが無いシーン（テスト用など）でも落ちないように握りつぶす
## 溜め音の入り切りを一箇所で決める。
##
## 鳴らす条件は「溜めボタンを押している」かつ「接地している」。
## 空中で溜め始めても鳴らさず、着地した時点で鳴り始める。
## 押した瞬間だけで判定すると、空中で押して着地した場合に鳴らないままになる
func _update_charge_sfx() -> void:
	var want := Input.is_action_pressed(&"pogo_charge") and is_grounded()
	if want == _charge_sfx_on:
		return          # 状態が変わったときだけ触る。鳴り直しを防ぐ
	_charge_sfx_on = want
	if want:
		_play(_sfx_charge)
	else:
		_stop(_sfx_charge)


func _play(player: AudioStreamPlayer) -> void:
	if player == null:
		return
	player.play()


## 鳴り続ける音を止める。溜め音のように「押している間だけ」の音に使う
func _stop(player: AudioStreamPlayer) -> void:
	if player and player.playing:
		player.stop()


func _draw() -> void:
	if not debug_draw or stats == null:
		return
	var h := stats.body_height * 0.5
	var axis := UP.rotated(deg_to_rad(tilt_deg))
	# 傾き軸
	draw_line(-axis * h, axis * h, Color(0.2, 1.0, 0.4), 2.0)
	# 射出方向
	draw_line(Vector2.ZERO, axis * (60.0 + 60.0 * charge), Color(1.0, 0.9, 0.2), 2.0)
	# 直近の接触法線
	draw_line(Vector2.ZERO, last_normal * 40.0, Color(1.0, 0.3, 0.3), 1.0)
	# チャージゲージ
	if charge > 0.0:
		draw_arc(Vector2.ZERO, stats.body_radius + 8.0, -PI * 0.5,
			-PI * 0.5 + TAU * charge, 24, Color(1.0, 0.8, 0.1), 3.0)
