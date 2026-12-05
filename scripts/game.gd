class_name Game
extends Node2D
##
## ステージの読み込みと進行を受け持つ。
##
## 設計方針:
##   - プレイヤー・カメラ・チューナーはここに常駐させ、ステージ側は地形とゴールだけ持つ。
##     ステージを差し替えてもプレイヤーの設定は保たれる
##   - クリア演出はここが出す。Goal 側の組み込みオーバーレイは切って reached だけ使う
##
## 操作:
##   F2 … ステージセレクト（デバッグ）の表示切替
##   F3 … 現在のステージを即クリア（デバッグ）
##   F4 … レベルデザイン用の方眼の表示切替
##   F6 … イベントセレクト（デバッグ）の表示切替。OP/ED・各面の前後の会話を単体で再生
##   F9 … 会話中に台本の〔演出：…〕を出す（Cutscene 側）
##   R  … 現在のステージをやり直し
##   数字 1〜9 / 0 … ステージへ直接ジャンプ
##

## 地形が camera_bounds からこれだけはみ出すまでは警告しない (px)。
## 端の数十pxは実際には行けない場所なので、いちいち出すと本当の
## 作り忘れが埋もれる
const BOUNDS_SLACK := 64.0

## ポーズメニューから戻る先
const TITLE_SCENE := "res://scenes/Title.tscn"
## ステージ名などの見出しのフォント（Noto Sans JP Black）
const HEADING_FONT := preload("res://resources/font/font_heading.tres")

## 記憶コレクションに並べる既定の絵。ゴールに置いてあるものと同じ画像を使う。
##
## ステージ1〜9は foods.png の3x3スプライトシートから1コマずつ取る。
## コマ番号は各ステージの Goal/Sprite の frame と同じ並びなので、
## ゴールの絵を差し替えたらこちらも一緒に見直すこと。
## ステージ10だけ別の画像（カニエナガ）。
##
## resources/texture/foods/ の個別PNGは .gdignore で除外されていて
## 読めないので使わない
const MEMORY_SHEET := "res://resources/texture/foods.png"
const MEMORY_SHEET_COLS := 3
const MEMORY_SHEET_ROWS := 3
const MEMORY_LAST_ITEM := "res://resources/texture/clear_item.png"

signal stage_loaded(index: int, stage: Stage)
signal all_cleared()
## 場外へ落ちて開始位置へ戻された。引数は落ちた地点
signal player_fell(from_position: Vector2)
## 新しい復帰地点に着いた。index は stage の recovery points の番号
signal checkpoint_reached(index: int)

# ─────────────────────────────── 設定
## 進行順に並べたステージシーン
@export var stages: Array[PackedScene] = []
## 最初に読み込むステージ番号 (0 始まり)
@export var start_index := 0
## ゴール到達からイベント開始までの最低待ち時間 (秒)。
## この間はクリア表示が出たままになる
@export_range(0.0, 15.0, 0.1) var next_stage_delay := 4.0
## 上の時間を過ぎてもクリアSEが鳴っていれば、鳴り終わるまで待つ上限 (秒)。
## mp3 はエンコード時に尺が伸びることがあるので秒数を決め打ちにせず実測で待つ。
## 長いファイルに差し替わっても止まらないよう上限を設けている
@export_range(0.0, 30.0, 0.5) var goal_sfx_max_wait := 8.0

@export_group("Event")
## 最初のステージに入る前に再生するイベント（OP）
@export var opening: CutsceneData
## 全ステージクリア後に再生するイベント（ED）
@export var ending: CutsceneData
## ED のあとに出すスタッフクレジット。null なら出さない
@export var credits: CreditsData
## ステージセレクトで飛んだときも intro を再生するか
@export var play_intro_on_select := false

## 記憶コレクションに並べる「10個の大好物」。ステージ1〜10の順。
## 空のままならゴールと同じ絵（foods.png のコマと goal.png）を読む
@export var memory_items: Array[Texture2D] = []

@export_group("Tutorial")
## タイトルの TUTORIAL から始めたときに、本編の前に遊ぶ面。
##
## stages には入れない。入れるとステージ番号が1つずつずれ、ランキングの
## リーダーボード名（stage01〜stage10）・記憶コレクションの10個・セーブの
## stage_index が全部連動して狂うため。番号を持たない別枠として扱う。
##
## クリアすると OP を挟んで本編のステージ1へ進む。
## タイムと落下回数は出すだけで、ランキングには送らない
@export var tutorial: PackedScene
## チュートリアル面で鳴らす曲。未設定なら無音で始まる
@export var tutorial_bgm: AudioStream
## チュートリアルを終えたときに鳴らすファンファーレ。黒い画面のあいだに鳴る。
## 05 ファンファーレの頭 6 秒を切り出したもの
@export var tutorial_fanfare: AudioStream = preload("res://resources/sound/bgm/tutorial_fanfare.ogg")
## チュートリアルの終わりに黒い画面を出しておく最短の時間（秒）。
## ファンファーレと「はい、ここまでが練習でした」が鳴り終わるまでは、これより長くても待つ
@export_range(0.0, 15.0, 0.5) var tutorial_end_hold := 4.0
## ファンファーレが鳴り始めてから「はい、ここまでが練習でした」を出すまでの間（秒）
@export_range(0.0, 3.0, 0.1) var tutorial_end_voice_delay := 1.0

@export_group("Glare")
## 画面のグレア（光のにじみ）。1.0 を超える明るさの所だけが光ってにじむ。
## 次のものがシェーダー（または描画色）の emission で 1.0 を超える色を出しているので、
## そこだけが光る。ほかの絵は 1.0 以下なのでボケない。
##   - 熱い板 lava_block、ゴールの白い縁 goal_silhouette
##   - 練習場の板 neon_block / ice_block（縁と割れ目）、背景 matrix_rain（降る列の先頭）
##   - 練習場の合格アイテム tutorial_item.gd（いちばん強く光る）
## 1.0 を超える色を描けるよう、project.godot で rendering/viewport/hdr_2d を入れてある
@export var glare_enabled := true
## この明るさを超えた所だけをにじませる。1.0 より下げると、空や白い絵までにじんでボケる
@export_range(0.5, 4.0, 0.05) var glare_threshold := 1.0
## にじみの強さ
@export_range(0.0, 4.0, 0.05) var glare_intensity := 0.9
## にじみの広がり。大きいほど遠くまで光が届く（細かいにじみ〜大きなにじみの重み）
@export var glare_levels := PackedFloat32Array([0.0, 0.6, 1.0, 0.5, 0.15, 0.0, 0.0])

@export_group("BGM")
## ステージBGM。stages と同じ順番・同じ長さで、各ステージに鳴らす曲を直接指定する
@export var stage_bgm: Array[AudioStream] = []

@export_group("Test play")
## テストプレイ用。有効な間は test_play_stage_count 番目のステージをクリアすると
## 感謝メッセージを出して最初のステージへ戻る。本編を最後まで通せるよう既定は false。
## 途中経過だけのテスト版を配る用途で true に戻す
@export var test_play_mode := false
## テストプレイの区切りとするステージ番号 (1 始まり)
@export_range(1, 10, 1) var test_play_stage_count := 5
## 会話デモ（オープニング・ステージ前後・エンディング）を全て飛ばし、
## ステージだけを通しで遊ぶ。レベルデザインの確認用。
## 書き出しプリセットのカスタム機能に "testplay" が付いていると自動で有効になる。
## Settings.test_mode と違いスコアは通常どおり送信する
@export var skip_cutscenes := false
## デバッグ操作（F2 ステージ選択 / F3 即クリア / F4 方眼 / 数字でステージ移動）を
## 受け付けるか。配布版では切る。押されるとランキングに出鱈目な記録が載るため。
## skip_cutscenes と同じく "testplay" 付きの書き出しでは自動で false になる
## リリースのテンプレートで書き出した配布版でも、ここに関係なく必ず false になる
@export var debug_shortcuts := true
## 会話デモ中に、台本の〔演出：…〕を画面の上に出す。まだ実装していない演出の
## 確認用。再生中に F9 でも切り替えられるので、これは最初から出したいときだけ
@export var show_cutscene_notes := false

@export_group("Stage title")
## ステージ開始時に出す見出しの表示秒数。0 で出さない
@export_range(0.0, 5.0, 0.1) var stage_title_duration := 1.0

@export_group("Fall")
## ステージ範囲の下端からこの距離だけ下へ出たら落下死とみなす (px)。
## 仕様書にある「連続下降距離」での判定は使わない。現在の重力(450)だと
## 強いバウンドで 1600px 以上上がるため、普通に跳んだだけで落下扱いになる
@export_range(0.0, 2000.0, 10.0) var fall_margin := 400.0
## 復帰地点に到達したとみなす距離 (px)
@export_range(50.0, 800.0, 10.0) var checkpoint_radius := 132.0
## 落下から復帰までの演出時間 (秒)。これが実質的なペナルティになる
@export_range(0.0, 2.0, 0.05) var respawn_time := 0.5
## 溶岩（Hazard.burns）で燃えたとき、暗転する前に炎を見せておく時間 (秒)。
## このあいだはツリーを止めて、炎と音だけを動かす
@export_range(0.0, 2.0, 0.05) var burn_hold_time := 0.6
## 燃えたときの炎の大きさ。0.8 より小さくすると炎が描かれなくなる（0.5・0.6 で消えた）。
## もっと小さくしたいときは、ここではなく burn.efkefc の取り込み設定の scale を下げる
## （インポートタブ。100 → 50 で半分にした。こちらなら小さくしても描かれる）
@export_range(0.8, 20.0, 0.01) var burn_effect_scale := 0.8
## 炎を出す位置。プレイヤーの中心からずらす量 (px)。
## 中心のままだと炎の根元が溶岩より上に浮くので、足元（体の高さ 56 の半分）まで下げている
@export var burn_effect_offset := Vector2(0.0, 28.0)
## 燃えたときにプレイヤーを染める色。黒焦げにする
@export var burn_player_color := Color(0.06, 0.05, 0.05, 1.0)
## プレイヤーが燃えた色に変わるまでの時間 (秒)
@export_range(0.0, 1.0, 0.05) var burn_darken_time := 0.2

@export_group("Nodes")
@export var player: PogoPlayer
@export var stage_host: Node2D
## 場外落下時に鳴らす SE
@export var sfx_fall: AudioStreamPlayer
## ゴール到達時に鳴らす SE
@export var sfx_goal: AudioStreamPlayer
## 溶岩で燃えたときに鳴らす SE。鳴らしたときは sfx_fall は鳴らさない
@export var sfx_burn: AudioStreamPlayer
## イベント再生用。未設定なら実行時に作る
@export var cutscene: Cutscene
## 記憶コレクション画面。未割り当てなら実行時に作る
@export var memory: MemoryCollection
## ステージBGM再生用。未設定なら実行時に作る
@export var bgm_player: AudioStreamPlayer

