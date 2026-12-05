class_name Cutscene
extends CanvasLayer
##
## イベント（OP/ED・ステージ前後の会話）の再生。
##
## 設計方針:
##   - 内容は CutsceneData (.tres) 側に置き、インスペクタで編集する。
##     テキストを1行足すのにシーンを開く必要がない
##   - UI のノードはここで実行時に組み立てる。PogoTuner などと同じ方式
##   - 再生中はツリー全体を pause し、このノードだけ PROCESS_MODE_ALWAYS で動かす
##
## 操作:
##   Space / クリック / チャージボタン … 送り（表示途中なら残りを一括表示）
##   Enter                          … このイベントを最後までスキップ
##

signal finished

## ポップアップの枠の太さ (px)。枠と画像の隙間も同じ値にする
const POPUP_PAD := 6
## 誤答カットインを割るときの破片の数
const POPUP_SHARD_COLS := 3
const POPUP_SHARD_ROWS := 2

## 背景を隠すシェーダーの既定の置き場
const BG_HIDE_SHADER := "res://resources/shader/event_bg_hide.gdshader"
## 揺らしたときに画面の端へ隙間が出ないよう、暗幕と背景を画面より大きく作る (px)。
## CutsceneLine.shake の上限より大きくしておくこと
const SHAKE_MARGIN := 56
## 会話のフォント（BIZ UDPゴシック Bold、OFL）。読みやすさを優先した UD 書体。
## 本文と名前の両方に使う。ほかの画面は project.godot の既定フォント（Noto Sans JP）のまま
const TALK_FONT := preload("res://resources/font/BIZUDPGothic-Bold.ttf")

@export_group("Layout")
## テキストウインドウの高さ (px)
@export_range(80, 600, 10) var window_height := 220
## 会話の本文の文字の大きさ (px、画面 1920×1080 基準)
@export_range(16, 64, 1) var text_font_size := 34
## 話者名の文字の大きさ (px)
@export_range(16, 64, 1) var name_font_size := 30
## ウインドウの左右と下の余白 (px)
@export_range(0, 200, 4) var window_margin := 48
## 立ち絵の高さ。画面高に対する比率（画像の透明な余白を含めたキャンバス基準）
@export_range(0.2, 1.2, 0.05) var portrait_height_ratio := 0.85
## 立ち絵を画面端からどれだけ内側に置くか。画面幅に対する比率
@export_range(0.0, 0.5, 0.01) var portrait_inset := 0.06
## 立ち絵の幅の上限。画面幅に対する比率。
## 横長の絵は高さを揃えると横幅が伸びて画面を占領してしまうので、幅で頭打ちにする
@export_range(0.1, 0.8, 0.01) var portrait_max_width_ratio := 0.34
## 左の立ち絵の位置をずらす量 (px)。右が正、下が正。
## 自動で決まる立ち位置（足元をウインドウの上端に合わせる）からの差分
@export var portrait_offset_left := Vector2.ZERO
## 右の立ち絵の位置をずらす量 (px)。右が正、下が正
@export var portrait_offset_right := Vector2(0.0, 170.0)

@export_group("Timing")
## 画像の切り替え・移動にかける秒数
@export_range(0.0, 2.0, 0.05) var fade_time := 0.35
## 1文字あたりの表示秒数。0 で一括表示
@export_range(0.0, 0.2, 0.005) var type_speed := 0.03
## 話していない側の立ち絵の暗さ (1.0 で暗くしない)
@export_range(0.2, 1.0, 0.05) var dim_amount := 0.55
## イベントの最後のコマを出しておく秒数。
## ここではキー入力を待たず、この時間が過ぎたら自動で次のシーケンスへ進む。
## 送り入力が来ればそこで切り上げる。コマ側の auto_advance があればそちらが優先
@export_range(0.0, 5.0, 0.1) var last_line_hold := 1.5
## スライドインの移動量。画面幅に対する比率
@export_range(0.0, 0.5, 0.01) var slide_distance := 0.08
## イベントの終わりに、立ち絵を左右へはけさせる秒数。
## 先に窓が消えると立ち絵だけが画面に浮いて見えるので、
## 立ち絵 → 窓 → 暗転 の順に片付ける
@export_range(0.0, 2.0, 0.05) var exit_time := 0.4
## はけるときに動かす距離。画面幅に対する比率
@export_range(0.0, 1.0, 0.01) var exit_distance := 0.25
## 立ち絵がはけたあと、窓を消すのにかける秒数
@export_range(0.0, 1.0, 0.05) var window_fade_time := 0.2
## 暗転しきってから、ゲーム画面へ戻し始めるまでの秒数
@export_range(0.0, 2.0, 0.05) var end_black_hold := 0.25

@export_group("Portrait Animation")
## 立ち絵のまばたきと口パク。"OB_a.png" に対して "OB_a_eye.png"（閉じ目）と
## "OB_a_mouth.png"（閉じ口）があるキャラだけ動く
@export var animate_portrait := true
## まばたきの間隔 (秒)。この範囲でばらつかせる
@export var blink_interval := Vector2(2.5, 6.0)
## まぶたを閉じている時間 (秒)
@export_range(0.02, 0.5, 0.01) var blink_hold := 0.12
## 口パクの開閉間隔 (秒)
@export_range(0.02, 0.5, 0.01) var talk_step := 0.09

@export_group("Voice")
## セリフに合わせて鳴らす、声のような音。null なら鳴らさない。
## 意味は聞き取れなくてよく、拍に合わせて短く鳴らすだけ
@export var voice_stream: AudioStream = preload("res://resources/sound/voice.mp3")
## 音源の頭にある無音を飛ばす秒数。
## voice.mp3 は先頭 0.10 秒が無音で、そこから鳴らさないと
## 次の拍で切られて何も聞こえないまま終わる
@export_range(0.0, 1.0, 0.01) var voice_start := 0.1
## 続けて鳴らす最短間隔 (秒)。文字送りが速くても機関銃にならないようにする
@export_range(0.0, 0.5, 0.01) var voice_min_interval := 0.07
## 音程のゆらぎ。±この割合で散らして単調さを消す
@export_range(0.0, 0.5, 0.01) var voice_pitch_jitter := 0.08
## 話者ごとの音程。同じ音源でも別人に聞こえる。ここに無い話者は 1.0
@export var voice_pitch: Dictionary[String, float] = {
	"OB": 0.82,
	"カニエナガ": 1.22,
}

@export_group("Background Effect")
## 背景を隠すシェーダー。未指定なら BG_HIDE_SHADER を読む
@export var bg_hide_shader: Shader
## hide=1 のときの目の粗さ（画面の分割数）。小さいほど粗い。
## 細かいと元の絵の縮小版にしかならず、隠せない
@export_range(2.0, 120.0, 1.0) var bg_mosaic_cells := 48.0
## 目の位置がずれる量（セル何個ぶんか）
@export_range(0.0, 1.0, 0.05) var bg_grid_drift := 0.5
## 目の大きさが伸び縮みする割合
@export_range(0.0, 0.5, 0.01) var bg_cell_pulse := 0.01
## 動きの速さ。どの動かし方でも共通で効く
@export_range(0.0, 2.0, 0.05) var bg_drift_speed := 1.0
## 目の動かし方の既定。0=流れる 1=中心から拡縮 2=中心から放射。
## コマ側 (CutsceneLine.bg_pattern) で指定があればそちらが優先される
@export_range(0, 2, 1) var bg_pattern := 1
## 「中心から拡縮」で目が伸び縮みする割合。0.45 で 0.55〜1.45 倍を往復する
@export_range(0.0, 0.9, 0.05) var bg_scale_amount := 0.45
## 「中心から放射」で輪が外へ流れる速さ
@export_range(0.0, 2.0, 0.05) var bg_radial_flow := 0.35

@export_group("Veil")
## 暗転・明転にかける既定の秒数。コマ側の fade_sec が 0 のとき使う。
## 絵の差し替えに使う fade_time とは別物
@export_range(0.05, 3.0, 0.05) var veil_time := 0.5

@export_group("Camera Shake")
## 揺れが収まるまでの既定の秒数。コマ側の shake_time が 0 のとき使う
@export_range(0.05, 2.0, 0.05) var shake_time := 0.35
## 揺れの速さ (rad/秒)。大きいほど細かく震える
@export_range(10.0, 200.0, 5.0) var shake_speed := 90.0

@export_group("Audio")
## BGMの切り替え・停止にかける既定の秒数。コマ側の bgm_fade が 0 のとき使う
@export_range(0.0, 5.0, 0.1) var bgm_fade_time := 1.0
## フェードで落としきる音量 (dB)。ここまで下げてから止める
@export_range(-80.0, -20.0, 1.0) var bgm_min_db := -40.0

@export_group("Backdrop")
## イベント中、後ろのゲーム画面を隠す暗幕を出す。
## 背景を指定していないコマでもステージが透けないようにするためのもの
@export var cover_game := true
## 暗幕の色。既定は不透明の黒
@export var backdrop_color := Color(0.0, 0.0, 0.0, 1.0)

@export_group("Spotlight")
## 背景が黒い（絵が無い、または暗い絵）ときに、左右の立ち絵へ上からスポットライトを当てる
@export var spotlight := true
## 光源の高さ (px)。画面の上端が 0。マイナスほど画面の上の外になり、筋が細く長く見える
@export_range(-600.0, 300.0, 10.0) var spotlight_top := -160.0
## 喋っていない側の光の強さ（喋っている側を 1 とした割合）
@export_range(0.0, 1.0, 0.05) var spotlight_dim := 0.45
## 背景の絵をどこまで暗ければ「黒い背景」とみなすか（一番明るい点の明るさ 0〜1）
@export_range(0.0, 1.0, 0.01) var spotlight_dark_threshold := 0.25
## 光の当たっていない所をどれだけ暗くするか。0 で暗くしない、1 で真っ黒
@export_range(0.0, 1.0, 0.05) var spotlight_darken := 0.6