# ─────────────────────────────── 内部状態
var _index := -1
var _stage: Stage
var _clear_overlay: CanvasLayer
var _pause_overlay: CanvasLayer
## ポーズメニューの一行メッセージ。セーブした結果を出す
var _pause_note: Label
## ポーズ画面の、G（ギブアップ）の案内
var _giveup_hint: Label
var _select: PanelContainer
## スタッフクレジットの画面。初めて出すときに作る
var _credits_ui: Credits
## イベントセレクト（F6）。最初に開いたときに組み立てる
var _event_panel: PanelContainer
var _event_progress: Label
## 確認用に集めたイベント。[{"key": 表示名, "data": CutsceneData}]
var _events: Array[Dictionary] = []
## 全イベントの通し再生中。ESC で降ろす
var _playing_all := false
var _advancing := false
## 全面クリアして、ALL CLEAR の画面で止まっている。
## この間だけは _advancing が立っていてもポーズを開けるようにする
## （タイトルへ戻る道を残すため）
var _all_cleared := false
## チュートリアル面を遊んでいる最中。このときは _index が -1 になる。
## スコア送信・セーブ・記憶コレクションを全て止めるための目印
var _in_tutorial := false:
	set(value):
		_in_tutorial = value
		Voice.cyber = value      # チュートリアル中の声は機械越しの声にする
		_apply_grid()
## 方眼（DesignGrid）を出すかどうか。チュートリアルは練習場の雰囲気を出すために
## 既定で出す（背景に半ば埋もれて、1000px ごとの太線がうっすら見える程度）。
## 本編では出さない。F4 は今いる側（チュートリアル / 本編）の設定だけを切り替える
var _grid_in_tutorial := true
var _grid_in_stage := false
## チュートリアルを終えて、黒い画面でファンファーレを鳴らしている最中。入力を受け付けない
var _tutorial_ending := false
## チュートリアル面で今どの区画(TutorialSection)を遊んでいるか。0 始まり
var _tutorial_index := 0
## チュートリアルの操作説明とメッセージボックス。チュートリアルに入ってから作る
var _tutorial_ui: TutorialUI
## 今出している操作説明。場所で切り替わるので、変わったときだけ差し替える
var _hint_text := ""
var _respawning := false
## 読み込みの世代。演出の待機中に別のステージへ切り替えられたら、
## 古い側の続きを止めるために使う
var _load_gen := 0
## 復帰地点。到達した中で最も進んだものの番号（-1 なら Spawn）。
## 難易度に関係なく、通った点はすべて数える。戻り先はこの番号から手前へ、
## 今の難易度で使える点を探して決める（_respawn_index）。
## こうしておくと、途中で難易度を変えても通った所がそのまま生きる
var _checkpoint := -1
var _points: Array[Marker2D] = []
## このステージで使っている難易度（Settings.Difficulty）。ポーズ画面で変えられる。
## 別のステージを読み込むと Settings.difficulty に戻る（_swap_stage）
var _stage_difficulty: int = Settings.Difficulty.NORMAL
## _stage_difficulty がどのステージのものか。R のやり直しでは同じ番号なので戻さない
var _difficulty_stage_index := -2
## この回で一度でも使った一番やさしい難易度。ランキングに添える
var _stage_easiest: int = Settings.Difficulty.NORMAL
## 通しで遊んだ中の一番やさしい難易度。合計のランキングに添える。
## 続きから遊ぶときはセーブから戻す
var _run_easiest: int = Settings.Difficulty.HARD
## このステージで G（ギブアップ）を使った回数。ステージを読み込むたびに 0 に戻す
var _giveup_used := 0
## 同じ復帰地点（-1 は開始位置）へ続けて戻った回数。別の点へ戻ると 1 から数え直す
var _same_point_index := -2
var _same_point_count := 0
## このステージでカニエナガの助言を出したか。出すのはステージごとに1回
var _help_advice_shown := false
## スコア用の記録
var _fall_count := 0
var _total_falls := 0
## 全ステージ合計のクリアタイム（オンラインランキングの total 用）
var _total_clear_time := 0.0
## F3の強制クリアを使ったか。使った回のスコアはオンラインへ送らない。
## _stage 用（そのステージ）と _run 用（以降の合計）で分ける
var _debug_cleared := false
var _debug_run := false

## リプレイ記録（そのステージの1位を更新した時だけスコアに添えて送信する。
## 何フレームに1回記録するか。小さいほど滑らかだが容量が増える）
const REPLAY_SAMPLE_STRIDE := 3
var _replay_x: PackedFloat32Array = PackedFloat32Array()
var _replay_y: PackedFloat32Array = PackedFloat32Array()
var _replay_tilt: PackedFloat32Array = PackedFloat32Array()
var _replay_frame_count := 0


# ═══════════════════════════════ ライフサイクル

## BGが万一見切れても黒いvoidではなく空の水色が見えるようにする。
## プロジェクト設定で変えるとエディタの2Dビューにも影響するため、
## 実行時にここだけで書き換える
const PLAY_CLEAR_COLOR := Color(0.172549, 0.588235, 0.768627, 1.0)


func _ready() -> void:
	RenderingServer.set_default_clear_color(PLAY_CLEAR_COLOR)
	# ノード型の @export は _ready の時点ではまだ解決されていないことがあるため、
	# 名前で引き直す。インスペクタで別のノードを差した場合はそちらが優先される
	if player == null:
		player = get_tree().get_first_node_in_group(&"player") as PogoPlayer
	if stage_host == null:
		stage_host = get_node_or_null(^"StageHost") as Node2D
	if sfx_fall == null:
		sfx_fall = get_node_or_null(^"SfxFall") as AudioStreamPlayer
	if sfx_goal == null:
		sfx_goal = get_node_or_null(^"SfxGoal") as AudioStreamPlayer
	if sfx_burn == null:
		sfx_burn = get_node_or_null(^"SfxBurn") as AudioStreamPlayer
	_resolve_burn_effect()
	if cutscene == null:
		cutscene = get_node_or_null(^"Cutscene") as Cutscene
	if cutscene == null:
		cutscene = Cutscene.new()
		cutscene.name = "Cutscene"
		add_child(cutscene)
	# 配布版（リリースのテンプレートで書き出したもの）では、デバッグ操作と演出メモを
	# Main.tscn の設定に関係なくふさぐ。戻し忘れても、ランキングに出鱈目な記録が載らないように。
	# エディタと、デバッグ付きで書き出したものでは今までどおり使える
	if not OS.is_debug_build():
		debug_shortcuts = false
		show_cutscene_notes = false
	if show_cutscene_notes:
		cutscene.show_notes = true
	if memory == null:
		memory = get_node_or_null(^"MemoryCollection") as MemoryCollection
	if memory == null:
		memory = MemoryCollection.new()
		memory.name = "MemoryCollection"
		add_child(memory)
	if memory.items.is_empty():
		memory.items = _resolve_memory_items()
	_setup_glare()
	_setup_screen_filter()
	# プレイ中のボイス。どこからでも Voice.say(&"場面") で鳴らせるようにここで1つ置く
	if get_node_or_null(^"Voice") == null:
		var voice := Voice.new()
		voice.name = "Voice"
		add_child(voice)
	if bgm_player == null:
		bgm_player = get_node_or_null(^"BgmPlayer") as AudioStreamPlayer
	if bgm_player == null:
		bgm_player = AudioStreamPlayer.new()
		bgm_player.name = "BgmPlayer"
		bgm_player.bus = "BGM"
		add_child(bgm_player)
	# 落下復帰中は get_tree().paused = true になるが、BGMは止めたくないので
	# ポーズの影響を受けないようにする
	bgm_player.process_mode = Node.PROCESS_MODE_ALWAYS
	# イベント中のBGMも同じプレイヤーで鳴らす。イベントで流した曲を
	# そのままステージへ続けたり、止めたまま次へ渡したりするため
	cutscene.bgm_player = bgm_player
	if stages.is_empty():
		push_warning("Game: stages が空です")
		return
	_build_select_ui()
	# テストモードではタイトルとデモ(オープニング・ステージ冒頭イベント)を
	# 飛ばして、いきなりステージだけをプレイできるようにする
	# Web(itch.io)版は通しプレイだけを解放するので、書き出し時のカスタム機能で切り替える
	if OS.has_feature("testplay"):
		skip_cutscenes = true
		debug_shortcuts = false
	var resumed := _apply_save()
	var skip_demo := Settings.test_mode or skip_cutscenes
	# タイトルの TUTORIAL から入ったとき。OP はチュートリアルをクリアしてから出す。
	# skip_cutscenes でも飛ばさない。チュートリアルは会話デモではなく面そのもので、
	# 押した本人が遊ぶつもりで選んでいるため
	var want_tutorial := SaveGame.tutorial_requested and not resumed
	SaveGame.tutorial_requested = false     # 一度きりの合図
	if want_tutorial:
		load_tutorial()
		return
	# 続きから始めるときは OP を出さない。もう見ているため
	if opening and not skip_demo and not resumed:
		_stop_stage_bgm()
		await cutscene.play(opening)
	load_stage(start_index, not skip_demo)


## タイトルの CONTINUE から入っていれば、セーブの続きを組み立てる。
## 続きから始めるなら true。NEW GAME やタイトルを経由しない起動では何もしない
func _apply_save() -> bool:
	if not SaveGame.continue_requested:
		return false
	# 一度きりの合図。タイトルへ戻ったらもう一度選んでもらう
	SaveGame.continue_requested = false
	if not SaveGame.has_save() or stages.is_empty():
		return false
	start_index = clampi(SaveGame.stage_index, 0, stages.size() - 1)
	_total_clear_time = SaveGame.total_clear_time
	_total_falls = SaveGame.total_falls
	_run_easiest = SaveGame.easiest_difficulty
	if memory:
		memory.restore(SaveGame.memory_indices)
	print("[Game] 続きから開始: ステージ %d" % (start_index + 1))
	return true


## 今の進行を書く。next_stage は次に始めるステージ番号。書けたら true。
## 試し遊びの結果で続きを上書きしないよう、テスト用の設定では書かない
func _write_save(next_stage: int) -> bool:
	if Settings.test_mode or test_play_mode:
		return false
	# チュートリアルは本編の進行ではない。ここで書くと「ステージ0から再開」と
	# いう存在しない進行になるので何もしない
	if _in_tutorial:
		return false
	var acquired := memory.acquired_indices() if memory else PackedInt32Array()
	SaveGame.write(next_stage, _total_clear_time, _total_falls, acquired, _run_easiest)
	return true


func _physics_process(_delta: float) -> void:
	_update_checkpoint()
	_check_fall()
	_update_tutorial_hint()
	_record_replay_frame()


func _reset_replay() -> void:
	_replay_x.clear()
	_replay_y.clear()
	_replay_tilt.clear()
	_replay_frame_count = 0


## プレイヤーの座標・傾きをステージ開始からゴールまで記録する。
## 巻き戻し(復帰地点への瞬間移動)もそのまま座標として残るので、
## 再生側は素直になぞるだけで実際の動きを再現できる
func _record_replay_frame() -> void:
	if player == null or _stage == null:
		return
	_replay_frame_count += 1
	if _replay_frame_count % REPLAY_SAMPLE_STRIDE != 0:
		return
	_replay_x.append(snappedf(player.global_position.x, 0.1))
	_replay_y.append(snappedf(player.global_position.y, 0.1))
	_replay_tilt.append(snappedf(player.tilt_deg, 1.0))


## 記録済みのリプレイをスコアのmetadataに載せられる形に変換する
func _build_replay_payload() -> Dictionary:
	return {
		"stride": REPLAY_SAMPLE_STRIDE,
		"x": Array(_replay_x),
		"y": Array(_replay_y),
		"tilt": Array(_replay_tilt),
	}


## 復帰地点への到達を記録する。番号は巻き戻さないので、
## 戻って手前の地点に触れても復帰先は下がらない。
## 今の難易度で使わない点も通ったことは覚えておく（声は出さない）
func _update_checkpoint() -> void:
	if _points.is_empty() or player == null or _advancing or _respawning:
		return
	for i in range(_points.size() - 1, _checkpoint, -1):
		if player.global_position.distance_to(_points[i].global_position) <= checkpoint_radius:
			_checkpoint = i
			if _point_usable(_points[i]):
				print("[Game] 復帰地点 %d/%d に到達" % [i + 1, _points.size()])
				checkpoint_reached.emit(i)
				Voice.say(&"checkpoint")
			else:
				print("[Game] 復帰地点 %d/%d を通過（%s では使わない）"
					% [i + 1, _points.size(), Settings.DIFFICULTY_NAMES[_current_difficulty()]])
			return


## 今の難易度。チュートリアルは難易度を見ず、いつも NORMAL
func _current_difficulty() -> int:
	return Settings.Difficulty.NORMAL if _in_tutorial else _stage_difficulty


## その復帰地点を今の難易度で使うか
func _point_usable(point: Node) -> bool:
	match _current_difficulty():
		Settings.Difficulty.HARD:
			return false
		Settings.Difficulty.NORMAL:
			return not RecoveryPoint.is_easy_only(point)
	return true


## 今の戻り先の番号。通った点のうち、今の難易度で使える一番先のもの（-1 なら Spawn）
func _respawn_index() -> int:
	for i in range(mini(_checkpoint, _points.size() - 1), -1, -1):
		if _point_usable(_points[i]):
			return i
	return -1


## 現在の復帰先
func _respawn_position() -> Vector2:
	var i := _respawn_index()
	if i >= 0:
		return _points[i].global_position
	return _stage.get_spawn_position()


## G（ギブアップ）で次の復帰地点へ飛ぶ。EASY のときだけ使える。
## 配布版（リリースのテンプレート）ではステージごとに GIVEUP_LIMIT 回まで。
## エディタやデバッグ付きの書き出しでは回数を数えない（試しやすくするため）
const GIVEUP_KEY := KEY_G
const GIVEUP_LIMIT := 1


## 使えれば飛んで true。使えないとき（EASY でない、回数切れ、先の点が無いなど）は false
func _try_giveup() -> bool:
	if _stage == null or player == null or _in_tutorial or _playing_all:
		return false
	if _advancing or _respawning or _pause_overlay != null:
		return false
	if cutscene and cutscene.visible:
		return false
	if _current_difficulty() != Settings.Difficulty.EASY:
		return false
	if not _giveup_available():
		print("[Game] ギブアップは使えない（このステージでもう使ったか、この先に復帰地点が無い）")
		return false
	var next := _checkpoint + 1
	_giveup_used += 1
	_checkpoint = next
	print("[Game] ギブアップ: 復帰地点 %d/%d へ（このステージ %d 回目）"
		% [next + 1, _points.size(), _giveup_used])
	Voice.say(&"giveup")
	_respawn(false, true)
	return true


## このステージの難易度を変える（ポーズ画面から）。次のステージでは Settings に戻る
func _set_stage_difficulty(value: int) -> void:
	_stage_difficulty = clampi(value, Settings.Difficulty.EASY, Settings.Difficulty.HARD)
	_stage_easiest = mini(_stage_easiest, _stage_difficulty)
	print("[Game] このステージの難易度を %s にした" % Settings.DIFFICULTY_NAMES[_stage_difficulty])


## ステージの下へ抜けたら開始位置へ戻す。ステージの読み込み直しはしないので、
## 経過時間もチューナーの調整値もそのまま維持される
func _check_fall() -> void:
	if _stage == null or player == null or _advancing or _respawning:
		return
	var bounds := _stage.camera_bounds
	if bounds.size.y <= 0.0:
		return          # 範囲が設定されていないステージでは判定しない
	if player.global_position.y <= bounds.end.y + fall_margin:
		return

	_kill(player.global_position, "場外")


func _unhandled_input(event: InputEvent) -> void:
	# チュートリアルの締め（黒い画面）の最中は、ポーズもやり直しも受け付けない
	if _tutorial_ending:
		return
	# チュートリアルのメッセージボックスが出ている間は、選択以外を受け付けない。
	# ESC でポーズが開いたり R でやり直しが走ったりすると、選択が置き去りになる
	if _tutorial_ui and _tutorial_ui.is_open():
		return
	# ポーズは ESC かコントローラーの OPTIONS。ui_cancel には ○ボタンも入っているが、
	# ×（ジャンプ）の隣なので、遊んでいる最中に押し間違えてポーズが開かないよう外す
	var pause_pressed := event.is_action_pressed(&"pogo_menu") \
		or (event.is_action_pressed(&"ui_cancel") and not event is InputEventJoypadButton)
	if pause_pressed:
		get_viewport().set_input_as_handled()
		if _playing_all:
			_playing_all = false      # 通し再生を降りる。今のイベントは最後まで出る
			return
		_open_pause_menu()
		return
	if event.is_action_pressed(&"pogo_retry"):
		if _playing_all:
			return                    # 通し再生中にステージを触らない
		get_viewport().set_input_as_handled()
		if _in_tutorial and _stage is TutorialStage:
			# 面ごと読み直さず、今の区画だけやり直す
			start_tutorial_section(_tutorial_index)
		elif _in_tutorial:
			load_tutorial()
		else:
			load_stage(_index)
		return
	if event is InputEventKey and event.pressed and not event.echo 			and (event as InputEventKey).keycode == GIVEUP_KEY:
		if _try_giveup():
			get_viewport().set_input_as_handled()
			return
	if not debug_shortcuts:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var key := (event as InputEventKey).keycode
		if key == KEY_F6:
			_toggle_event_ui()
			get_viewport().set_input_as_handled()
		elif key == KEY_F2 and _select:
			_select.visible = not _select.visible
			get_viewport().set_input_as_handled()
		elif key == KEY_F3:
			clear_stage()
			get_viewport().set_input_as_handled()
		elif key == KEY_F4:
			if _in_tutorial:
				_grid_in_tutorial = not _grid_in_tutorial
			else:
				_grid_in_stage = not _grid_in_stage
			_apply_grid()
			get_viewport().set_input_as_handled()
		elif key >= KEY_1 and key <= KEY_9 or key == KEY_0:
			# 1〜9 でステージ1〜9、0 で10番目。
			# Shift を足すと同じ番号の復帰地点へ飛ぶ（Shift+0 は開始位置）
			var idx := 9 if key == KEY_0 else key - KEY_1
			if _in_tutorial and _stage is TutorialStage 					and not (event as InputEventKey).shift_pressed:
				# チュートリアル中は番号＝区画。1〜6 で好きな区画から試せる
				if idx < (_stage as TutorialStage).section_count():
					start_tutorial_section(idx)
					get_viewport().set_input_as_handled()
				return
			if (event as InputEventKey).shift_pressed:
				_warp_to_point(-1 if key == KEY_0 else idx)
				get_viewport().set_input_as_handled()
			elif idx < stages.size():
				load_stage(idx, false)
				get_viewport().set_input_as_handled()


## デバッグ用。復帰地点（-1 なら開始位置）へ飛ぶ。
## 落下したときの戻り先も揃えるので、そこから続けて試せる
func _warp_to_point(index: int) -> void:
	if player == null or _stage == null:
		return
	if index >= _points.size():
		print("[Game] デバッグ: 復帰地点 %d は無い（このステージは %d 個）"
			% [index + 1, _points.size()])
		return
	_checkpoint = index
	# 難易度で使わない点にも飛べるよう、戻り先ではなくその点へ直接置く
	player.teleport(_stage.get_spawn_position() if index < 0 else _points[index].global_position)
	if index < 0:
		print("[Game] デバッグ: 開始位置へ移動")
	else:
		print("[Game] デバッグ: 復帰地点 %d/%d へ移動" % [index + 1, _points.size()])


var _screen_filter: ScreenFilterRect

## ステージの色調補正を掛ける板。StageHost のすぐ後ろ（Player より前）に置くので、
## 背景とステージだけが補正され、プレイヤー・イベント・UI は元の色のまま。
## 掛けるフィルターはステージの screen_filter（_swap_stage で切り替える）
func _setup_screen_filter() -> void:
	if _screen_filter != null or stage_host == null:
		return
	_screen_filter = ScreenFilterRect.new()
	_screen_filter.name = "ScreenFilter"
	# 補正の直前で画面の写しを取り直す。Godot は画面を読むシェーダー用の写しを
	# 1フレームに1回しか取らず、ステージの中に画面を読むもの（滝の waterfall.gdshader）が
	# 映っていると、補正はその時点の古い写し（滝より後の地形が無い）を読んで画面を塗りつぶしていた
	var copy := BackBufferCopy.new()
	copy.name = "ScreenFilterCopy"
	copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	copy.visible = false            # 補正を掛けるときに ScreenFilterRect が出す
	_screen_filter.back_buffer = copy
	add_child(copy)
	move_child(copy, stage_host.get_index() + 1)
	add_child(_screen_filter)
	move_child(_screen_filter, copy.get_index() + 1)


## 画面のグレア。WorldEnvironment を1つ置き、明るさ glare_threshold を超えた所だけをにじませる
func _setup_glare() -> void:
	if not glare_enabled or get_node_or_null(^"Glare") != null:
		return
	var env := Environment.new()
	env.background_mode = Environment.BG_CANVAS     # 2D の画面にそのまま掛ける
	env.glow_enabled = true
	env.glow_hdr_threshold = glare_threshold
	env.glow_hdr_scale = 2.0
	env.glow_intensity = glare_intensity
	env.glow_bloom = 0.0                            # 0 でないと 1.0 以下の所までにじむ
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	for i in mini(glare_levels.size(), 7):
		env.set_glow_level(i, glare_levels[i])
	var we := WorldEnvironment.new()
	we.name = "Glare"
	we.environment = env
	add_child(we)


# ═══════════════════════════════ ステージ読み込み

## manual=false はステージセレクトなど、進行以外での切り替え
func load_stage(index: int, manual := true) -> void:
	if index < 0 or index >= stages.size():
		push_warning("Game: ステージ番号が範囲外です: %d" % index)
		_uncover()
		return
	_in_tutorial = false
	await _swap_stage(stages[index], index, manual)


## チュートリアル面を読み込む。番号を持たないので _index は -1 のまま。
## tutorial が未設定なら、黙って本編の最初のステージへ落とす
func load_tutorial(manual := true, section := 0) -> void:
	if tutorial == null:
		push_warning("Game: tutorial が未設定です。本編の最初のステージから始めます")
		load_stage(start_index, manual)
		return
	_in_tutorial = true
	_tutorial_index = maxi(section, 0)
	await _swap_stage(tutorial, -1, manual)