@export_group("Popup")
## ポップアップの横幅。画面幅に対する比率。資材リストの「画面の約1/3」に合わせてある
@export_range(0.15, 0.7, 0.01) var popup_width_ratio := 0.33
## ポップアップの中心位置。画面に対する比率。既定はテキストウインドウより上
@export var popup_center := Vector2(0.5, 0.38)
## 傾き (度)。まっすぐだと勢いが出ないので少し倒す
@export_range(-15.0, 15.0, 0.5) var popup_tilt_degrees := -4.0
## popup_hold が 0 のコマで使う表示秒数
@export_range(0.1, 3.0, 0.1) var popup_hold_default := 2.0
## 「ポンッ」と出るまでの秒数
@export_range(0.05, 0.6, 0.01) var popup_pop_time := 0.18
## 青枠が消えるまでの秒数
@export_range(0.1, 1.0, 0.05) var popup_out_time := 0.35
## 赤枠が割れて破片が散るまでの秒数。消えるのと同じ尺だと速すぎて読めない
@export_range(0.2, 1.5, 0.05) var popup_break_time := 0.55
## 出たときのSE。資材リストは「無音のポップアップは作らない」としている
@export var sfx_popup: AudioStream
## MISS が割れるときのSE
@export var sfx_popup_miss: AudioStream

@export_group("Debug")
## 台本の〔演出：…〕を画面の上に出す。まだ実装していない演出の確認用で、
## 製品の見た目ではない。再生中に F9 で切り替えられる
@export var show_notes := false

@export_group("Test")
## 改行とページ送りのたびに、話している側の立ち絵を次のパターンへ送る（動作確認用）。
## パターンは "OB_a.png" のような末尾1文字の連番から自動で集める。
## まばたき・口パクを入れたので既定では止めてある
@export var rotate_speaker_portrait := false

## BGM を鳴らすプレイヤー。Game と共用する（Game が自分のものを渡してくる）。
## 渡されなければ自前で用意する。編集ツールから単体で動かしたときのため
var bgm_player: AudioStreamPlayer
var _bgm_tween: Tween
## コマ単位の効果音。ポップアップのSEと食い合わないよう別に持つ
var _line_sfx: AudioStreamPlayer
## セリフの音。拍ごとに鳴らす
var _voice_sfx: AudioStreamPlayer
## コマに入れた本物の声（CutsceneLine.voice）。VOICE バスで鳴らす
var _line_voice: AudioStreamPlayer
## 今のコマに本物の声が入っているか。入っていれば拍の音は鳴らさない
var _line_has_voice := false
## 次に鳴らしてよい時刻。これで連射を防ぐ
var _voice_next_at := 0.0
## 後ろのゲーム画面を隠す暗幕。_bg より奥に置く
var _backdrop: ColorRect
var _bg: TextureRect
## _bg に噛ませたシェーダー。読めなかった場合は null（効果なしで動く）
var _bg_mat: ShaderMaterial
## 背景の上・立ち絵の下に置くスポットライトの板と、そのシェーダー
var _spot: ColorRect
var _spot_mat: ShaderMaterial
## 背景の絵ごとに「暗い絵か」を一度だけ測って覚えておく
var _dark_bg: Dictionary[Texture2D, bool] = {}
## いま立ち絵に重ねている絵。イベントの初めに CutsceneData.props で始め、
## コマの prop / clear_props で足したり外したりする
var _props: Array[PortraitProp] = []
var _left: TextureRect
var _right: TextureRect
var _used_rects: Dictionary[Texture2D, Rect2] = {}
## 暗幕と、背景の隠し具合で動いている Tween。
## 立ち絵と同じく、古いものを止めてから新しいものを作る。
## 止めずに重ねると、イベントが続いたときに前の指定が後から効いてしまう
var _backdrop_tween: Tween
var _bg_hide_tween: Tween
## 背景のズーム。_start_bg_zoom() 参照
var _bg_zoom_tween: Tween
## 背景の差し替えと一緒に始めるズーム。差し替えの瞬間（古い絵が消えたところ）で始める
var _pending_zoom: CutsceneLine
## 絵ごとに動いている出し入れの Tween。_fade_alpha() 参照
var _fade_tweens: Dictionary[TextureRect, Tween] = {}
## 画面全体をおおう幕と、その Tween。_run_fade() 参照
var _veil: ColorRect
var _veil_tween: Tween
## 揺れの Tween と、その位相。_shake() 参照
var _shake_tween: Tween
var _shake_phase := 0.0
## 編集ツールのプレビューでコマを積み直している間だけ真。
## 途中経過の揺れを出さないために見る
var _stacking := false
## 絵ごとに動いている暗転の Tween。_tween_value() 参照。
## 出し入れ（modulate:a）とは別の値を触るので、辞書も分けて持つ
var _dim_tweens: Dictionary[TextureRect, Tween] = {}
## そのコマで指定された立ち絵。ローテーションで差し替えても、
## 次の切り替え先を決める基準はこちらを見る
var _base_left: Texture2D
var _base_right: Texture2D
var _variant_step := 0
var _variant_cache: Dictionary = {}
## 立ち絵ごとのまばたき残り時間。[rect] -> 次に閉じるまでの秒数
var _blink_timer: Dictionary[TextureRect, float] = {}
var _blink_close: Dictionary[TextureRect, float] = {}
var _talking: Dictionary[TextureRect, bool] = {}
var _talk_timer := 0.0
var _part_cache: Dictionary = {}
## ポップアップ。表示のたびに作って捨てる方式ではなく、1つを使い回す
var _popup_root: Control
var _popup_panel: Panel
var _popup_img: TextureRect
var _popup_tween: Tween
var _popup_sfx: AudioStreamPlayer
var _window: PanelContainer
var _name_label: Label
var _text_label: RichTextLabel
var _note_box: PanelContainer
var _note_label: Label
## いま出しているコマ。F9 で表示を切り替えたときに出し直すために覚えておく
var _current: CutsceneLine
var _playing := false
var _advance := false
var _skip := false
## エディタからのプレビュー中。まばたき・口パクだけは動かしたいので
## _playing とは別に持つ（_playing を立てると送りの入力まで拾ってしまう）
var _previewing := false


func _ready() -> void:
	layer = 32
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_ui()
	visible = false


func _unhandled_input(event: InputEvent) -> void:
	# F9 は演出メモの表示切替。編集ツールのプレビュー中にも効かせたいので
	# _playing の判定より先に見る
	var f9 := event as InputEventKey
	if f9 and f9.pressed and not f9.echo and f9.keycode == KEY_F9:
		# 配布版（リリースのテンプレート）では効かせない。製品の見た目ではないため
		if (_playing or _previewing) and OS.is_debug_build():
			show_notes = not show_notes
			_show_note(_current)
			get_viewport().set_input_as_handled()
		return

	if not _playing:
		return

	# Enter はイベント全体のスキップ。送りとは別扱いにする
	# コントローラーでは OPTIONS（pogo_menu）がスキップ
	var skip_pressed := event.is_action_pressed(&"pogo_menu")
	if not skip_pressed and event is InputEventKey:
		var key := event as InputEventKey
		var is_enter := key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER
		skip_pressed = key.pressed and not key.echo and is_enter
	if skip_pressed:
		_skip = true
		_advance = true          # 待機中のループも抜けさせる
		_stop_line_voice()       # 飛ばした場面の声を残さない
		get_viewport().set_input_as_handled()
		return

	# 送りは Space / クリック / チャージボタン
	var pressed := event.is_action_pressed(&"pogo_charge")
	if not pressed and event is InputEventKey:
		var k := event as InputEventKey
		pressed = k.pressed and not k.echo and k.keycode == KEY_SPACE
	if not pressed and event is InputEventMouseButton:
		pressed = (event as InputEventMouseButton).pressed
	if pressed:
		_advance = true
		get_viewport().set_input_as_handled()


## イベントを最後まで再生する。呼び出し側は await できる
func play(data: CutsceneData) -> void:
	if data == null or data.lines.is_empty():
		# cover_now() で暗幕を下ろしたまま来ることがある。
		# 外さずに抜けると、画面が黒いままゲームが始まってしまう
		_clear_veil()
		if _backdrop:
			_backdrop.color.a = 0.0
		visible = false
		finished.emit()
		return

	_playing = true
	_previewing = false
	_skip = false
	_props = data.props.duplicate()
	visible = true
	get_tree().paused = true
	_fade_backdrop(1.0 if cover_game else 0.0)

	var last := _last_index(data)
	for i in data.lines.size():
		if _skip:
			break
		if data.lines[i] != null:
			await _play_line(data.lines[i], i == last)

	_skip = false                    # 以降の待ちは飛ばさない
	if data.clear_on_finish:
		await _exit_all()
		await _clear_all()
	else:
		_backdrop.color.a = 0.0      # 絵は残すが、暗幕だけは外す

	_stop_shake()                    # 揺れと幕をイベントの外へ持ち越さない
	_clear_veil()
	_props = []                      # 次のイベントへ持ち越さない（立ち絵は残ることがある）
	for r in [_left, _right]:
		_update_prop(r)
	get_tree().paused = false
	visible = false
	_playing = false
	finished.emit()


## 会話を始める前に、暗幕だけを先に下ろしておく。
##
## ステージの差し替えを隠すために使う。呼んだそのフレームから黒くなるので、
## 呼び出し側は「覆う → 差し替える → play()」の間にフレームを挟まないこと。
## 挟むとその1フレームだけステージが素通しで見える。
##
## 前のイベントの絵が残っていることがある（clear_on_finish が false のとき）ので、
## 一緒に片付ける
func cover_now() -> void:
	if _backdrop == null or not cover_game:
		return
	_reset_layers()
	if _backdrop_tween and _backdrop_tween.is_valid():
		_backdrop_tween.kill()
	_backdrop.color = Color(backdrop_color, backdrop_color.a)
	visible = true


## 暗幕だけを fade 秒かけて下ろす（cover_now() のゆっくり版）。会話は出さない。
## 下ろし終えると cover_now() と同じ状態になる。外すのは play() か uncover()
func cover_fade(fade := 0.6) -> void:
	if _backdrop == null or not cover_game:
		return
	if not visible:
		_reset_layers()
		_backdrop.color = Color(backdrop_color, 0.0)
	visible = true
	if _backdrop_tween and _backdrop_tween.is_valid():
		_backdrop_tween.kill()
	_backdrop_tween = _tween(_backdrop, "color:a", backdrop_color.a, fade)
	await _backdrop_tween.finished