## 方眼の表示を、今いる側（チュートリアル / 本編）の設定に合わせる
func _apply_grid() -> void:
	var grid := get_node_or_null(^"DesignGrid") as CanvasItem
	if grid:
		grid.visible = _grid_in_tutorial if _in_tutorial else _grid_in_stage


## ステージの差し替え本体。index は stages 内の番号で、
## チュートリアル面のように番号を持たないものは -1 を渡す
func _swap_stage(scene: PackedScene, index: int, manual: bool) -> void:
	_clear_overlay_hide()
	_advancing = false
	_all_cleared = false
	_load_gen += 1
	var gen := _load_gen
	_index = index

	if _stage:
		_stage.queue_free()
		stage_host.remove_child(_stage)   # 同フレームで次を足すので即座に外す
		_stage = null

	_stage = (scene.instantiate()) as Stage
	if _stage == null:
		push_error("Game: %s のルートが Stage ではありません" % scene.resource_path)
		_uncover()
		return
	# ツリーに入れる前に開始位置へ移す。前のステージのゴール前に立ったままだと、
	# ステージによってはそこが次のステージのゴール判定の中に入っていて、
	# 始まった瞬間にクリアになりうる（ステージ1と2のゴールは世界座標で重なっている）
	#
	# チュートリアル面は区画を先に決める。開始位置もカメラ範囲も復帰地点も
	# 「今の区画のもの」を返すようになっているため、ここより後では遅い
	var tut := _stage as TutorialStage
	if tut:
		if not tut.activate(_tutorial_index):
			_tutorial_index = 0
			tut.activate(0)
	_reset_player()
	stage_host.add_child(_stage)
	if _screen_filter:
		_screen_filter.apply(_stage.screen_filter)

	for h in _stage.get_hazards():
		h.touched.connect(_on_hazard_touched.bind(h))

	if tut:
		# チュートリアル面はゴールを持たない。区画ごとの判定アイテムを拾う
		for sec in tut.get_sections():
			sec.cleared.connect(_on_tutorial_cleared)
		if tut.section_count() == 0:
			push_warning("Game: %s に区画(TutorialSection)がありません"
				% _stage.get_display_name())
	else:
		var goal := _stage.get_goal()
		if goal:
			goal.built_in_overlay = false     # クリア演出はこちらで出す
			goal.reached.connect(_on_goal_reached)
		else:
			push_warning("Game: %s にゴールがありません" % _stage.get_display_name())

	_fall_count = 0
	_checkpoint = -1
	# 難易度はステージの中だけ。別のステージに来たらオプションの設定に戻す。
	# R のやり直しは同じ番号なので、ポーズ画面で変えた難易度を残す
	if index != _difficulty_stage_index:
		_stage_difficulty = Settings.difficulty
		_difficulty_stage_index = index
	_stage_easiest = _stage_difficulty
	_giveup_used = 0
	_same_point_index = -2
	_same_point_count = 0
	_help_advice_shown = false
	_reset_replay()
	_points = _stage.get_recovery_points()
	_apply_camera_bounds()
	_apply_world_background()
	_check_stage_bounds()
	_refresh_select_ui()
	_apply_tutorial_ui()

	var has_intro := _stage.intro != null and not skip_cutscenes \
		and (manual or play_intro_on_select)
	# 冒頭イベントがあるなら、音はそちらに渡す。ステージBGM はイベントが
	# 終わってから鳴らす（イベントの下に敷いたままにしない）
	if has_intro and cutscene:
		_stop_stage_bgm()
	else:
		_start_stage_bgm(index)
	if tut:
		print("[Game] チュートリアル '%s' を読み込み（区画 %d/%d）"
			% [_stage.get_display_name(), _tutorial_index + 1, tut.section_count()])
	elif _in_tutorial:
		print("[Game] チュートリアル '%s' を読み込み" % _stage.get_display_name())
	else:
		print("[Game] ステージ %d/%d '%s' を読み込み"
			% [index + 1, stages.size(), _stage.get_display_name()])
	stage_loaded.emit(index, _stage)

	# 差し替えの瞬間が見えないよう、冒頭イベントの暗幕を先に下ろしておく。
	# ステージが見えるのは会話が終わって暗幕が上がるときになる
	if has_intro and cutscene:
		# 待たずにその場で覆う。1フレームでも空けるとステージが覗く
		cutscene.cover_now()
		await cutscene.play(_stage.intro)
		if gen != _load_gen:
			return          # 待っている間に別のステージへ切り替わった
		# イベントが曲を止め忘れていても、ステージはステージの曲で始める
		_start_stage_bgm(index)
	else:
		# 会話を出さないので、覆ったままにしない
		_uncover()

	await _show_stage_title(gen)


## 次のステージへ移る間に下ろした暗幕を外す。
## 会話を出さずに終わる経路からは必ず通す。通し忘れると
## 画面が黒いままゲームが始まり、原因が追いにくい
func _uncover() -> void:
	if cutscene:
		cutscene.uncover()


func _reset_player() -> void:
	if player == null:
		return
	var visual := _player_visual()
	if visual:
		visual.stop_clip()          # 勝利モーションが残っていれば通常の姿勢へ戻す
	player.teleport(_stage.get_spawn_position())
	player.set_physics_process(true)


func _player_visual() -> PlayerVisual:
	if player == null:
		return null
	return player.get_node_or_null(^"Visual") as PlayerVisual


## stage_bgm[index] の曲を鳴らす。番号を持たない面（チュートリアル）は
## ここを通らず _play_track() を直接呼ぶ
func _play_stage_bgm(index: int) -> void:
	if index < 0 or index >= stage_bgm.size():
		return
	_play_track(stage_bgm[index])


## BGMを1曲鳴らす。既に同じ曲が鳴っていれば鳴らし直さない
## （リトライのたびにぶつ切りにしないため）
func _play_track(track: AudioStream) -> void:
	if bgm_player == null or track == null:
		return
	if bgm_player.stream == track and bgm_player.playing:
		return
	if track is AudioStreamMP3:
		(track as AudioStreamMP3).loop = true
	elif track is AudioStreamOggVorbis:
		(track as AudioStreamOggVorbis).loop = true
	bgm_player.stream = track
	bgm_player.play()


## ステージBGM を鳴らす。イベントが何を鳴らしたまま終えていても、
## ステージの始まりは必ずステージの曲にする。
##
## 先に release_bgm() を通すのが要。イベントの止めかけのフェードが残っていると、
## ここで鳴らした曲を後から絞って止めてしまう（プレイヤーを共用しているため）
func _start_stage_bgm(index: int) -> void:
	if cutscene:
		cutscene.release_bgm()
	if _in_tutorial:
		_play_track(tutorial_bgm)
	else:
		_play_stage_bgm(index)


## イベントを始める前にステージBGM を止める。この先の音はイベントが持つ。
##
## イベントが1コマ目で曲を指定していれば、このフェードはそちらに打ち消されて
## クロスフェードになるので、聞こえ方は今までと変わらない。
## 曲を指定していないイベントでだけ、実際にステージBGM が消える
func _stop_stage_bgm() -> void:
	if cutscene:
		cutscene.fade_out_bgm()
	elif bgm_player:
		bgm_player.stop()


func _apply_camera_bounds() -> void:
	var cam := player.get_node_or_null(^"Camera2D") as Camera2D if player else null
	if cam == null:
		return
	var r := _stage.camera_bounds
	if r.size.x <= 0.0 or r.size.y <= 0.0:
		return
	cam.limit_left = int(r.position.x)
	cam.limit_top = int(r.position.y)
	cam.limit_right = int(r.end.x)
	cam.limit_bottom = int(r.end.y)
	cam.reset_smoothing()


## ステージの範囲設定が地形や開始位置と食い違っていないかを読み込み時に見る。
##
## camera_bounds はカメラの可動範囲と落下死の線を兼ねている。Rect2 なので
## 上を広げるつもりで position.y だけ動かすと下端も一緒に上がってしまい、
## 開始した瞬間に落下死する。見た目には何も起きないので原因を追いにくい。
## 仮データを流用したステージでも、地形だけ作り替えて範囲を直し忘れると
## 端がカメラに入らなくなる。どちらも起きやすいので毎回見る
func _check_stage_bounds() -> void:
	if _stage == null:
		return
	if _stage is TutorialStage:
		# 区画ごとに範囲が違うので、まとめて見ても意味が無い。区画ごとに見る
		_check_tutorial_bounds(_stage as TutorialStage)
		return
	var bounds := _stage.camera_bounds
	if bounds.size.x <= 0.0 or bounds.size.y <= 0.0:
		return
	var name := _stage.get_display_name()
	var death_line := bounds.end.y + fall_margin

	var spawn := _stage.get_spawn_position()
	if spawn.y > death_line:
		print("[Game] 警告: %s の開始位置 y=%.0f が落下死の線 y=%.0f より下です。"
			% [name, spawn.y, death_line]
			+ "開始した瞬間に死にます。camera_bounds の下端を伸ばしてください")
	for i in _points.size():
		var py := _points[i].global_position.y
		if py > death_line:
			print("[Game] 警告: %s の復帰地点 %d の y=%.0f が落下死の線 y=%.0f より下です"
				% [name, i + 1, py, death_line])

	var terrain := _terrain_rect()
	if terrain.size == Vector2.ZERO or bounds.grow(BOUNDS_SLACK).encloses(terrain):
		return
	print("[Game] 警告: %s の地形 x %.0f..%.0f / y %.0f..%.0f が "
		% [name, terrain.position.x, terrain.end.x, terrain.position.y, terrain.end.y]
		+ "camera_bounds x %.0f..%.0f / y %.0f..%.0f からはみ出しています。"
		% [bounds.position.x, bounds.end.x, bounds.position.y, bounds.end.y]
		+ "はみ出した先はカメラが追わないので画面に入りません")


## 区画ごとに、開始位置・判定アイテム・地形がその区画の中に収まっているかを見る。
## 仮データのまま座標を動かすと、気づかないうちに隣の区画へはみ出しやすい
func _check_tutorial_bounds(tut: TutorialStage) -> void:
	var sections := tut.get_sections()
	for i in sections.size():
		var sec := sections[i]
		var cell := tut.section_bounds(i)
		if cell.size.x <= 0.0:
			continue
		var label := "%s(%d)" % [sec.name, i + 1]
		var death_line := cell.end.y + fall_margin
		var spawn := sec.get_spawn_position()
		if not cell.has_point(spawn):
			print("[Game] 警告: %s の開始位置 %s が区画 x %.0f..%.0f / y %.0f..%.0f の外です"
				% [label, str(spawn), cell.position.x, cell.end.x, cell.position.y, cell.end.y])
		elif spawn.y > death_line:
			print("[Game] 警告: %s の開始位置が落下死の線より下です" % label)
		var item := sec.get_item()
		if item == null:
			print("[Game] 警告: %s にクリア判定アイテムがありません" % label)
		elif not cell.has_point(item.global_position):
			print("[Game] 警告: %s の判定アイテム %s が区画の外です"
				% [label, str(item.global_position)])
		for j in sec.get_recovery_points().size():
			var py := sec.get_recovery_points()[j].global_position.y
			if py > death_line:
				print("[Game] 警告: %s の復帰地点 %d が落下死の線より下です" % [label, j + 1])
		var terrain := _terrain_rect_of(sec)
		if terrain.size != Vector2.ZERO and not cell.grow(BOUNDS_SLACK).encloses(terrain):
			print("[Game] 警告: %s の地形 x %.0f..%.0f / y %.0f..%.0f が "
				% [label, terrain.position.x, terrain.end.x, terrain.position.y, terrain.end.y]
				+ "区画 x %.0f..%.0f / y %.0f..%.0f からはみ出しています"
				% [cell.position.x, cell.end.x, cell.position.y, cell.end.y])


## 地形が実際に占めている範囲。回転しているパーツも含めて頂点から求める
func _terrain_rect() -> Rect2:
	return _terrain_rect_of(_stage)


func _terrain_rect_of(root: Node) -> Rect2:
	var rect := Rect2()
	var first := true
	for node in root.find_children("*", "CollisionPolygon2D", true, false):
		var poly := node as CollisionPolygon2D
		if poly == null or poly.polygon.size() < 2:
			continue
		var xform := poly.global_transform
		for point in poly.polygon:
			var world := xform * point
			if first:
				rect = Rect2(world, Vector2.ZERO)
				first = false
			else:
				rect = rect.expand(world)
	return rect


## ステージ開始の見出しを出して、指定秒数だけ待つ。
## 待っている間はツリーを止める。止めないと、開始位置に置いたプレイヤーが
## 見出しの裏で落ち始めてしまう
func _show_stage_title(gen: int) -> void:
	# 見出しを出さない設定でも、始まりの声は掛ける。
	# チュートリアルの最初の区画だけは「それでは始めたいと思います」
	if _in_tutorial and _tutorial_index == 0:
		Voice.say(&"tutorial_start")
	else:
		Voice.say(&"stage_start")
	if stage_title_duration <= 0.0:
		return

	var layer := CanvasLayer.new()
	layer.layer = 48                      # イベント(32)より上、クリア表示(64)より下
	layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(layer)

	var label := Label.new()
	label.text = _stage_title_text()
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	label.add_theme_font_override("font", HEADING_FONT)
	label.add_theme_font_size_override("font_size", 72)
	label.add_theme_color_override("font_color", Color(1.0, 0.95, 0.8))
	layer.add_child(label)

	get_tree().paused = true
	await get_tree().create_timer(stage_title_duration, true, false, true).timeout
	layer.queue_free()
	# 元の状態を復元すると、演出中に別のステージへ切り替えられたときに
	# paused=true を復元して固まる。見出しの後は必ず遊べる状態にする
	if gen == _load_gen:
		get_tree().paused = false


## 見出しに出す文言。チュートリアルは番号を持たないので区画の進みを出す
func _stage_title_text() -> String:
	var tut := _stage as TutorialStage
	if tut:
		var sec := tut.get_active_section()
		var head := "TUTORIAL %d/%d" % [_tutorial_index + 1, tut.section_count()]
		if sec and sec.get_display_title() != "":
			return head + "
" + sec.get_display_title()
		return head
	if _in_tutorial:
		return "TUTORIAL"
	return "STAGE %d" % (_index + 1)


## 燃えたときの炎 (EffekseerEffect)。Effekseer が使えない環境（Web）では null
var _burn_effect: Resource
var _efk: Object

const BURN_EFFECT_PATH := "res://resources/effects/burn/burn.efkefc"


## Effekseer が使えるときだけ炎を読み込む。
## 型や preload で書くと、使えない環境でこのスクリプトが解析できなくなる
## （pogo_player.gd の土煙と同じ扱い）
func _resolve_burn_effect() -> void:
	if not Engine.has_singleton(&"EffekseerSystem"):
		return
	_efk = Engine.get_singleton(&"EffekseerSystem")
	if ResourceLoader.exists(BURN_EFFECT_PATH):
		_burn_effect = load(BURN_EFFECT_PATH)


## 燃え始め。描く順番は奥から「プレイヤー → 溶岩 → 炎」にする。
##
##   - プレイヤーはステージより奥へ下げる（z_index -1）。溶岩に沈んだ所が溶岩に隠れる。
##     ステージの色調補正がプレイヤーにも掛かるが、黒く染めるので目立たない
##   - 炎はステージの中で z_index 1 にする。色調補正の板（z 0）より後に描かれるので、
##     補正でくすまず、溶岩とプレイヤーより手前に出る
##
## Effekseer の 2D の炎は、ツリーを止めた中で出すと z_index を変えても正しく描かれる。
## 止めずに出して z_index を変えると、消えたり白い板のように崩れたりした（2026-12-04 に確認）。
## 燃えるのは必ず _respawn でツリーを止めたあとなので、この順番を崩さないこと
func _start_burn() -> void:
	if player == null:
		return
	player.z_index = -1
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(player, ^"modulate", burn_player_color, maxf(burn_darken_time, 0.01))
	_spawn_burn_effect()


## 燃え終わり（復帰地点へ移したあと、暗転している間）。見た目を元に戻す
func _end_burn() -> void:
	if player == null:
		return
	player.z_index = 0
	player.modulate = Color.WHITE


## プレイヤーのいる所に炎を出す。ステージの子に置くので、復帰でカメラが
## 離れても炎はその場に残り、再生し終わると自分で消える
func _spawn_burn_effect() -> void:
	if _efk == null or _burn_effect == null or _stage == null or player == null:
		return
	var emitter := _efk.call(&"spawn_effect_2d", _burn_effect, _stage,
		Transform2D(0.0, player.global_position + burn_effect_offset)) as Node2D
	if emitter:
		emitter.scale = Vector2.ONE * burn_effect_scale
		emitter.z_index = 1                               # 溶岩・プレイヤー・色調補正より手前
		emitter.process_mode = Node.PROCESS_MODE_ALWAYS   # 復帰のあいだツリーは止まっている


## 死亡して復帰地点へ戻す。落下床と場外の両方から呼ぶ。
## burn なら炎と burn の音を出してから戻す
func _kill(from: Vector2, cause: String, burn := false) -> void:
	if _advancing or _respawning or _stage == null:
		return
	_fall_count += 1
	_total_falls += 1
	var back_to := _respawn_index()
	if back_to == _same_point_index:
		_same_point_count += 1
	else:
		_same_point_index = back_to
		_same_point_count = 1
	print("[Game] 死亡:%s (このステージ %d回目) → 復帰地点 %s へ（ここへ %d 回目）"
		% [cause, _fall_count, "Spawn" if back_to < 0 else str(back_to + 1), _same_point_count])
	player_fell.emit(from)
	# 熱い板は「あちち」、それ以外（場外）は落ちる叫び
	Voice.say(&"hazard" if cause == "落下床" else &"fall")
	_respawn(burn)


func _on_hazard_touched(body: Node2D, hazard: Hazard) -> void:
	_kill(body.global_position, "落下床", hazard.burns)


## 落下からの復帰。暗転させてから戻す。この間だけツリーを止める
## giveup は G で先の復帰地点へ飛ぶとき。落ちた音と、戻ったあとの声を鳴らさない
func _respawn(burn := false, giveup := false) -> void:
	_respawning = true
	if burn and sfx_burn:
		sfx_burn.play()
	elif sfx_fall and not giveup:
		sfx_fall.play()

	var layer := CanvasLayer.new()
	layer.layer = 56
	layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(layer)
	var fade := ColorRect.new()
	fade.color = Color(0.02, 0.02, 0.04, 0.0)
	fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(fade)

	var half := maxf(respawn_time, 0.02) * 0.5
	get_tree().paused = true

	# 燃えたときは、暗転の前に炎を少し見せる。止めたツリーの中でも炎は動かす
	if burn:
		_start_burn()
		if burn_hold_time > 0.0:
			await get_tree().create_timer(burn_hold_time, true).timeout

	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(fade, "color:a", 1.0, half)
	await tw.finished

	player.teleport(_respawn_position())
	if burn:
		_end_burn()

	var tw2 := create_tween()
	tw2.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw2.tween_property(fade, "color:a", 0.0, half)
	await tw2.finished

	get_tree().paused = false
	layer.queue_free()
	_respawning = false
	if not giveup and _should_show_help_advice():
		await _show_help_advice()
		return
	# 叫びがまだ鳴っていれば、鳴り終わってから続ける（VoiceSet の wait_turn）
	if not giveup:
		Voice.say(&"respawn")


# ═══════════════════════════════ 救済の案内

## 同じ復帰地点へこの回数戻ったら、カニエナガが難易度と G（ギブアップ）を教える
const HELP_ADVICE_AFTER := 10
## 助言で出すカニエナガの立ち絵
const HELP_ADVICE_PORTRAIT := "res://resources/texture/kanie_a.png"


func _should_show_help_advice() -> bool:
	if _help_advice_shown or _same_point_count < HELP_ADVICE_AFTER:
		return false
	if _in_tutorial or _advancing or _stage == null or cutscene == null or _playing_all:
		return false
	# EASY で G ももう使えないなら、教えられることが無い
	if _current_difficulty() == Settings.Difficulty.EASY and not _giveup_available():
		return false
	return true


## G（ギブアップ）を今使えるか（EASY かどうかは見ない）
func _giveup_available() -> bool:
	if not OS.is_debug_build() and _giveup_used >= GIVEUP_LIMIT:
		return false
	return _checkpoint + 1 < _points.size()


## カニエナガを出して、難易度の変え方と G（ギブアップ）を教える。
## 会話のあいだはゲームを止める。プレイ画面は暗くせずに見せたまま重ねる
func _show_help_advice() -> void:
	_help_advice_shown = true
	var easy := _current_difficulty() == Settings.Difficulty.EASY
	var texts: Array[String] = ["……だいぶ手こずっとるな"]
	if easy:
		texts.append("キーボードの G を押してみ。次の復帰地点まで運んだる。ステージに1回だけやで")
	else:
		texts.append("ESC（コントローラーなら OPTIONS）でポーズして、下の DIFFICULTY で難易度を変えられるで。このステージの間だけや")
		texts.append("EASY にしたら戻れる所が増える。それにキーボードの G で、次の復帰地点まで運んだる。ステージに1回だけやけどな")
	var data := CutsceneData.new()
	var portrait := load(HELP_ADVICE_PORTRAIT) as Texture2D
	for i in texts.size():
		var line := CutsceneLine.new()
		line.speaker = "カニエナガ"
		line.text = texts[i]
		line.speaking = CutsceneLine.Side.LEFT
		if i == 0:
			line.left = portrait
		data.lines.append(line)
	print("[Game] 同じ復帰地点へ %d 回戻ったので、カニエナガが救済を教える" % _same_point_count)
	var saved_cover := cutscene.cover_game
	cutscene.cover_game = false
	await cutscene.play(data)
	cutscene.cover_game = saved_cover


# ═══════════════════════════════ スコア用の記録

## このステージでの落下回数
func get_stage_falls() -> int:
	return _fall_count