## 前のイベントの絵や窓を、その場で全部消す（暗幕は触らない）
func _reset_layers() -> void:
	# その場で全部反映する。await を1つでも挟むと、そのフレームだけ
	# ステージが素通しで見える（ステージ差し替えの瞬間が覗く）。
	# _clear_all() は必ず1フレーム待つので、ここでは使えない

	# 前のイベントの絵が残っていることがある。Tween を止めて直接消す
	_window.visible = false
	_hide_popup()
	_current = null
	if _note_box:
		_note_box.visible = false
	for r in [_left, _right, _bg]:
		if r == null:
			continue
		_kill_rect_tweens(r)
		r.texture = null
		r.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_base_left = null
	_base_right = null
	_pending_zoom = null
	_reset_bg_zoom()
	if _bg_mat:
		_kill_bg_hide_tween()
		_bg_mat.set_shader_parameter("hide", 0.0)
		_set_bg_pattern(bg_pattern)
	_stop_shake()
	_clear_veil()


## cover_now() で下ろした暗幕を外す。
## 会話を出さずに終わる経路（冒頭イベントの無いステージ、読み込み失敗）で必ず呼ぶ。
## 呼び忘れると画面が黒いままゲームが始まる
func uncover() -> void:
	if _playing:
		return          # 再生中は play() の終わりが片付ける
	_clear_veil()
	if _backdrop:
		_backdrop.color.a = 0.0
	visible = false


## イベント編集ツール用。指定したコマの見た目を、入力待ちも文字送りもせずに作る。
##
## 立ち絵と背景は「指定したものだけ変わる」方式なので、途中のコマを単独で当てても
## 正しい絵にならない。必ず先頭から index まで積み直す。
## play() と違ってツリーは止めないので、編集UIは動いたままになる
func preview(data: CutsceneData, index: int) -> void:
	if data == null or data.lines.is_empty():
		return
	_previewing = true
	_props = data.props.duplicate()
	visible = true
	if cover_game:
		_backdrop.color.a = backdrop_color.a

	# 積み直しの途中経過は見せたくないので、フェードを切って一気に当てる
	var saved := fade_time
	fade_time = 0.0
	await _clear_all()
	var last := clampi(index, 0, data.lines.size() - 1)
	for i in last + 1:
		# 揺れと幕は選んだコマのぶんだけ見せたいので、
		# そこへ至るまでのコマは「積み直し中」として動かさずに当てる
		_stacking = i < last
		if data.lines[i]:
			_apply_visuals(data.lines[i])
	_stacking = false
	fade_time = saved

	var line := data.lines[last]
	# 幕は待たずに動かす。待つと編集UIが固まる
	if line:
		_run_fade(line, not _closes_veil(line.fade))
	_show_note(line)
	if line == null or line.text.strip_edges() == "":
		_window.visible = false
		return
	_window.visible = true
	_name_label.visible = line.speaker != ""
	_name_label.text = line.speaker
	_text_label.text = line.text
	_text_label.visible_characters = _text_label.get_total_character_count()
	_set_talking(line.speaking)      # 誰が喋っているか分かるよう口は動かしておく


## プレビューを終う
func end_preview() -> void:
	_previewing = false
	_stop_shake()
	_clear_veil()
	_backdrop.color.a = 0.0
	_set_talking(CutsceneLine.Side.NONE)
	visible = false


func _play_line(line: CutsceneLine, is_last := false) -> void:
	_show_note(line)
	if line.delay > 0.0:
		await _wait(line.delay)
	if _skip:
		return

	_apply_visuals(line)
	_apply_audio(line)
	# 幕を上げる指定（黒から/白から）とフラッシュは本文より先。
	# 暗転の途中で喋り出すと読みにくいため
	await _run_fade(line, true)
	if _skip:
		return

	if line.text.strip_edges() == "":
		if is_last:
			# 締めのコマ（どのイベントも、本文なしで暗転と曲止めだけのコマで終わる）。
			# ここで窓だけ消すと、暗転しきるまで立ち絵が画面に浮いて見える。
			# 先に立ち絵を左右へはけさせ、それから窓を消して暗転へ進む
			await _exit_cast()
		_window.visible = false
		# 背景のズームがあるコマは、ズームを見せ切ってから次へ進む
		var hold := maxf(fade_time, 0.05)
		if line.bg_zoom > 0.0:
			hold = maxf(hold, line.bg_zoom_time)
		await _wait(hold)
		await _run_fade(line, false)
		return

	_window.visible = true
	_name_label.visible = line.speaker != ""
	_name_label.text = line.speaker
	_text_label.text = line.text

	# 文字送りは visible_characters（整数）で行う。
	# visible_ratio は丸めで、-1（全部出す）はこの環境では末尾1文字が出ないため、
	# 出し切るときも総文字数をそのまま入れる
	_advance = false
	_set_talking(line.speaking)
	var total := _text_label.get_total_character_count()
	if type_speed > 0.0 and total > 0:
		# 改行を跨いだところで立ち絵を送るため、BBCode を除いた本文で位置を拾っておく
		var breaks := _newline_positions()
		var next_break := 0
		_text_label.visible_characters = 0
		var shown := 0.0
		var voiced_upto := 0
		while shown < float(total):
			if _advance:
				_advance = false
				break
			if _skip:
				return
			await get_tree().process_frame
			shown += get_process_delta_time() / maxf(type_speed, 0.001)
			_text_label.visible_characters = mini(int(shown), total)
			# 新しく出た文字に拍の頭があれば声を鳴らす
			if _text_label.visible_characters > voiced_upto:
				_speak(_text_label.get_parsed_text(), voiced_upto,
					_text_label.visible_characters, line.speaker)
				voiced_upto = _text_label.visible_characters
			while next_break < breaks.size() and _text_label.visible_characters > breaks[next_break]:
				next_break += 1
				_rotate_speaker(line.speaking)
	_text_label.visible_characters = total
	_set_talking(CutsceneLine.Side.NONE)      # 出し終わったら口を閉じる

	if line.auto_advance > 0.0:
		await _wait(line.auto_advance)
	elif is_last:
		# 最後のコマはキー入力を待たない。読む間だけ置いて、そのまま
		# 次のシーケンス（記憶コレクションや時間経過）へ渡す
		await _wait_advance(last_line_hold)
	else:
		_advance = false
		while not _advance and not _skip:
			await get_tree().process_frame
		_advance = false

	# 幕を下ろす指定（黒へ/白へ）は本文を読み終えてから。
	# 先に下ろすと、そのコマの本文が幕の裏で進んでしまう
	await _run_fade(line, false)


## 本文中の改行の位置。visible_characters と突き合わせるため、
## タグを除いた表示上の文字数で数える
func _newline_positions() -> PackedInt32Array:
	var result: PackedInt32Array = []
	var parsed := _text_label.get_parsed_text()
	for i in parsed.length():
		if parsed[i] == "\n":
			result.append(i)
	return result


## 最後のコマの番号。末尾に空のコマが並んでいても、
## 中身のある最後のものを最後として扱う。無ければ -1
func _last_index(data: CutsceneData) -> int:
	var last := -1
	for i in data.lines.size():
		if data.lines[i] != null:
			last = i
	return last


## 送り入力かスキップが来たら途中で抜ける待ち
func _wait_advance(sec: float) -> void:
	_advance = false
	var elapsed := 0.0
	while elapsed < sec:
		if _advance or _skip:
			break
		await get_tree().process_frame
		elapsed += get_process_delta_time()
	_advance = false


## pause 中でも進む待ち。スキップされたら途中で抜ける
func _wait(sec: float) -> void:
	var elapsed := 0.0
	while elapsed < sec:
		if _skip:
			return
		await get_tree().process_frame
		elapsed += get_process_delta_time()


## スキップに影響されない待ち。終了時のフェードなど、必ず見せたいものに使う
func _wait_fixed(sec: float) -> void:
	await get_tree().create_timer(sec, true, false, true).timeout


func _apply_visuals(line: CutsceneLine) -> void:
	var zoom := line if line.bg_zoom > 0.0 else null
	if line.clear_background or line.background:
		# 絵を差し替えるときは、古い絵が消えてから新しい絵でズームを始める。
		# 先に始めると、消えていく古い絵がズームし始めてしまう
		_pending_zoom = zoom
		if _bg_zoom_tween and _bg_zoom_tween.is_valid():
			_bg_zoom_tween.kill()
		_fade_texture(_bg, null if line.clear_background else line.background)
	elif zoom:
		_start_bg_zoom(zoom)
	if line.bg_hide >= 0.0:
		_fade_bg_hide(line.bg_hide)
	if line.bg_pattern >= 0:
		_set_bg_pattern(line.bg_pattern)

	_show_popup(line)
	if line.clear_props or line.prop:
		if line.clear_props:
			_props.clear()
		if line.prop and not _props.has(line.prop):
			_props.append(line.prop)
		for r in [_left, _right]:
			_update_prop(r)
	_update_portrait(_left, line.left, line.clear_left, line.slide_in, true)
	_update_portrait(_right, line.right, line.clear_right, line.slide_in, false)
	if line.clear_left:
		_base_left = null
	elif line.left:
		_base_left = line.left
	if line.clear_right:
		_base_right = null
	elif line.right:
		_base_right = line.right
	_apply_dim(line.speaking)
	if line.shake > 0.0 and not _stacking:
		_shake(line.shake, line.shake_time)
	if _stacking and line.fade != CutsceneLine.Fade.NONE:
		# 積み直しの途中。動かさず、そのコマが終わった状態だけ当てる
		_set_veil(_veil_color(line.fade), _veil_end_alpha(line.fade))
	_rotate_speaker(line.speaking)


func _update_portrait(rect: TextureRect, tex: Texture2D, clear: bool,
		slide: bool, is_left: bool) -> void:
	if clear:
		_fade_texture(rect, null)
		return
	if tex == null:
		return
	var appearing := rect.texture == null
	rect.texture = tex
	_update_parts(rect)
	_layout_portrait(rect, is_left)
	if appearing and slide:
		var offset := _screen().x * slide_distance
		rect.position.x += -offset if is_left else offset
		rect.modulate.a = 0.0
		_tween(rect, "position:x", _portrait_x(rect, is_left), fade_time)
	_fade_alpha(rect, 1.0, fade_time)


func _set_talking(speaking: int) -> void:
	var both := speaking == CutsceneLine.Side.BOTH
	_talking[_left] = both or speaking == CutsceneLine.Side.LEFT
	_talking[_right] = both or speaking == CutsceneLine.Side.RIGHT


func _process(delta: float) -> void:
	_update_spotlight()
	if not (_playing or _previewing) or not animate_portrait:
		return
	_talk_timer += delta
	for rect in [_left, _right]:
		_update_blink(rect, delta)
		_update_mouth(rect)


## まばたき。閉じている間だけ差分を出す
func _update_blink(rect: TextureRect, delta: float) -> void:
	if rect == null or rect.texture == null:
		return
	var eye: TextureRect = rect.get_node_or_null(^"Eye")
	if eye == null or eye.texture == null:
		return
	var closing: float = _blink_close.get(rect, 0.0)
	if closing > 0.0:
		closing -= delta
		_blink_close[rect] = closing
		eye.visible = closing > 0.0
		if closing <= 0.0:
			_blink_timer[rect] = randf_range(blink_interval.x, blink_interval.y)
		return
	var wait: float = _blink_timer.get(rect, randf_range(blink_interval.x, blink_interval.y)) - delta
	_blink_timer[rect] = wait
	if wait <= 0.0:
		_blink_close[rect] = blink_hold
		eye.visible = true


## 口パク。喋っている間だけ開閉を繰り返し、黙っているときは閉じたままにする
## 拍として数えない文字。小書き文字・長音符・記号・空白。
## 「しゅっぱつ」なら「しゅ」「ぱ」「つ」の3回だけ鳴る
const VOICE_SKIP := "ぁぃぅぇぉっゃゅょァィゥェォッャュョーｰー" 	+ "、。，．・…‥！？!?「」『』（）()　 
	
"


## 新しく出た文字のうち拍の頭があれば、一度だけ声を鳴らす。
##
## 位置は BBCode を除いた本文（get_parsed_text）で数える。
## visible_characters もその基準なので、タグを拍として数えずに済む
func _speak(parsed: String, from: int, to: int, speaker: String) -> void:
	if _voice_sfx == null or voice_stream == null or speaker == "":
		return          # 地の文（話者なし）では鳴らさない
	if _line_has_voice:
		return          # 本物の声が入っているコマ。重ねると聞き取れない
	var now := Time.get_ticks_msec() * 0.001
	if now < _voice_next_at:
		return
	var has_mora := false
	for i in range(from, mini(to, parsed.length())):
		if not VOICE_SKIP.contains(parsed[i]):
			has_mora = true
			break
	if not has_mora:
		return
	_voice_next_at = now + voice_min_interval
	var base: float = voice_pitch.get(speaker, 1.0)
	_voice_sfx.pitch_scale = maxf(0.01,
		base * (1.0 + randf_range(-voice_pitch_jitter, voice_pitch_jitter)))
	# 頭の無音を飛ばした位置から鳴らす
	_voice_sfx.play(voice_start)


func _update_mouth(rect: TextureRect) -> void:
	if rect == null or rect.texture == null:
		return
	var mouth: TextureRect = rect.get_node_or_null(^"Mouth")
	if mouth == null or mouth.texture == null:
		return
	if not _talking.get(rect, false):
		mouth.visible = true          # 差分が閉じ口。出しっぱなしで口を閉じておく
		return
	mouth.visible = int(_talk_timer / maxf(talk_step, 0.01)) % 2 == 0


## 立ち絵に対応する目・口の差分を差し込む。無ければ非表示のままにする
func _update_parts(rect: TextureRect) -> void:
	for part in ["Eye", "Mouth"]:
		var node: TextureRect = rect.get_node_or_null(NodePath(part))
		if node == null:
			continue
		node.texture = _part_texture(rect.texture, part.to_lower())
		node.visible = false
	_update_prop(rect)


## このイベントの重ねる絵（CutsceneData.props）のうち、いまの立ち絵に当たるものを重ねる。
## 位置と倍率は立ち絵のキャンバスのピクセルなので、画面での立ち絵の倍率を掛けて置く
func _update_prop(rect: TextureRect) -> void:
	if rect == null:
		return
	var node: TextureRect = rect.get_node_or_null(^"Prop")
	if node == null:
		return
	var prop: PortraitProp = null
	if rect.texture:
		for p in _props:
			if p and p.texture and p.targets.has(rect.texture):
				prop = p
				break
	node.visible = prop != null
	if prop == null:
		node.texture = null
		return
	var ts := rect.texture.get_size()
	var k := rect.size.x / ts.x if ts.x > 0.0 else 1.0
	node.texture = prop.texture
	node.position = prop.position * k
	node.size = prop.texture.get_size() * prop.scale * k


## "OB_a.png" から "OB_a_eye.png" のような差分を引く
func _part_texture(tex: Texture2D, suffix: String) -> Texture2D:
	if tex == null:
		return null
	var key := "%s#%s" % [tex.resource_path, suffix]
	if _part_cache.has(key):
		return _part_cache[key]
	var path := "%s_%s.%s" % [tex.resource_path.get_basename(), suffix,
		tex.resource_path.get_extension()]
	var found: Texture2D = load(path) if ResourceLoader.exists(path) else null
	_part_cache[key] = found
	return found


## 話している側の立ち絵を次のパターンへ送る。
## レイアウトは差し替え前のまま使う。パターンは同じキャンバスに描かれている前提で、
## 測り直すと中身の大きさの違いで立ち位置が跳ねてしまうため
func _rotate_speaker(speaking: int) -> void:
	if not rotate_speaker_portrait:
		return
	_variant_step += 1
	var both := speaking == CutsceneLine.Side.BOTH
	if both or speaking == CutsceneLine.Side.LEFT:
		_apply_variant(_left, _base_left)
	if both or speaking == CutsceneLine.Side.RIGHT:
		_apply_variant(_right, _base_right)


func _apply_variant(rect: TextureRect, base: Texture2D) -> void:
	if rect == null or base == null or rect.texture == null:
		return
	var list := _variants_of(base)
	if list.size() > 1:
		rect.texture = list[_variant_step % list.size()]
		_update_parts(rect)


## 末尾1文字が連番になっている絵をまとめて集める。
## "OB_a.png" を渡すと OB_a〜OB_e が、途切れたところで打ち切られる。
## 絵を追加すればそのまま輪に入るので、増やすたびに設定を触らなくてよい
func _variants_of(tex: Texture2D) -> Array[Texture2D]:
	var path := tex.resource_path
	if _variant_cache.has(path):
		var cached: Array[Texture2D] = _variant_cache[path]
		return cached

	var list: Array[Texture2D] = []
	var base_path := path.get_basename()
	var ext := path.get_extension()
	if base_path.length() >= 2 and base_path[base_path.length() - 2] == "_":
		var stem := base_path.substr(0, base_path.length() - 1)
		for i in 26:
			var p := "%s%s.%s" % [stem, char("a".unicode_at(0) + i), ext]
			if not ResourceLoader.exists(p):
				break
			list.append(load(p))
	if list.is_empty():
		list.append(tex)
	_variant_cache[path] = list
	return list


func _apply_dim(speaking: int) -> void:
	var left_on := speaking == CutsceneLine.Side.LEFT or speaking == CutsceneLine.Side.BOTH
	var right_on := speaking == CutsceneLine.Side.RIGHT or speaking == CutsceneLine.Side.BOTH
	if speaking == CutsceneLine.Side.NONE:
		left_on = true
		right_on = true
	_tween_value(_left, 1.0 if left_on else dim_amount)
	_tween_value(_right, 1.0 if right_on else dim_amount)


func _fade_texture(rect: TextureRect, tex: Texture2D) -> void:
	if tex == null:
		var t := _fade_alpha(rect, 0.0, fade_time)
		if t:
			t.finished.connect(func() -> void:
				if rect.modulate.a <= 0.01:
					rect.texture = null
					_on_texture_swapped(rect))
		return
	if rect.texture == null:
		rect.texture = tex
		rect.modulate.a = 0.0
		_on_texture_swapped(rect)
		_fade_alpha(rect, 1.0, fade_time)
		return
	# 既に何か出ているときは一度落としてから差し替える（簡易クロスフェード）
	var t2 := _fade_alpha(rect, 0.0, fade_time * 0.5)
	if t2:
		t2.finished.connect(func() -> void:
			rect.texture = tex
			_on_texture_swapped(rect)
			_fade_alpha(rect, 1.0, fade_time * 0.5))


## 絵が差し替わった瞬間。背景ならズームを元に戻し、そのコマのズームがあれば始める
func _on_texture_swapped(rect: TextureRect) -> void:
	if rect != _bg:
		return
	_reset_bg_zoom()
	var zoom := _pending_zoom
	_pending_zoom = null
	if zoom and _bg.texture:
		_start_bg_zoom(zoom)


## 絵の出し入れ（modulate:a）の Tween。同じ絵に対しては常に最新の1本だけを生かす。
## 前のフェードを残すと、消すフェードの終わりで絵を外す処理が、
## 後から差し込んだ立ち絵まで外してしまう（イベントを続けて流したときに起きる）
func _fade_alpha(rect: TextureRect, to: float, time: float) -> Tween:
	var old: Tween = _fade_tweens.get(rect)
	if old and old.is_valid():
		old.kill()
	var tw := _tween(rect, "modulate:a", to, time)
	_fade_tweens[rect] = tw
	return tw


## その絵に対して動いている Tween（出し入れと暗転）を止める
func _kill_rect_tweens(rect: TextureRect) -> void:
	var fade: Tween = _fade_tweens.get(rect)
	if fade and fade.is_valid():
		fade.kill()
	_fade_tweens.erase(rect)
	var dim: Tween = _dim_tweens.get(rect)
	if dim and dim.is_valid():
		dim.kill()
	_dim_tweens.erase(rect)


## pause 中でも進む Tween を作る
func _tween(node: Object, prop: String, to: Variant, time: float) -> Tween:
	if node == null:
		return null
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_SINE)
	tw.tween_property(node, prop, to, time)
	return tw


## 喋っていない側を暗くする（modulate:v）。出し入れと同じく、
## 同じ絵に対しては常に最新の1本だけを生かす。前の暗転を残すと、
## コマが速く切り替わったときに古い濃さが後から効いてちらつく
func _tween_value(rect: TextureRect, value: float) -> void:
	if rect == null or rect.texture == null:
		return
	var old: Tween = _dim_tweens.get(rect)
	if old and old.is_valid():
		old.kill()
	_dim_tweens[rect] = _tween(rect, "modulate:v", value, fade_time)