## 全ステージ通しての落下回数。ステージ選択で飛んでもリセットしない
func get_total_falls() -> int:
	return _total_falls


## 記録をリセットする。通しプレイを始め直すときに呼ぶ
func reset_score() -> void:
	_total_falls = 0
	_fall_count = 0
	_total_clear_time = 0.0
	_run_easiest = Settings.Difficulty.HARD
	_debug_cleared = false
	_debug_run = false


# ═══════════════════════════════ デバッグ

## 現在のステージを即クリアする。
## ゴールに触れたときと同じ経路を通すので、outro やクリア演出も本番どおりに走る
func clear_stage() -> void:
	if _stage == null or player == null or _advancing:
		return
	var tut := _stage as TutorialStage
	if tut:
		var sec := tut.get_active_section()
		var item := sec.get_item() if sec else null
		if item == null:
			push_warning("Game: この区画にはクリア判定アイテムがありません")
			return
		print("[Game] デバッグ: チュートリアル %d/%d を強制クリア"
			% [_tutorial_index + 1, tut.section_count()])
		item.force_take(player)
		return
	var goal := _stage.get_goal()
	if goal == null:
		push_warning("Game: このステージにはゴールがありません")
		return
	print("[Game] デバッグ: ステージ %d を強制クリア（スコアは送信しない）" % (_index + 1))
	_debug_cleared = true
	_debug_run = true
	goal.force_reach(player)


# ═══════════════════════════════ クリア進行

func _on_goal_reached(clear_time: float) -> void:
	if _advancing:
		return
	_advancing = true
	if bgm_player:
		bgm_player.stop()          # ステージBGMを止めて、ジングルと重ならないようにする
	if sfx_goal:
		sfx_goal.play()
	Voice.say(&"goal")
	var visual := _player_visual()
	if visual:
		visual.play_goal_clip()          # 勝利モーション。次のステージへ移るまで踊り続ける
	if _in_tutorial:
		await _finish_tutorial(clear_time)
		return
	var is_last := _index >= stages.size() - 1
	var is_test_end := test_play_mode and _index + 1 >= test_play_stage_count
	_total_clear_time += clear_time
	_run_easiest = mini(_run_easiest, _stage_easiest)
	# 強制クリアした回は自力のタイムではないのでランキングへ送らない。
	# 合計も、一度でも使った走行は最後まで送らない
	if not Settings.test_mode:
		if not _debug_cleared:
			_submit_stage_score(_index, clear_time, _fall_count)
		if is_last and not _debug_run:
			_submit_total_score(_total_clear_time, _total_falls)
	_debug_cleared = false
	_show_clear(_total_clear_time if is_last else clear_time, is_last, is_test_end)
	await _wait_after_goal()
	if not _advancing:                    # 待機中に手動で切り替えられていたら何もしない
		return
	_clear_overlay_hide()

	var outro := _stage.outro if _stage else null
	if outro and not skip_cutscenes:
		_stop_stage_bgm()
		await cutscene.play(outro)

	# 記憶コレクション。毎ステージ後に必ず挟んで「あと何個で帰れるのか」を見せる。
	# 最後のステージでは 10/10 が揃ってから ending へ繋ぐ
	if memory and not skip_cutscenes:
		await memory.acquire(_index)

	if is_test_end:
		load_stage(start_index)
		return

	if is_last:
		# 最後まで到達したので続きは無い。CONTINUE を残さない
		if not (Settings.test_mode or test_play_mode):
			SaveGame.erase()
		if ending and not skip_cutscenes:
			_stop_stage_bgm()
			await cutscene.play(ending)
		if credits and not skip_cutscenes:
			await play_credits()
		all_cleared.emit()
		_all_cleared = true
		_show_clear(_total_clear_time, true, false, true)
		return

	# ここまでを自動で保存する。記憶コレクションを見せ終えた時点＝
	# そのステージが完全に終わった時点なので、区切りとして分かりやすい
	_write_save(_index + 1)

	# 差し替えの瞬間が見えないよう、先に画面を覆ってから次のステージへ移る。
	# ここから冒頭イベントがツリーを止めるまで、間にフレームを挟まないこと
	if cutscene:
		cutscene.cover_now()
	load_stage(_index + 1)


## チュートリアル面をクリアしたあと、本編へ送り出す。
##
## ここでは記憶コレクションもセーブもスコア送信もしない。
## チュートリアルは本編の1面目ではないので、10個の記憶にも通算記録にも入らない。
## 本編のセーブは、ステージ1を終えたときに通常どおり書かれる
## clear_time に 0 以上を渡すと、ゴール付きの面と同じクリア表示を挟む。
## 区画式のチュートリアルでは最後の区画のメッセージがその役を果たすので渡さない
func _finish_tutorial(clear_time := -1.0) -> void:
	# F3 で飛ばした場合の印は、本編へ持ち越さないようここで落とす
	_debug_cleared = false
	_advancing = true
	if _tutorial_ui:
		_tutorial_ui.close()
		_tutorial_ui.hide_hint()
	if clear_time >= 0.0:
		_show_clear(clear_time, false)
		await _wait_after_goal()
		if not _advancing:                # 待機中に手動で切り替えられていたら何もしない
			return
		_clear_overlay_hide()

	var outro := _stage.outro if _stage else null
	if outro and not skip_cutscenes:
		_stop_stage_bgm()
		await cutscene.play(outro)

	# 黒い画面でファンファーレと「はい、ここまでが練習でした」。
	# 鳴り終わるまで待ってから本編へ（声が OP の声と重ならないように）
	await _tutorial_end_break()

	_in_tutorial = false
	# ここから本編。差し替えの瞬間が見えないよう先に覆っておく
	if cutscene:
		cutscene.cover_now()
	if opening and not skip_cutscenes:
		_stop_stage_bgm()
		await cutscene.play(opening)
	load_stage(start_index)


## 声とファンファーレを待つ上限（秒）。何かの拍子に鳴りやまなくても先へ進む
const TUTORIAL_END_MAX_WAIT := 12.0


## チュートリアルの締め。画面を黒くしてファンファーレを鳴らし、少し置いてから
## 「はい、ここまでが練習でした」を鳴らす。tutorial_end_hold 秒たち、
## ファンファーレも声も鳴り終わったら戻る。画面は黒いまま（OP かステージ読み込みが外す）
func _tutorial_end_break() -> void:
	_tutorial_ending = true
	_stop_stage_bgm()
	var fanfare: AudioStreamPlayer = null
	if tutorial_fanfare:
		fanfare = AudioStreamPlayer.new()
		fanfare.name = "TutorialFanfare"
		fanfare.stream = tutorial_fanfare
		fanfare.bus = &"BGM" if AudioServer.get_bus_index(&"BGM") != -1 else &"Master"
		add_child(fanfare)
		fanfare.play()
	if cutscene:
		cutscene.cover_fade()         # 待たない。暗くなる間もファンファーレは鳴っている
	var elapsed := 0.0
	var said := false
	while elapsed < TUTORIAL_END_MAX_WAIT:
		await get_tree().process_frame
		elapsed += get_process_delta_time()
		if not said and elapsed >= tutorial_end_voice_delay:
			said = true
			Voice.say(&"tutorial_end")
		var busy := (fanfare != null and fanfare.playing) or Voice.speaking()
		if said and elapsed >= tutorial_end_hold and not busy:
			break
	if fanfare:
		fanfare.queue_free()
	_tutorial_ending = false


# ═══════════════════════════════ チュートリアルの区画進行

## 区画をひとつ始める。面は読み直さないので、暗転もBGMの切れ目も入らない。
## やり直し・次へ・デバッグの区画送りはすべてここを通る
func start_tutorial_section(index: int, with_title := true) -> void:
	var tut := _stage as TutorialStage
	if tut == null:
		return
	if not tut.activate(index):
		return
	_tutorial_index = index
	_advancing = false
	_fall_count = 0
	_checkpoint = -1
	_points = tut.get_recovery_points()
	_reset_replay()
	_reset_player()
	_apply_camera_bounds()
	_apply_tutorial_ui()
	var sec := tut.get_active_section()
	print("[Game] チュートリアル %d/%d '%s' を開始"
		% [index + 1, tut.section_count(), sec.get_display_title() if sec else "?"])
	if with_title:
		await _show_stage_title(_load_gen)


## 判定アイテムに触れた。メッセージを出し、やり直すか次へ進むかを選ばせる
func _on_tutorial_cleared(section: TutorialSection) -> void:
	var tut := _stage as TutorialStage
	if tut == null or _advancing:
		return
	var index := section.get_order()
	if index != _tutorial_index:
		return                        # 別の区画のアイテム。有効化の取りこぼし対策
	_advancing = true

	if sfx_goal:
		sfx_goal.play()
	Voice.say(&"goal")
	# プレイヤーを止める。ツリーは止めないので勝利モーションはそのまま動く
	if player:
		player.velocity = Vector2.ZERO
		player.set_physics_process(false)
		player.reset_tilt()           # 傾いたまま踊らないよう、まっすぐに戻す（goal.gd と同じ）
	var visual := _player_visual()
	if visual:
		visual.play_goal_clip()

	var last := index >= tut.section_count() - 1
	_ensure_tutorial_ui()
	_tutorial_ui.hide_hint()
	_tutorial_ui.open(
		"チュートリアル %d/%d  %s" % [index + 1, tut.section_count(), section.get_display_title()],
		section.message if section.message != "" else "クリア！",
		"本編をはじめる" if last else "次へ進む")
	var retry: bool = await _tutorial_ui.answered
	if _stage != tut:
		return                        # 選んでいる間に面が差し替わった
	_advancing = false
	if retry:
		await start_tutorial_section(index)
	elif last:
		await _finish_tutorial()
	else:
		await start_tutorial_section(index + 1)


## スタッフクレジットを最後まで流す。
## ED のあとと、イベントセレクト(F6)の CREDITS から呼ぶ
func play_credits() -> void:
	if credits == null:
		push_warning("Game: クレジット(CreditsData)が割り当てられていません")
		return
	_ensure_credits_ui()
	# ステージBGMが残っていると、クレジットの曲と重なる
	if bgm_player and bgm_player.playing:
		bgm_player.stop()
	print("[Game] クレジット %d 人ぶんを再生" % credits.entries.size())
	await _credits_ui.play(credits)


## 共通背景(Background)を出すか隠すか。
## 自前の背景を持つ面（チュートリアルのマトリックス雨）では隠す。
## 隠さないと、負の層に置いた背景の上に共通背景がそのまま描かれて見えない
func _apply_world_background() -> void:
	var bg := get_node_or_null(^"Background") as Node2D
	if bg == null:
		return
	bg.visible = not (_stage and _stage.hide_world_background)


func _ensure_credits_ui() -> void:
	if _credits_ui and is_instance_valid(_credits_ui):
		return
	_credits_ui = Credits.new()
	_credits_ui.name = "Credits"
	add_child(_credits_ui)


func _ensure_tutorial_ui() -> void:
	if _tutorial_ui and is_instance_valid(_tutorial_ui):
		return
	_tutorial_ui = TutorialUI.new()
	_tutorial_ui.name = "TutorialUI"
	add_child(_tutorial_ui)