## 暗幕の濃さを変える。0 でゲーム画面が見える
func _fade_backdrop(to: float) -> void:
	if _backdrop == null:
		return
	if _backdrop_tween and _backdrop_tween.is_valid():
		_backdrop_tween.kill()
	_backdrop.color = Color(backdrop_color, _backdrop.color.a)
	_backdrop_tween = _tween(_backdrop, "color:a", to * backdrop_color.a, fade_time)


## イベントの締め。立ち絵を左右へはけさせ、窓を消し、暗転する。
## このあと _clear_all() が幕を外してゲーム画面へ戻す。
## 先に窓を消すと、立ち絵だけが画面に浮いて見えるため、この順にしている
func _exit_all() -> void:
	await _exit_cast()
	# 3. 暗転。背景の絵を消しながら暗幕を下ろす
	if _bg and _bg.texture:
		_fade_texture(_bg, null)
	if _backdrop and cover_game:
		_fade_backdrop(1.0)
		await _wait_fixed(fade_time + end_black_hold)


## 立ち絵を左右へはけさせてから、窓を消す。既に片付いていれば何もしない
func _exit_cast() -> void:
	_hide_popup()
	if _note_box:
		_note_box.visible = false
	# 1. 立ち絵を左右へはけさせる（左は左へ、右は右へ。動かしながら薄くする）
	var moving := false
	for side in [[_left, true], [_right, false]]:
		var rect: TextureRect = side[0]
		if rect == null or rect.texture == null or rect.modulate.a <= 0.01:
			continue
		var off := _screen().x * exit_distance
		_tween(rect, "position:x", rect.position.x + (-off if side[1] else off), exit_time)
		_fade_texture_over(rect, exit_time)
		moving = true
	if moving and exit_time > 0.0:
		await _wait_fixed(exit_time)
	# 2. 窓を消す
	if _window.visible and window_fade_time > 0.0:
		var tw := _tween(_window, "modulate:a", 0.0, window_fade_time)
		await _wait_fixed(window_fade_time)
		if tw and tw.is_valid():
			tw.kill()
	_window.visible = false
	_window.modulate.a = 1.0


## 立ち絵を time 秒かけて消し、消えきったら絵を外す
func _fade_texture_over(rect: TextureRect, time: float) -> void:
	var t := _fade_alpha(rect, 0.0, time)
	if t:
		t.finished.connect(func() -> void:
			if rect.modulate.a <= 0.01:
				rect.texture = null)


func _clear_all() -> void:
	_window.visible = false
	_hide_popup()
	_current = null
	if _note_box:
		_note_box.visible = false
	for r in [_left, _right, _bg]:
		_fade_texture(r, null)
	if _bg_mat:
		# 走っている Tween を止めてから書く。止めないと直後に上書きされる
		_kill_bg_hide_tween()
		_bg_mat.set_shader_parameter("hide", 0.0)   # 次のイベントへ持ち越さない
		_set_bg_pattern(bg_pattern)                 # 動かし方も既定へ戻す
	_stop_shake()
	# 幕は fade_time かけて外す。下ろしたまま終わるコマがあるので、
	# 即座に外すと黒からステージへ飛ぶように切り替わる
	_fade_out_veil()
	_fade_backdrop(0.0)
	await _wait_fixed(fade_time)


## 背景を画面ぴったりに置く。margin を入れると四方へ広げる。
##
## 素材は 640x360（画面の 1/3）で作ってある。画面と同じ 16:9 のまま置くと
## ちょうど3倍に拡大されるので、点がきれいに3x3へ並ぶ。
## 暗幕のように四方へ同じ量だけ広げると縦横比が変わり、
## KEEP_ASPECT_COVERED が左右を切って倍率も半端になる（3.175倍など）。
## このプロジェクトの既定のテクスチャフィルタは Nearest なので、
## 半端な倍率だと点の大きさが場所によって変わってガタつく。
##
## そのため、広げるときも画面と同じ縦横比を保つ。
## 揺らしている間だけ広げて、端に隙間が出ないようにする
func _layout_bg(margin: float) -> void:
	if _bg == null:
		return
	var screen := _screen()
	var mx := maxf(margin, 0.0)
	var my := mx * screen.y / maxf(screen.x, 1.0)
	_bg.offset_left = -mx
	_bg.offset_right = mx
	_bg.offset_top = -my
	_bg.offset_bottom = my


## 揺らしても端に隙間が出ないよう、画面いっぱいの Control を四方へ広げる。
## 単色の暗幕と幕にだけ使う。絵の乗る背景は _layout_bg() を使うこと
func _grow(rect: Control) -> void:
	rect.offset_left = -SHAKE_MARGIN
	rect.offset_top = -SHAKE_MARGIN
	rect.offset_right = SHAKE_MARGIN
	rect.offset_bottom = SHAKE_MARGIN


func _screen() -> Vector2:
	return Vector2(
		ProjectSettings.get_setting("display/window/size/viewport_width", 1920),
		ProjectSettings.get_setting("display/window/size/viewport_height", 1080))


func _build_ui() -> void:
	_backdrop = ColorRect.new()
	_backdrop.name = "Backdrop"
	_backdrop.color = Color(backdrop_color, 0.0)
	_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_grow(_backdrop)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_backdrop)

	_bg = TextureRect.new()
	_bg.name = "Bg"
	_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_layout_bg(0.0)
	_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg.modulate.a = 0.0
	add_child(_bg)
	_setup_bg_material()
	_build_spotlight()

	_left = _make_portrait("PortraitLeft", true)
	_right = _make_portrait("PortraitRight", false)

	_build_popup()

	_window = PanelContainer.new()
	_window.name = "Window"
	_window.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_window.offset_left = window_margin
	_window.offset_right = -window_margin
	_window.offset_top = -window_height - window_margin
	_window.offset_bottom = -window_margin
	_window.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_window)

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.07, 0.11, 0.88)
	style.border_color = Color(0.55, 0.65, 0.85, 0.7)
	style.set_border_width_all(2)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(20)
	_window.add_theme_stylebox_override("panel", style)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	_window.add_child(box)

	_name_label = Label.new()
	_name_label.add_theme_font_override("font", TALK_FONT)
	_name_label.add_theme_font_size_override("font_size", name_font_size)
	_name_label.add_theme_color_override("font_color", Color(1.0, 0.88, 0.45))
	box.add_child(_name_label)

	_text_label = RichTextLabel.new()
	_text_label.bbcode_enabled = true
	_text_label.scroll_active = false
	_text_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_text_label.add_theme_font_override("normal_font", TALK_FONT)
	_text_label.add_theme_font_override("bold_font", TALK_FONT)
	_text_label.add_theme_font_size_override("normal_font_size", text_font_size)
	_text_label.add_theme_font_size_override("bold_font_size", text_font_size)
	box.add_child(_text_label)

	_window.visible = false
	_build_veil()
	_build_note_box()


## 画面全体をおおう幕。暗転・明転・フラッシュに使う。
## ウインドウより後に足すので、本文ごと隠れる。
## 〔演出：…〕の枠だけは確認用なので、この上に残す
func _build_veil() -> void:
	_veil = ColorRect.new()
	_veil.name = "Veil"
	_veil.color = Color(0.0, 0.0, 0.0, 0.0)
	_veil.set_anchors_preset(Control.PRESET_FULL_RECT)
	_grow(_veil)
	_veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_veil)


## 〔演出：…〕を出す枠。本文のウインドウとぶつからないよう画面の上に置く
func _build_note_box() -> void:
	_note_box = PanelContainer.new()
	_note_box.name = "Note"
	_note_box.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_note_box.offset_left = window_margin
	_note_box.offset_right = -window_margin
	_note_box.offset_top = window_margin
	_note_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_note_box.visible = false
	add_child(_note_box)

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.10, 0.09, 0.02, 0.85)
	style.border_color = Color(1.0, 0.82, 0.30, 0.8)
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(14)
	_note_box.add_theme_stylebox_override("panel", style)

	_note_label = Label.new()
	_note_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note_label.add_theme_font_size_override("font_size", 22)
	_note_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.45))
	_note_box.add_child(_note_label)


func _show_note(line: CutsceneLine) -> void:
	_current = line
	if _note_box == null:
		return
	var text := line.note if line else ""
	_note_label.text = text
	_note_box.visible = show_notes and text != ""


func _make_portrait(node_name: String, is_left: bool) -> TextureRect:
	var rect := TextureRect.new()
	rect.name = node_name
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# 立ち絵は表示サイズより大きい絵を縮小して使う。
	# 最近傍で縮小すると輪郭がガタつくので線形補間にする
	rect.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	rect.modulate.a = 0.0
	add_child(rect)
	# 目と口の差分は立ち絵の子として重ねる。位置・大きさ・暗転が親のものを
	# そのまま引き継ぐので、レイアウトを二重に計算しなくてよい
	_add_overlay(rect, "Eye")
	_add_overlay(rect, "Mouth")
	# 手に持った物など、イベントごとに重ねる絵。目と口より手前に置く
	var prop := TextureRect.new()
	prop.name = "Prop"
	prop.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	prop.stretch_mode = TextureRect.STRETCH_SCALE
	prop.texture_filter = rect.texture_filter
	prop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	prop.visible = false
	rect.add_child(prop)
	_layout_portrait(rect, is_left)
	return rect


func _add_overlay(parent: TextureRect, node_name: String) -> void:
	var rect := TextureRect.new()
	rect.name = node_name
	rect.expand_mode = parent.expand_mode
	rect.stretch_mode = parent.stretch_mode
	rect.texture_filter = parent.texture_filter
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.visible = false
	parent.add_child(rect)


func _layout_portrait(rect: TextureRect, is_left: bool) -> void:
	var screen := _screen()
	# ウインドウより上を立ち絵の置き場にする
	var available := screen.y - window_height - window_margin * 1.5
	if rect.texture == null:
		var fallback := minf(screen.y * portrait_height_ratio, available)
		rect.size = Vector2(fallback * 0.6, fallback)
		rect.position = Vector2(
			_portrait_x(rect, is_left),
			available - fallback + _portrait_offset(is_left).y)
		return

	var ts := rect.texture.get_size()
	var used := _used_rect(rect.texture)
	var s := screen.y * portrait_height_ratio / ts.y
	# 頭が切れないよう、絵の中身がウインドウより上に収まる大きさに抑える
	if used.size.y * s > available:
		s = available / used.size.y
	# 1枚が画面幅を占領しないよう頭打ちにする。
	# 中身ではなくキャンバス基準で見るので、絵の周りの余白の取り方で
	# キャラごとの大きさ（人物は大きく、小さい生き物は小さく）を作れる
	var max_w := screen.x * portrait_max_width_ratio
	if ts.x * s > max_w:
		s = max_w / ts.x

	rect.size = ts * s
	rect.position = Vector2(
		_portrait_x(rect, is_left),
		available - used.end.y * s + _portrait_offset(is_left).y)
	_update_prop(rect)


## 透明な余白の量は絵ごとに違うので、キャンバスの端ではなく
## 中身の端を基準に置く。そうしないと絵を差し替えるたびに立ち位置がずれる
func _portrait_x(rect: TextureRect, is_left: bool) -> float:
	var screen_w := _screen().x
	var inset := screen_w * portrait_inset
	var used := Rect2(Vector2.ZERO, rect.size)
	if rect.texture:
		var ts := rect.texture.get_size()
		if ts.x > 0.0 and ts.y > 0.0:
			used = _used_rect(rect.texture)
			used.position *= rect.size.x / ts.x
			used.size *= rect.size.x / ts.x
	# ずらす量はここで足す。スライドインの着地点もこの値を使うので、
	# ここに入れておかないと滑り込んだあとに位置が飛ぶ
	var shift := _portrait_offset(is_left).x
	if is_left:
		return inset - used.position.x + shift
	return screen_w - inset - used.end.x + shift


## 左右どちらの立ち絵をどれだけずらすか (px)
func _portrait_offset(is_left: bool) -> Vector2:
	return portrait_offset_left if is_left else portrait_offset_right


## 不透明部分の矩形 (テクスチャのピクセル単位)。
## get_image() は重いのでテクスチャごとに一度だけ測って使い回す
func _used_rect(tex: Texture2D) -> Rect2:
	if _used_rects.has(tex):
		return _used_rects[tex]
	var result := Rect2(Vector2.ZERO, tex.get_size())
	var img := tex.get_image()
	if img:
		var used := img.get_used_rect()
		if used.size.x > 0 and used.size.y > 0:
			result = Rect2(used)
	_used_rects[tex] = result
	return result


# ─────────────────────────────────────── ポップアップ（カットイン）
##
## 立ち絵と背景だけでは伝わらない「動作・音・気づき」を一枚絵で補う。
## 資材リストの取り決めに合わせてあり、枠の色で2種類を区別する。
##   青枠 (TALK) … 実況ポップアップ。そのまま消える
##   赤枠 (MISS) … 誤答カットイン。ヒビの代わりに破片へ割れる
## 同じ見た目だと「今のは間違いなの？」と迷わせるので、色は必ず分ける。


func _build_popup() -> void:
	_popup_root = Control.new()
	_popup_root.name = "Popup"
	_popup_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_popup_root.visible = false
	add_child(_popup_root)

	_popup_panel = Panel.new()
	_popup_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_popup_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_popup_root.add_child(_popup_panel)

	_popup_img = TextureRect.new()
	_popup_img.set_anchors_preset(Control.PRESET_FULL_RECT)
	_popup_img.offset_left = POPUP_PAD
	_popup_img.offset_top = POPUP_PAD
	_popup_img.offset_right = -POPUP_PAD
	_popup_img.offset_bottom = -POPUP_PAD
	_popup_img.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_popup_img.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_popup_img.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_popup_root.add_child(_popup_img)

	_popup_sfx = AudioStreamPlayer.new()
	_popup_sfx.name = "PopupSfx"
	_popup_sfx.bus = "SE"
	_popup_sfx.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_popup_sfx)

	_line_sfx = AudioStreamPlayer.new()
	_line_sfx.name = "LineSfx"
	_line_sfx.bus = "SE"
	_line_sfx.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_line_sfx)

	_voice_sfx = AudioStreamPlayer.new()
	_voice_sfx.name = "VoiceSfx"
	_voice_sfx.bus = "SE"
	_voice_sfx.process_mode = Node.PROCESS_MODE_ALWAYS
	# 同時に1つだけ。次の拍が前の音を切るので、長い音源でも短いブリップになる
	_voice_sfx.max_polyphony = 1
	_voice_sfx.stream = voice_stream
	add_child(_voice_sfx)

	_line_voice = AudioStreamPlayer.new()
	_line_voice.name = "LineVoice"
	# ボイスは OPTIONS の VOICE VOLUME で調整できるように。古い bus_layout なら SE
	_line_voice.bus = "VOICE" if AudioServer.get_bus_index("VOICE") != -1 else "SE"
	_line_voice.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_line_voice)


## 白フチ＋影の枠。色で種別を分ける
func _popup_style(kind: int) -> StyleBoxFlat:
	var st := StyleBoxFlat.new()
	st.bg_color = Color(1.0, 1.0, 1.0, 0.96)
	st.border_color = (Color(0.29, 0.56, 0.89) if kind == CutsceneLine.PopupKind.TALK
		else Color(0.85, 0.25, 0.25))
	st.set_border_width_all(POPUP_PAD)
	st.set_corner_radius_all(6)
	st.shadow_color = Color(0.0, 0.0, 0.0, 0.45)
	st.shadow_size = 10
	st.shadow_offset = Vector2(4, 6)
	return st


## そのコマのポップアップを出す。出しっぱなしにはせず、hold のあと自分で消える。
## 文字送りは止めないので、会話と並行して見せられる
func _show_popup(line: CutsceneLine) -> void:
	if line.popup == null:
		return
	_hide_popup()

	var screen := _screen()
	var tex_size := line.popup.get_size()
	var w: float = screen.x * popup_width_ratio
	var h: float = w * (tex_size.y / maxf(tex_size.x, 1.0))

	_popup_panel.add_theme_stylebox_override("panel", _popup_style(line.popup_kind))
	_popup_img.texture = line.popup
	_popup_root.size = Vector2(w, h)
	_popup_root.pivot_offset = _popup_root.size * 0.5
	_popup_root.position = screen * popup_center - _popup_root.pivot_offset
	_popup_root.rotation_degrees = popup_tilt_degrees
	_popup_root.modulate.a = 1.0
	_popup_root.scale = Vector2(0.6, 0.6)
	_popup_root.visible = true

	_play_popup_sfx(sfx_popup)

	var hold: float = line.popup_hold if line.popup_hold > 0.0 else popup_hold_default
	var kind := line.popup_kind
	_popup_tween = _new_tween()
	# 「ポンッ」と弾む。行き過ぎてから戻す
	_popup_tween.tween_property(_popup_root, "scale", Vector2(1.08, 1.08), popup_pop_time)
	_popup_tween.tween_property(_popup_root, "scale", Vector2.ONE, popup_pop_time * 0.5)
	_popup_tween.tween_interval(hold)
	_popup_tween.tween_callback(func() -> void: _dismiss_popup(kind))


func _dismiss_popup(kind: int) -> void:
	if not _popup_root or not _popup_root.visible:
		return
	if kind == CutsceneLine.PopupKind.MISS:
		_break_popup()
		return
	# 引っ込める Tween も _popup_tween に持たせる。持たせないと、引っ込めている途中で
	# 次のコマが別のポップアップを出したとき止められず、終わりの _hide_popup が
	# 出たばかりの新しいほうを消してしまう（酒瓶→小指のように続けて出すと一瞬で消えた）
	var tw := _new_tween()
	_popup_tween = tw
	tw.set_parallel(true)
	tw.tween_property(_popup_root, "modulate:a", 0.0, popup_out_time)
	tw.tween_property(_popup_root, "scale", Vector2(0.92, 0.92), popup_out_time)
	tw.chain().tween_callback(_hide_popup)


## 誤答カットインの割れ。小さく揺すってから破片にする
func _break_popup() -> void:
	var tex := _popup_img.texture
	var rect := Rect2(_popup_root.position, _popup_root.size)
	var base := _popup_root.position
	var tw := _new_tween()
	_popup_tween = tw      # 引っ込めるときと同じ理由で、次のポップアップが止められるように
	for i in 4:
		var dx := 18.0 if i % 2 == 0 else -18.0
		tw.tween_property(_popup_root, "position", base + Vector2(dx, 0.0), 0.045)
	tw.tween_property(_popup_root, "position", base, 0.04)
	tw.tween_callback(func() -> void:
		_hide_popup()
		_play_popup_sfx(sfx_popup_miss)
		_spawn_shards(tex, rect))


## 破片。3x2 に切って外へ散らしながら落とす
func _spawn_shards(tex: Texture2D, rect: Rect2) -> void:
	if tex == null:
		return
	var src := tex.get_size()
	var piece := Vector2(rect.size.x / POPUP_SHARD_COLS, rect.size.y / POPUP_SHARD_ROWS)
	var src_piece := Vector2(src.x / POPUP_SHARD_COLS, src.y / POPUP_SHARD_ROWS)
	for r in POPUP_SHARD_ROWS:
		for c in POPUP_SHARD_COLS:
			var at := AtlasTexture.new()
			at.atlas = tex
			at.region = Rect2(Vector2(src_piece.x * c, src_piece.y * r), src_piece)

			var shard := TextureRect.new()
			shard.texture = at
			shard.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			shard.stretch_mode = TextureRect.STRETCH_SCALE
			shard.mouse_filter = Control.MOUSE_FILTER_IGNORE
			shard.size = piece
			shard.position = rect.position + Vector2(piece.x * c, piece.y * r)
			shard.pivot_offset = piece * 0.5
			add_child(shard)

			var away := (shard.position + shard.pivot_offset - rect.get_center()).normalized()
			var tw := _new_tween()
			tw.set_parallel(true)
			tw.tween_property(shard, "position",
				shard.position + away * 160.0 + Vector2(0.0, 220.0), popup_break_time)
			tw.tween_property(shard, "rotation_degrees", randf_range(-60.0, 60.0), popup_break_time)
			tw.tween_property(shard, "modulate:a", 0.0, popup_break_time)
			tw.chain().tween_callback(shard.queue_free)


func _play_popup_sfx(stream: AudioStream) -> void:
	if stream == null or _popup_sfx == null:
		return
	_popup_sfx.stream = stream
	_popup_sfx.play()


## 出ているポップアップを即座に片付ける。スキップや幕切れで呼ぶ
func _hide_popup() -> void:
	if _popup_tween and _popup_tween.is_valid():
		_popup_tween.kill()
	_popup_tween = null
	if _popup_root:
		_popup_root.visible = false
		_popup_img.texture = null