## 今の状態に合わせて操作説明を出し直す。チュートリアル以外では消す
func _apply_tutorial_ui() -> void:
	var tut := _stage as TutorialStage
	if tut == null:
		if _tutorial_ui:
			_tutorial_ui.close()
			_tutorial_ui.hide_hint()
		_hint_text = ""
		return
	_ensure_tutorial_ui()
	_tutorial_ui.close()
	_hint_text = ""
	_update_tutorial_hint(true)


## プレイヤーの居る場所に応じて、画面上部の説明を切り替える。
## 区画の中に置いた TutorialHint の範囲に入っていればその文章、
## どこにも入っていなければ区画の既定の説明。
##
## 入った/出たの通知ではなく毎フレームの位置で決める。範囲が重なっていても
## 順番に左右されず、落下復帰やデバッグワープで飛んでも必ず正しいものになる
func _update_tutorial_hint(force := false) -> void:
	if _tutorial_ui == null or _advancing:
		return                        # メッセージ中は説明を出さない
	var tut := _stage as TutorialStage
	if tut == null or player == null:
		return
	var sec := tut.get_active_section()
	if sec == null:
		return
	var text := sec.get_hint_at(player.global_position)
	if text == _hint_text and not force:
		return
	_hint_text = text
	_tutorial_ui.show_hint(text)


## 記憶コレクションに並べる絵を決める。割り当てがあればそれを、
## 無ければ既定のパスから読む。読めなかったぶんは空の枠になる
func _resolve_memory_items() -> Array[Texture2D]:
	if not memory_items.is_empty():
		return memory_items
	var out: Array[Texture2D] = []
	var sheet := load(MEMORY_SHEET) as Texture2D
	if sheet == null:
		push_warning("Game: 記憶アイテムのシートが読めません: %s" % MEMORY_SHEET)
	else:
		var cell := sheet.get_size() / Vector2(MEMORY_SHEET_COLS, MEMORY_SHEET_ROWS)
		for i in MEMORY_SHEET_COLS * MEMORY_SHEET_ROWS:
			var col := i % MEMORY_SHEET_COLS
			var row := floori(i / float(MEMORY_SHEET_COLS))
			var at := AtlasTexture.new()
			at.atlas = sheet
			at.region = Rect2(Vector2(col, row) * cell, cell)
			out.append(at)
	var last := load(MEMORY_LAST_ITEM) as Texture2D
	if last == null:
		push_warning("Game: 最後の記憶アイテムの絵が読めません: %s" % MEMORY_LAST_ITEM)
	out.append(last)
	return out


## ステージ単体のスコアを "stage01"〜"stage10" のリーダーボードへ送る。
## スコアはクリアタイム（秒）。落下回数とリプレイは metadata に添える。
##
## 以前は送信前に get_scores で1位のタイムを問い合わせ、上回ったときだけ
## リプレイを添えていた。しかし通信の往復が2回になり、応答が返るたびに
## メインスレッドが 100ms 以上止まる。ちょうどゴールのダンス中に重なって
## 「アニメが数フレーム止まる」症状になっていたため、問い合わせをやめて
## 常にリプレイを添える（往復1回）。リプレイは60秒ぶんで約26KB
func _submit_stage_score(index: int, clear_time: float, fall_count: int) -> void:
	var board := "stage%02d" % (index + 1)
	var metadata := {"falls": fall_count, "replay": _build_replay_payload(),
		"difficulty": Settings.DIFFICULTY_NAMES[_stage_easiest]}
	SilentWolf.Scores.save_score(Settings.player_name, clear_time, board, metadata)


## 全ステージ合計のスコアを "total" リーダーボードへ送る
func _submit_total_score(total_time: float, total_falls: int) -> void:
	SilentWolf.Scores.save_score(Settings.player_name, total_time, "total",
		{"falls": total_falls, "difficulty": Settings.DIFFICULTY_NAMES[_run_easiest]})


## クリアSEと勝利モーションが終わるまでイベントを始めないための待ち
func _wait_after_goal() -> void:
	var elapsed := 0.0
	# 勝利モーションが1周しきるまでは場面を変えない。
	# next_stage_delay がモーションよりわずかに短いと、踊り終わる直前で
	# 切り替えが始まり「1周した直後に固まった」ように見える。
	# 尺は決め打ちせずクリップから取る（素材を差し替えても追従する）
	var wait := next_stage_delay
	var visual := _player_visual()
	if visual:
		wait = maxf(wait, visual.clip_length())
	while elapsed < wait:
		await get_tree().process_frame
		elapsed += get_process_delta_time()
	# まだ鳴っていれば上限まで待つ
	while sfx_goal and sfx_goal.playing and elapsed < goal_sfx_max_wait:
		await get_tree().process_frame
		elapsed += get_process_delta_time()


# ═══════════════════════════════ UI

## offer_title を true にすると、ALL CLEAR に「RETURN TO TITLE」を出す。
## ED とクレジットまで見終えた最後の1回だけ。ゴール直後の
## ALL CLEAR に出すと、そこで押して ED を飛ばしてしまう
func _show_clear(clear_time: float, is_last: bool, test_end := false,
		offer_title := false) -> void:
	_clear_overlay_hide()
	_clear_overlay = CanvasLayer.new()
	_clear_overlay.layer = 64
	add_child(_clear_overlay)

	var back := ColorRect.new()
	back.color = Color(0.05, 0.06, 0.09, 0.55)
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	_clear_overlay.add_child(back)

	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 14)
	_clear_overlay.add_child(box)

	if test_end:
		_add_label(box, "THANKS FOR PLAYTESTING!", 46, Color(1.0, 0.92, 0.4))
		return

	if _in_tutorial:
		# 番号を持たない面なので「STAGE 0 CLEAR」にはしない。
		# ランキングも無いので出さない
		_add_label(box, "TUTORIAL CLEAR", 52, Color(1.0, 0.92, 0.4))
		_add_label(box, "TIME  %.2f    FALLS  %d" % [clear_time, _fall_count],
			28, Color(0.9, 0.94, 1.0))
		return

	if is_last:
		_add_label(box, "ALL CLEAR", 64, Color(1.0, 0.92, 0.4))
		_add_label(box, "TIME  %.2f" % clear_time, 30, Color(0.9, 0.94, 1.0))
		_add_label(box, "FALLS  %d    %s" % [_total_falls, Settings.DIFFICULTY_NAMES[_run_easiest]],
			26, Color(0.9, 0.94, 1.0))
		if offer_title:
			# ED とクレジットまで見終えた画面。ここで行き止まりにしないよう、
			# タイトルへ戻る道を出す。ESC のポーズからも戻れる（_all_cleared）
			var back_btn := _add_pause_button(box, "RETURN TO TITLE", _return_to_title)
			back_btn.call_deferred("grab_focus")
			_add_label(box, "[R / △] RETRY", 20, Color(0.65, 0.7, 0.8))
		else:
			_add_label(box, "[R / △] RETRY  /  [F2] STAGE SELECT", 20, Color(0.65, 0.7, 0.8))
	else:
		_add_label(box, "STAGE %d CLEAR" % (_index + 1), 52, Color(1.0, 0.92, 0.4))
		_add_label(box, "TIME  %.2f    FALLS  %d    %s"
			% [clear_time, _fall_count, Settings.DIFFICULTY_NAMES[_stage_easiest]],
			28, Color(0.9, 0.94, 1.0))

	_show_stage_ranking(_clear_overlay, _index)


## クリアしたステージのランキング(1〜10位)を左上にテキストで出す
func _show_stage_ranking(overlay: CanvasLayer, stage_index: int) -> void:
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_TOP_LEFT)
	box.offset_left = 24
	box.offset_top = 24
	box.add_theme_constant_override("separation", 2)
	overlay.add_child(box)

	var title := Label.new()
	title.text = "STAGE %d RANKING" % (stage_index + 1)
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", Color(1.0, 0.92, 0.4))
	box.add_child(title)

	var status := Label.new()
	status.text = "Loading..."
	status.add_theme_font_size_override("font_size", 14)
	status.add_theme_color_override("font_color", Color(0.8, 0.85, 0.95))
	box.add_child(status)

	var board := "stage%02d" % (stage_index + 1)
	var sw_result: Dictionary = await SilentWolf.Scores.get_scores(10, board).sw_get_scores_complete
	if not is_instance_valid(box):
		return          # 待っている間にクリア画面が閉じられた

	if not sw_result.get("success", false):
		status.text = "Failed to load"
		return
	var scores: Array = sw_result.get("scores", [])
	if scores.is_empty():
		status.text = "No records yet"
		return

	# タイム(秒)なので短いほど上位
	scores.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.score < b.score)
	status.queue_free()
	var font_size := int(Settings.ranking_font_size)
	for i in range(scores.size()):
		var s: Dictionary = scores[i]
		var line := Label.new()
		line.add_theme_font_size_override("font_size", font_size)
		line.add_theme_color_override("font_color", _rank_color(i + 1, scores.size()))
		line.text = "%2d. %s  %.2fs" % [i + 1, str(s.get("player_name", "?")), float(s.get("score", 0.0))]
		var tag := Settings.difficulty_tag(s.get("metadata"))
		if tag != "":
			line.text += "  " + tag
		box.add_child(line)


## 1位: 黄色、2位: 水色、それ以降は水色から白へ順にグラデーションする
func _rank_color(rank: int, total: int) -> Color:
	if rank <= 1:
		return Color(1.0, 0.92, 0.4)
	var mizuiro := Color(0.6, 0.9, 1.0)
	var span := maxf(float(maxi(total, 2) - 2), 1.0)
	var t := clampf(float(rank - 2) / span, 0.0, 1.0)
	return mizuiro.lerp(Color.WHITE, t)


func _clear_overlay_hide() -> void:
	if _clear_overlay:
		_clear_overlay.queue_free()
		_clear_overlay = null


func _build_select_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 100                     # チューナー(128)より下
	add_child(layer)

	_select = PanelContainer.new()
	_select.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_select.position = Vector2(12, 12)
	layer.add_child(_select)

	# 10件並ぶと画面に収まらないことがあるのでスクロールさせる
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(260, minf(560.0, 40.0 + stages.size() * 34.0))
	_select.add_child(scroll)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 2)
	scroll.add_child(box)
	_add_label(box, "STAGE SELECT  [F2]", 13, Color(0.55, 0.85, 1.0))
	_add_hint(box, "[F1] TUNER    [F3] CLEAR THIS STAGE")
	_add_hint(box, "[F4] GRID (250px)    [F6] EVENT SELECT")
	_add_hint(box, "[R] RETRY    1-9 / 0 TO JUMP TO STAGE")

	for i in stages.size():
		var b := Button.new()
		b.text = "%d." % (i + 1)          # 読み込み後に名前を入れ直す
		b.pressed.connect(load_stage.bind(i, false))
		box.add_child(b)
	_select.visible = false


## ボタンの表示名を、実際に読み込んだステージ名で更新する
func _refresh_select_ui() -> void:
	if _select == null:
		return
	var box := _select.get_child(0).get_child(0)
	var buttons: Array[Button] = []
	for c in box.get_children():
		if c is Button:
			buttons.append(c as Button)
	for i in buttons.size():
		var label := "%d." % (i + 1)
		if i == _index and _stage:
			label += " " + _stage.get_display_name() + "   ←"
		elif i < stages.size():
			var packed := stages[i]
			label += " " + packed.resource_path.get_file().get_basename()
		buttons[i].text = label


# ═══════════════════════════════ イベントセレクト（デバッグ）

## 確認できるイベントを、実際の繋がりから集める。
##
## ディレクトリを走査すると「.tres は在るがどのステージからも指されていない」
## 食い違いを見落とすので、Game の opening/ending と各ステージの intro/outro を
## そのまま並べる。ステージは読み込みが重いので、F6 を初めて押したときだけ走らせる
func _collect_events() -> void:
	_events.clear()
	if opening:
		_events.append({"key": "OP", "data": opening})
	for i in stages.size():
		var node := stages[i].instantiate()
		var st := node as Stage
		if st:
			if st.intro:
				_events.append({"key": "%2d intro" % (i + 1), "data": st.intro})
			if st.outro:
				_events.append({"key": "%2d outro" % (i + 1), "data": st.outro})
		node.free()
	if ending:
		_events.append({"key": "ED", "data": ending})


func _toggle_event_ui() -> void:
	if _event_panel == null:
		_collect_events()
		_build_event_ui()
		_event_panel.visible = true
		return
	_event_panel.visible = not _event_panel.visible


func _build_event_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 100                     # チューナー(128)より下
	add_child(layer)

	_event_panel = PanelContainer.new()
	# ステージセレクト（左上）とぶつからないよう右上に置く
	_event_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_event_panel.position = Vector2(-272, 12)
	layer.add_child(_event_panel)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(260, minf(620.0, 80.0 + _events.size() * 28.0))
	_event_panel.add_child(scroll)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 2)
	scroll.add_child(box)
	_add_label(box, "EVENT SELECT  [F6]", 13, Color(1.0, 0.85, 0.45))
	_add_hint(box, "[F9] 演出メモ  [SPACE] 送り  [ENTER] スキップ")

	var all := Button.new()
	all.text = "▶ ALL (%d)  通し再生" % _events.size()
	all.pressed.connect(_play_all_events)
	box.add_child(all)

	if credits:
		var cr := Button.new()
		cr.text = "▶ CREDITS (%d)  クレジット" % credits.entries.size()
		cr.pressed.connect(_play_credits_debug)
		box.add_child(cr)

	# 通し再生中はパネルを隠すので、進み具合は別の帯で出す
	var progress_box := PanelContainer.new()
	progress_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	progress_box.position = Vector2(-140, 8)
	progress_box.custom_minimum_size.x = 280
	progress_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	progress_box.visible = false
	layer.add_child(progress_box)

	_event_progress = Label.new()
	_event_progress.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_event_progress.add_theme_font_size_override("font_size", 16)
	_event_progress.add_theme_color_override("font_color", Color(1.0, 0.85, 0.45))
	progress_box.add_child(_event_progress)

	for i in _events.size():
		var b := Button.new()
		var data: CutsceneData = _events[i]["data"]
		b.text = "%s  (%d)  %s" % [_events[i]["key"], data.lines.size(),
			data.resource_path.get_file().get_basename()]
		b.pressed.connect(_play_event.bind(i))
		box.add_child(b)


func _play_event(index: int) -> void:
	if index < 0 or index >= _events.size() or cutscene == null:
		return
	_event_panel.visible = false
	print("[Game] イベント確認 %s -> %s" % [_events[index]["key"],
		(_events[index]["data"] as CutsceneData).resource_path])
	_stop_stage_bgm()
	await cutscene.play(_events[index]["data"])
	_event_panel.visible = true


## クレジットだけを確認する（F6 → CREDITS）
func _play_credits_debug() -> void:
	if _event_panel == null:
		return
	_event_panel.visible = false
	await play_credits()
	if _event_panel and is_instance_valid(_event_panel):
		_event_panel.visible = true


## OP → 各面の前後 → ED を順に流す。ESC で降りる
func _play_all_events() -> void:
	if cutscene == null or _playing_all:
		return
	_playing_all = true
	_event_panel.visible = false
	var bar := _event_progress.get_parent() as Control
	# 会話の枠より上に出したいので、Cutscene が pause する前に出しておく
	bar.visible = true
	for i in _events.size():
		if not _playing_all:
			break
		_event_progress.text = "%d/%d  %s" % [i + 1, _events.size(), _events[i]["key"]]
		_stop_stage_bgm()
		await cutscene.play(_events[i]["data"])
	_playing_all = false
	bar.visible = false
	_event_panel.visible = true


## セレクトパネルに出す操作の手引き
func _add_hint(parent: Node, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 11)
	label.add_theme_color_override("font_color", Color(0.62, 0.67, 0.74))
	parent.add_child(label)


# ═══════════════════════════════ ポーズメニュー

## ESC で開く。ツリーごと止めるので、クリアタイム（物理ステップの積算）も止まる
func _open_pause_menu() -> void:
	if _pause_overlay or _respawning:
		return
	# 全面クリア後は _advancing が立ったまま止まる。
	# そこでもポーズを開けないと、タイトルへ戻る道が無くなる
	if _advancing and not _all_cleared:
		return
	if cutscene and cutscene.visible:
		return          # イベント中は送りの ESC と取り合いになるので出さない

	_pause_overlay = CanvasLayer.new()
	_pause_overlay.layer = 72          # クリア表示(64)より上、チューナー(128)より下
	# ツリーを止めても操作できるようにする
	_pause_overlay.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_pause_overlay)

	var back := ColorRect.new()
	back.color = Color(0.05, 0.06, 0.09, 0.7)
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pause_overlay.add_child(back)

	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 18)
	_pause_overlay.add_child(box)

	_add_label(box, "PAUSED", 52, Color(1.0, 0.92, 0.4))
	# ESC でも閉じられるようにショートカットを持たせる。ツリーが止まっている間は
	# Game 側の _unhandled_input が動かないので、ボタン自身に持たせるのが確実。
	# ui_cancel は ESC とコントローラーの ○、pogo_menu は OPTIONS
	var resume := _add_pause_button(box, "RESUME", _close_pause_menu)
	var shortcut := Shortcut.new()
	var cancel := InputEventAction.new()
	cancel.action = &"ui_cancel"
	cancel.pressed = true
	var menu := InputEventAction.new()
	menu.action = &"pogo_menu"
	menu.pressed = true
	shortcut.events = [cancel, menu]
	resume.shortcut = shortcut
	_add_pause_button(box, "SAVE", _save_from_pause)
	_add_pause_button(box, "RETURN TO TITLE", _return_to_title)
	_add_pause_button(box, "QUIT GAME", _quit_game)
	# チュートリアルは難易度を見ない。ゴールしたあとは変えても意味がない
	if not _in_tutorial and not _advancing:
		_add_difficulty_row(box)

	_pause_note = Label.new()
	_pause_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pause_note.add_theme_font_size_override("font_size", 20)
	_pause_note.add_theme_color_override("font_color", Color(0.75, 0.85, 1.0))
	box.add_child(_pause_note)

	resume.grab_focus()

	get_tree().paused = true


## ポーズ画面の下の、難易度を選ぶ3つのボタン。変えるのはこのステージの中だけ
func _add_difficulty_row(parent: Node) -> void:
	var head := Label.new()
	head.text = "DIFFICULTY  (THIS STAGE ONLY)"
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	head.add_theme_font_size_override("font_size", 20)
	head.add_theme_color_override("font_color", Color(0.75, 0.85, 1.0))
	parent.add_child(head)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 6)
	parent.add_child(row)
	var group := ButtonGroup.new()
	for i in Settings.DIFFICULTY_NAMES.size():
		var b := Button.new()
		b.text = Settings.DIFFICULTY_NAMES[i]
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = i == _stage_difficulty
		b.custom_minimum_size = Vector2(116, 48)
		b.add_theme_font_size_override("font_size", 22)
		# 選んでいるものが分かるように、押された状態の文字を見出しの色にする（OPTIONS と同じ）
		b.add_theme_color_override("font_pressed_color", Color(1.0, 0.86, 0.3))
		b.add_theme_color_override("font_hover_pressed_color", Color(1.0, 0.9, 0.45))
		b.pressed.connect(func() -> void:
			_set_stage_difficulty(i)
			_update_giveup_hint()
			_set_pause_note("このステージは %s で遊びます（次のステージで OPTIONS の設定に戻ります）"
				% Settings.DIFFICULTY_NAMES[i]))
		row.add_child(b)

	_giveup_hint = Label.new()
	_giveup_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_giveup_hint.add_theme_font_size_override("font_size", 18)
	_giveup_hint.add_theme_color_override("font_color", Color(0.55, 0.95, 0.6))
	parent.add_child(_giveup_hint)
	_update_giveup_hint()


## ポーズ画面の、G（ギブアップ）の案内。EASY のときだけ出す
func _update_giveup_hint() -> void:
	if _giveup_hint == null or not is_instance_valid(_giveup_hint):
		return
	_giveup_hint.visible = _stage_difficulty == Settings.Difficulty.EASY
	if OS.is_debug_build():
		_giveup_hint.text = "[G] 次の復帰地点へ飛ぶ（デバッグ中は何度でも）"
	else:
		var left := maxi(GIVEUP_LIMIT - _giveup_used, 0)
		_giveup_hint.text = "[G] 次の復帰地点へ飛ぶ（このステージであと %d 回）" % left


func _add_pause_button(parent: Node, text: String, callback: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(360, 56)
	b.add_theme_font_size_override("font_size", 26)
	b.pressed.connect(callback)
	parent.add_child(b)
	return b


## ポーズメニューからの手動セーブ。ステージの途中の状態は持たないので、
## 「今のステージの頭から」として書く。次に CONTINUE すると
## このステージを最初からやり直すことになる
func _save_from_pause() -> void:
	if _write_save(_index):
		_set_pause_note("SAVED  —  STAGE %d の頭から再開できます" % (_index + 1))
	elif _in_tutorial:
		_set_pause_note("チュートリアルは保存しません（クリアすると本編が始まります）")
	else:
		_set_pause_note("テスト用の設定が入っているので保存しません")


func _set_pause_note(text: String) -> void:
	if _pause_note:
		_pause_note.text = text


## ESC のメニューからゲームを終了する。
## 進行は各ステージの終わりに自動で書いているので、ここでは書かない。
## 途中まで進めたぶんを残したければ、先に SAVE を押してもらう
func _quit_game() -> void:
	get_tree().paused = false      # 終了処理の途中でツリーを止めたままにしない
	get_tree().quit()


func _close_pause_menu() -> void:
	if _pause_overlay == null:
		return
	_pause_overlay.queue_free()
	_pause_overlay = null
	_pause_note = null
	_giveup_hint = null
	get_tree().paused = false


func _return_to_title() -> void:
	_close_pause_menu()
	get_tree().change_scene_to_file(TITLE_SCENE)


func _add_label(parent: Node, text: String, size: int, color: Color) -> void:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	parent.add_child(label)