## pause 中でも進む Tween。_tween() と違い、繋いで組み立てられるよう空で返す
func _new_tween() -> Tween:
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_SINE)
	return tw


# ─────────────────────────────────────────────── 音
##
## BGM は Game と同じプレイヤーで鳴らす。イベントで流した曲がそのまま
## ステージへ続いたり、逆にイベントで止めたまま次へ渡したりできる。
## 共用しているので、音量を下げて止めたあとは必ず 0dB に戻すこと。
## 戻し忘れると、次にステージBGMが鳴るとき無音になる。


func _apply_audio(line: CutsceneLine) -> void:
	if line.sfx and _line_sfx:
		_line_sfx.stream = line.sfx
		_line_sfx.play()
	# 声は前のコマのものを止めてから。送ったのに前の声が続くと、
	# 本文と声が食い違って見える
	_stop_line_voice()
	# ボイスを「オフ」にしているときは、声を鳴らさず文字送りの音に戻す
	var settings := get_node_or_null(^"/root/Settings")
	var voice_off := settings != null and int(settings.get(&"voice_mode")) == 2
	_line_has_voice = line.voice != null and not voice_off
	# 前のコマの「しゃべっているふうの音」が尾を引いていれば切る。声と重なる
	if _line_has_voice and _voice_sfx and _voice_sfx.playing:
		_voice_sfx.stop()
	if _line_has_voice and _line_voice:
		_line_voice.stream = line.voice
		_line_voice.play()
	var fade: float = line.bgm_fade if line.bgm_fade > 0.0 else bgm_fade_time
	if line.bgm_stop:
		_stop_bgm(fade)
	elif line.bgm:
		_start_bgm(line.bgm, fade)


func _stop_line_voice() -> void:
	if _line_voice and _line_voice.playing:
		_line_voice.stop()


## Game から渡されていなければ自前で用意する
func _ensure_bgm_player() -> AudioStreamPlayer:
	if bgm_player == null:
		bgm_player = AudioStreamPlayer.new()
		bgm_player.name = "CutsceneBgm"
		bgm_player.bus = "BGM"
		bgm_player.process_mode = Node.PROCESS_MODE_ALWAYS
		add_child(bgm_player)
	return bgm_player


## BGM を流す。同じ曲が既に鳴っていれば鳴らし直さない
func _start_bgm(stream: AudioStream, fade: float) -> void:
	var p := _ensure_bgm_player()
	if p.stream == stream and p.playing:
		return
	_make_loop(stream)
	_kill_bgm_tween()
	if not p.playing or fade <= 0.0:
		p.stream = stream
		p.volume_db = bgm_min_db if fade > 0.0 else 0.0
		p.play()
		if fade > 0.0:
			_bgm_tween = _new_tween()
			_bgm_tween.tween_property(p, "volume_db", 0.0, fade)
		return
	# 別の曲が鳴っている。一度落としてから差し替える
	_bgm_tween = _new_tween()
	_bgm_tween.tween_property(p, "volume_db", bgm_min_db, fade * 0.5)
	_bgm_tween.tween_callback(func() -> void:
		p.stream = stream
		p.play())
	_bgm_tween.tween_property(p, "volume_db", 0.0, fade * 0.5)


## 曲が尻切れにならないよう、繰り返し鳴るようにする。
##
## イベントは読む速さ次第でいくらでも長くなるので、曲の長さでは足りない。
## 繰り返しは AudioStream 側の設定なので、鳴らす前に付けておけば
## この曲は以後ずっとループする。Game._play_track も同じことをしている
func _make_loop(stream: AudioStream) -> void:
	if stream is AudioStreamMP3:
		(stream as AudioStreamMP3).loop = true
	elif stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = true


## BGM を止める。音量は 0dB に戻してから抜ける
func _stop_bgm(fade: float) -> void:
	var p := _ensure_bgm_player()
	if not p.playing:
		return
	_kill_bgm_tween()
	if fade <= 0.0:
		p.stop()
		p.volume_db = 0.0
		return
	_bgm_tween = _new_tween()
	_bgm_tween.tween_property(p, "volume_db", bgm_min_db, fade)
	_bgm_tween.tween_callback(func() -> void:
		p.stop()
		p.volume_db = 0.0)


## イベントを始める前に、鳴っているステージBGMを落とす。Game から呼ぶ。
##
## この先の音量はイベントが見るので、フェードもこちらで持つ。
## 1コマ目で曲を指定しているイベントなら、このフェードは _start_bgm に
## 打ち消されてクロスフェードになる。曲を指定していないイベントでだけ
## 実際に消える（そのときステージBGMがイベントの下に残るのを防ぐのが狙い）
func fade_out_bgm(fade := -1.0) -> void:
	_stop_bgm(fade if fade >= 0.0 else bgm_fade_time)


## 動いているフェードを捨てて、音量を 0dB に戻す。
##
## Game がステージBGMを鳴らす前に呼ぶ。呼ばないと、イベントの
## 止めかけのフェードが後から効いて、鳴らし始めたステージBGMを
## 絞って止めてしまう（プレイヤーを共用しているため）
func release_bgm() -> void:
	_kill_bgm_tween()
	if bgm_player != null and is_instance_valid(bgm_player):
		bgm_player.volume_db = 0.0


func _kill_bgm_tween() -> void:
	if _bgm_tween and _bgm_tween.is_valid():
		_bgm_tween.kill()
	_bgm_tween = null


# ─────────────────────────────── 幕（暗転・明転・フラッシュ）


## そのコマの幕の指定を実行する。本文の前後で2回呼ばれ、
## その回に出すものだけを処理する。
##
##   本文の前 … 幕を上げる (FROM_*) とフラッシュ。
##              幕が上がりきってから本文が出る
##   本文の後 … 幕を下ろす (TO_*)。
##              先に下ろすと、そのコマの本文が幕の裏で進んでしまう
##
## 上げ下げは待つ。フラッシュは待たないので本文と同時に光る
func _run_fade(line: CutsceneLine, phase_before: bool) -> void:
	if _veil == null or line.fade == CutsceneLine.Fade.NONE:
		return
	if _closes_veil(line.fade) == phase_before:
		return
	var sec := maxf(line.fade_sec if line.fade_sec > 0.0 else veil_time, 0.05)
	var color := _veil_color(line.fade)
	match line.fade:
		CutsceneLine.Fade.TO_BLACK, CutsceneLine.Fade.TO_WHITE:
			# 今の濃さから塗りつぶしへ。色だけ差し替えて濃さは引き継ぐ
			_set_veil(color, _veil.color.a)
			_start_veil(1.0, sec)
			await _wait(sec)
		CutsceneLine.Fade.FROM_BLACK, CutsceneLine.Fade.FROM_WHITE:
			# 塗りつぶしから戻す。前のコマで幕を下ろしていなくても
			# 同じ見え方になるよう、いったん塗りつぶしてから開ける
			_set_veil(color, 1.0)
			_start_veil(0.0, sec)
			await _wait(sec)
		CutsceneLine.Fade.FLASH_BLACK, CutsceneLine.Fade.FLASH_WHITE:
			_flash_veil(color, sec)


## 幕の濃さを sec かけて to にする
func _start_veil(to: float, sec: float) -> void:
	if _veil == null:
		return
	_kill_veil_tween()
	_veil_tween = _tween(_veil, "color:a", to, sec)


## ぱっと光ってすぐ戻す。立ち上がりを短くしないと光った感じにならない
func _flash_veil(color: Color, sec: float) -> void:
	if _veil == null:
		return
	_kill_veil_tween()
	_set_veil(color, 0.0)
	_veil_tween = create_tween()
	_veil_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_veil_tween.tween_property(_veil, "color:a", 1.0, sec * 0.12)
	_veil_tween.tween_property(_veil, "color:a", 0.0, sec * 0.88)


func _set_veil(color: Color, alpha: float) -> void:
	if _veil:
		_veil.color = Color(color, alpha)


func _veil_color(kind: int) -> Color:
	var white := kind == CutsceneLine.Fade.TO_WHITE \
		or kind == CutsceneLine.Fade.FROM_WHITE \
		or kind == CutsceneLine.Fade.FLASH_WHITE
	return Color(1.0, 1.0, 1.0) if white else Color(0.0, 0.0, 0.0)


## 幕を下ろす指定か（本文のあとに出すもの）
func _closes_veil(kind: int) -> bool:
	return kind == CutsceneLine.Fade.TO_BLACK \
		or kind == CutsceneLine.Fade.TO_WHITE


## そのコマが終わったときの幕の濃さ。積み直しで使う
func _veil_end_alpha(kind: int) -> float:
	var down := kind == CutsceneLine.Fade.TO_BLACK \
		or kind == CutsceneLine.Fade.TO_WHITE
	return 1.0 if down else 0.0


func _kill_veil_tween() -> void:
	if _veil_tween and _veil_tween.is_valid():
		_veil_tween.kill()
	_veil_tween = null


## 幕を fade_time かけて外す。既に外れていれば何もしない
func _fade_out_veil() -> void:
	if _veil == null:
		return
	_kill_veil_tween()
	if _veil.color.a <= 0.001:
		return
	_veil_tween = _tween(_veil, "color:a", 0.0, fade_time)


## 幕を即座に外す。イベントの外へ持ち越さない
func _clear_veil() -> void:
	_kill_veil_tween()
	_set_veil(Color(0.0, 0.0, 0.0), 0.0)


# ─────────────────────────────── カメラ揺れ


## 画面を揺らす。strength は振れ幅 (px)、time は収まるまでの秒数 (0 で既定)。
## CanvasLayer の offset を動かすので、暗幕・背景・立ち絵・ウインドウが
## まとめて揺れる。端に隙間が出ないよう、暗幕と背景は画面より大きく作ってある
func _shake(strength: float, time: float) -> void:
	if strength <= 0.0:
		return
	# 走っている揺れは止めてから始める。重ねると振れ幅が足し合わさって暴れる
	_kill_shake()
	# 位相をコマごとにずらす。同じ強さが続いても同じ揺れ方にならないように
	_shake_phase = randf() * TAU
	_shake_tween = create_tween()
	_shake_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_shake_tween.tween_method(
		_apply_shake.bind(strength), 1.0, 0.0,
		maxf(time if time > 0.0 else shake_time, 0.05))
	# 揺れている間だけ背景を広げる。広げないと端に暗幕が覗く。
	# 縦の振れは横の 0.7 倍なので、横基準で 1.3 倍見ておけば両方足りる
	_layout_bg(strength * 1.3)
	_shake_tween.finished.connect(func() -> void:
		offset = Vector2.ZERO
		_layout_bg(0.0))


## 揺れの1フレームぶん。decay は 1 から 0 へ落ちてくる
func _apply_shake(decay: float, strength: float) -> void:
	var t := Time.get_ticks_msec() * 0.001 * shake_speed + _shake_phase
	# 終わり際をすっと収めたいので、減衰は二乗で効かせる
	var amp := strength * decay * decay
	# 正弦ひとつだと往復運動に見えるので、比の合わないものを混ぜて崩す
	var x := sin(t) * 0.7 + sin(t * 2.7 + 1.3) * 0.3
	var y := cos(t * 1.37) * 0.7 + cos(t * 3.1 + 0.7) * 0.3
	# 縦を控えめにすると、地面から突き上げるより「殴られた」に近くなる
	offset = Vector2(x * amp, y * amp * 0.7)


func _kill_shake() -> void:
	if _shake_tween and _shake_tween.is_valid():
		_shake_tween.kill()
	_shake_tween = null


## 揺れを止めて位置を戻す
func _stop_shake() -> void:
	_kill_shake()
	offset = Vector2.ZERO
	_layout_bg(0.0)


# ─────────────────────────────── 背景のズーム


## 背景の絵を line.bg_zoom 倍までズームする（ドアへ近づくカメラ）。
##
## 倍率は「一定の速さで近づいたときの見え方」で増やす（1 / 残りの距離）。
## はじめはほとんど動かず、近づくほどぐんぐん大きくなるので、歩いて寄っていくように見える。
## bg_zoom_to_black なら終わり際に背景を真っ黒へ落とす（くぐった先の暗闇）。
## 暗さは背景シェーダーの bright で付ける（このシェーダーは modulate の色を掛けないため）
func _start_bg_zoom(line: CutsceneLine) -> void:
	if _bg == null:
		return
	if _bg_zoom_tween and _bg_zoom_tween.is_valid():
		_bg_zoom_tween.kill()
	var center := line.bg_zoom_center.clamp(Vector2.ZERO, Vector2.ONE)
	# 中心は今の大きさの絵の上で決める（揺れの間は背景を少し広げている）
	_bg.pivot_offset = _bg.size * center
	var from := maxf(_bg.scale.x, 0.01)
	var to := maxf(line.bg_zoom, 0.01)
	var to_black := line.bg_zoom_to_black
	if _stacking or line.bg_zoom_time <= 0.0:
		_apply_bg_zoom(1.0, from, to, to_black)
		return
	_bg_zoom_tween = create_tween()
	_bg_zoom_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_bg_zoom_tween.tween_method(
		func(t: float) -> void: _apply_bg_zoom(t, from, to, to_black),
		0.0, 1.0, line.bg_zoom_time)


func _apply_bg_zoom(t: float, from: float, to: float, to_black: bool) -> void:
	# 距離 1 から 1/(to/from) まで一定の速さで近づく。見かけの大きさは距離に反比例する
	var near := from / to
	var dist := lerpf(1.0, near, t)
	_bg.scale = Vector2.ONE * (from / maxf(dist, 0.0001))
	if to_black:
		_set_bg_bright(1.0 - smoothstep(0.6, 1.0, t))


## ズームと暗さを元に戻す
func _reset_bg_zoom() -> void:
	if _bg_zoom_tween and _bg_zoom_tween.is_valid():
		_bg_zoom_tween.kill()
	if _bg:
		_bg.scale = Vector2.ONE
	_set_bg_bright(1.0)


## 背景の明るさ。シェーダーが読めなかったときは self_modulate で代わりに暗くする
func _set_bg_bright(v: float) -> void:
	if _bg_mat:
		_bg_mat.set_shader_parameter(&"bright", v)
	elif _bg:
		_bg.self_modulate = Color(v, v, v)


# ─────────────────────────────── スポットライト


## 背景の上・立ち絵の下に、画面ぴったりの板を置く。光は足し算で重なるので、
## 背景が黒いときだけ光の筋が見える（明るい背景の上では効かせない。_update_spotlight 参照）
func _build_spotlight() -> void:
	var sh := load("res://resources/shader/event_spotlight.gdshader") as Shader
	if sh == null:
		return
	_spot_mat = ShaderMaterial.new()
	_spot_mat.shader = sh
	_spot = ColorRect.new()
	_spot.name = "Spotlight"
	_spot.color = Color.WHITE
	_spot.set_anchors_preset(Control.PRESET_FULL_RECT)
	_spot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_spot.material = _spot_mat
	_spot.visible = false
	add_child(_spot)


## 光の強さと位置を毎フレーム決める。
## 強さ = 背景の黒さ × 立ち絵の濃さ × 喋っているか。どれも Tween で動く値なので、
## 背景の差し替え・立ち絵の出入り・話者の切り替えに合わせて光も勝手にフェードする
func _update_spotlight() -> void:
	if _spot == null:
		return
	var black := _black_amount() if spotlight and visible else 0.0
	var a := _spot_for(_left, true, black)
	var b := _spot_for(_right, false, black)
	_spot.visible = a.z > 0.001 or b.z > 0.001
	if not _spot.visible:
		return
	_spot_mat.set_shader_parameter(&"screen_size", _screen())
	_spot_mat.set_shader_parameter(&"spot_a", a)
	_spot_mat.set_shader_parameter(&"spot_b", b)
	_spot_mat.set_shader_parameter(&"darken", spotlight_darken * maxf(a.z, b.z) * black)


## 背景がどれだけ黒いか（0〜1）。暗幕だけ、または暗い絵が出ていれば黒。
## 明るい絵が出ていればその濃さのぶんだけ黒くない
func _black_amount() -> float:
	var cover := _backdrop.color.a if _backdrop else 0.0
	var bg_a := _bg.modulate.a if _bg and _bg.texture else 0.0
	if bg_a <= 0.0:
		return cover
	if _is_dark(_bg.texture):
		return maxf(cover, bg_a)
	return cover * (1.0 - bg_a)


func _is_dark(tex: Texture2D) -> bool:
	if _dark_bg.has(tex):
		return _dark_bg[tex]
	var dark := false
	var img := tex.get_image()
	if img:
		if img.is_compressed():
			img = img.duplicate()
			img.decompress()
		# 大きい絵でも一瞬で測れるよう縮めてから一番明るい点を探す
		if img.get_width() > 64:
			img.resize(64, maxi(1, 64 * img.get_height() / img.get_width()), Image.INTERPOLATE_BILINEAR)
		var brightest := 0.0
		for y in img.get_height():
			for x in img.get_width():
				brightest = maxf(brightest, img.get_pixel(x, y).get_luminance())
		dark = brightest <= spotlight_dark_threshold
	_dark_bg[tex] = dark
	return dark


## 片側の光 (中心の x, 床の y, 強さ, 光源の y)。
## 位置は立ち絵の立ち位置で決め、立ち絵が動いても光は動かさない
## （退場で左右へはけるとき、光の中から歩いて出ていくように見せる）
func _spot_for(rect: TextureRect, is_left: bool, black: float) -> Vector4:
	if rect == null or rect.texture == null or black <= 0.0:
		return Vector4.ZERO
	var v := inverse_lerp(dim_amount, 1.0, rect.modulate.v) if dim_amount < 1.0 else 1.0
	var amount := black * rect.modulate.a * lerpf(spotlight_dim, 1.0, clampf(v, 0.0, 1.0))
	var ts := rect.texture.get_size()
	var center := rect.size.x * 0.5
	if ts.x > 0.0:
		center = _used_rect(rect.texture).get_center().x * rect.size.x / ts.x
	var x := _portrait_x(rect, is_left) + center
	var screen := _screen()
	var floor_y := screen.y - window_height - window_margin * 1.5 + _portrait_offset(is_left).y
	return Vector4(x, floor_y, amount, spotlight_top)


# ─────────────────────────────── 背景を隠す効果


## 背景にシェーダーを噛ませる。読めなければ何もしない（効果なしで動く）
func _setup_bg_material() -> void:
	var sh := bg_hide_shader
	if sh == null:
		sh = load(BG_HIDE_SHADER) as Shader
	if sh == null:
		push_warning("Cutscene: 背景シェーダーが読めません: %s" % BG_HIDE_SHADER)
		return
	_bg_mat = ShaderMaterial.new()
	_bg_mat.shader = sh
	_bg_mat.set_shader_parameter("hide", 0.0)
	_bg_mat.set_shader_parameter("mosaic_cells", bg_mosaic_cells)
	_bg_mat.set_shader_parameter("drift_speed", bg_drift_speed)
	_bg_mat.set_shader_parameter("grid_drift", bg_grid_drift)
	_bg_mat.set_shader_parameter("cell_pulse", bg_cell_pulse)
	_bg_mat.set_shader_parameter("pattern", clampi(bg_pattern, 0, 2))
	_bg_mat.set_shader_parameter("scale_amount", bg_scale_amount)
	_bg_mat.set_shader_parameter("radial_flow", bg_radial_flow)
	# 放射の輪を楕円にしないために、画面の縦横比をシェーダーへ渡す
	var screen := _screen()
	_bg_mat.set_shader_parameter("aspect", screen.x / maxf(screen.y, 1.0))
	_bg.material = _bg_mat


## 隠し具合を変える。他の切り替えと同じ尺でなじませる
func _fade_bg_hide(to: float) -> void:
	if _bg_mat == null:
		return
	_kill_bg_hide_tween()
	_bg_hide_tween = _tween(_bg_mat, "shader_parameter/hide", clampf(to, 0.0, 1.0), fade_time)


## 目の動かし方を切り替える。値はシェーダーの pattern と同じ（0/1/2）。
## 見た目が飛ぶのを避けたいので、隠し具合が 0 のコマで切り替えるとよい
func _set_bg_pattern(value: int) -> void:
	if _bg_mat == null:
		return
	_bg_mat.set_shader_parameter("pattern", clampi(value, 0, 2))


func _kill_bg_hide_tween() -> void:
	if _bg_hide_tween and _bg_hide_tween.is_valid():
		_bg_hide_tween.kill()
	_bg_hide_tween = null
