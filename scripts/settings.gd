extends Node
##
## ゲーム全体の設定。オートロード（Settings）として常駐する。
##
## オプション画面から編集し、SAVE_PATH に保存する。
## BGM/SE/ボイスの音量は AudioServer の "BGM"/"SE"/"VOICE" バスへそのまま反映する
## （default_bus_layout.tres で用意してある）。
##
## SilentWolf（オンラインランキング）の設定もここでまとめて行う。
## APIキーはSilentWolf側の設計上クライアントに埋め込む前提のものなので、
## ここに直書きしている（サーバー側の秘密鍵ではない）
##

const SAVE_PATH := "user://settings_v2.cfg"

## 使わなくなった旧セーブ。引き継がずに消す。
## 名前を変えるときは、古い名前をここへ足してから SAVE_PATH を変えること
const OBSOLETE_SAVE_PATHS: PackedStringArray = ["user://settings.cfg"]

## バス音量を 0 にしたとき、-INF ではなくこの dB を下限にする
const MIN_DB := -80.0

## 名前を入力しなかった人に割り当てる名前の頭。
## ランキングで全員が同じ名前にならないよう、初回起動時に3桁の番号を付ける
const DEFAULT_NAME := "Player"

const SW_API_KEY := "FfnXkXz7uK3FI3yyltIRL44CGmyUE6R57hVHYVEx"
const SW_GAME_ID := "popping1"

var bgm_volume := 0.5:
	set(value):
		bgm_volume = clampf(value, 0.0, 1.0)
		_apply_bus_volume("BGM", bgm_volume)
		_queue_save()

var se_volume := 0.8:
	set(value):
		se_volume = clampf(value, 0.0, 1.0)
		_apply_bus_volume("SE", se_volume)
		_queue_save()

## ボイスの量。OPTIONS の VOICE で選ぶ
##   CHATTY … たくさん。プレイ中のリアクションを全部鳴らす
##   NORMAL … ふつう。ゴールや記憶などの節目だけ。何度も起きる場面はほぼ黙る
##            （場面ごとの確率は VoiceSet の normal_chance / normal_cooldown）
##   OFF    … 鳴らさない。イベントの声も消え、文字送りの音に戻る
## 音量 0 とは別物。0 にするとイベントのコマが無音になるが、OFF なら文字送りの音が鳴る
enum VoiceMode { CHATTY, NORMAL, OFF }

var voice_mode := VoiceMode.CHATTY:
	set(value):
		voice_mode = clampi(value, VoiceMode.CHATTY, VoiceMode.OFF) as VoiceMode
		_queue_save()

## プレイ中のボイス（Voice）の音量。「声だけ切りたい・上げたい」に応える
var voice_volume := 0.8:
	set(value):
		voice_volume = clampf(value, 0.0, 1.0)
		_apply_bus_volume("VOICE", voice_volume)
		_queue_save()

## 難易度。OPTIONS の DIFFICULTY で選ぶ。違いは落ちたときの戻り先だけ
##   EASY   … ふつうの復帰地点に加えて、EASY 用の復帰地点（RecoveryPoint.easy_only）も使う
##   NORMAL … ふつうの復帰地点だけ
##   HARD   … 復帰地点を使わない。落ちるといつも開始位置へ戻る
## ポーズ画面でも変えられるが、そちらはそのステージの中だけ（Game が持つ）。
## 次のステージに進むと、ここで選んだ難易度に戻る
enum Difficulty { EASY, NORMAL, HARD }

## 画面に出す名前（Difficulty の並び順）
const DIFFICULTY_NAMES: PackedStringArray = ["EASY", "NORMAL", "HARD"]

var difficulty := Difficulty.NORMAL:
	set(value):
		difficulty = clampi(value, Difficulty.EASY, Difficulty.HARD) as Difficulty
		_queue_save()


## ランキングの記録（metadata）に入っている難易度を、行に添える印にする。
## NORMAL と、難易度を入れる前の記録は印を付けない（空文字）
static func difficulty_tag(metadata: Variant) -> String:
	if metadata is Dictionary:
		var d := str((metadata as Dictionary).get("difficulty", ""))
		if d == "EASY" or d == "HARD":
			return d
	return ""

## デモ（オープニング・ステージ冒頭イベント）を飛ばす開発者用の隠しスイッチ。
## 有効な間はスコアをオンラインランキングへ送信しない（テストデータで汚さないため）。
##
## Title の画面からは操作できない（意図的）。以前はタイトル画面自体も
## スキップしていたが、一度ONにすると戻す手段（オプション画面）へ二度と
## たどり着けなくなる事故が実際に起きたため、その効果は撤去した。
## 有効にしたいときは user://settings.cfg を直接編集するか、
## リモートデバッガでこの変数を書き換えること
var test_mode := false

## オンラインランキングに載せるプレイヤー名
var player_name := DEFAULT_NAME:
	set(value):
		player_name = value
		_queue_save()

## ランキング表示(各順位の行)の文字サイズ (px)
var ranking_font_size := 14.0:
	set(value):
		ranking_font_size = clampf(value, 10.0, 32.0)
		_queue_save()

## リプレイ再生画面への受け渡し用（保存はしない、シーン切り替えを挟むための一時受け渡し）。
## -1 なら再生するものが無い
var pending_replay_stage_index := -1
var pending_replay_data: Dictionary = {}


## 読み込みが終わるまでは保存しない。起動時に既定値で上書きしてしまわないため
var _loading := true
var _save_queued := false


func _ready() -> void:
	SilentWolf.configure({
		"api_key": SW_API_KEY,
		"game_id": SW_GAME_ID,
		"log_level": 0,
	})
	_discard_obsolete_saves()
	_load()
	_loading = false
	_ensure_player_name()


## 名前が未設定なら "Player000" のように番号を振って保存する。
## 一度決めたらセーブに残るので、次回以降は振り直さない
func _ensure_player_name() -> void:
	if player_name.strip_edges() != "" and player_name != DEFAULT_NAME:
		return
	player_name = "%s%03d" % [DEFAULT_NAME, randi() % 1000]
	print("[Settings] プレイヤー名を自動設定: ", player_name)


## 旧セーブを消す。引き継ぎはしないので、残しておくとディスク上のゴミになる
func _discard_obsolete_saves() -> void:
	for path in OBSOLETE_SAVE_PATHS:
		if not FileAccess.file_exists(path):
			continue
		var err := DirAccess.remove_absolute(path)
		if err == OK:
			print("[Settings] 旧セーブを削除: ", path)
		else:
			push_warning("Settings: 旧セーブの削除に失敗 (%s): %s" % [path, error_string(err)])


## 値が変わるたびに保存を予約する。
## 以前はオプション画面の「戻る」を押したときだけ保存していたため、
## 音量を変えてからその画面のままゲームを終了すると設定が消えていた
func _queue_save() -> void:
	if _loading or _save_queued:
		return
	_save_queued = true
	# スライダーのドラッグ中に毎フレーム書き込まないよう1フレーム分をまとめる
	_flush_save.call_deferred()


func _flush_save() -> void:
	_save_queued = false
	save()


func save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("audio", "bgm_volume", bgm_volume)
	cfg.set_value("audio", "se_volume", se_volume)
	cfg.set_value("audio", "voice_volume", voice_volume)
	cfg.set_value("audio", "voice_mode", int(voice_mode))
	cfg.set_value("game", "difficulty", int(difficulty))
	cfg.set_value("debug", "test_mode", test_mode)
	cfg.set_value("profile", "player_name", player_name)
	cfg.set_value("ui", "ranking_font_size", ranking_font_size)
	var err := cfg.save(SAVE_PATH)
	if err != OK:
		# 再現しない環境依存の保存失敗をログに残す（書き込み権限など）
		push_warning("Settings: 設定の保存に失敗しました (%s): %s"
			% [ProjectSettings.globalize_path(SAVE_PATH), error_string(err)])


func _load() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) == OK:
		bgm_volume = cfg.get_value("audio", "bgm_volume", bgm_volume)
		se_volume = cfg.get_value("audio", "se_volume", se_volume)
		voice_volume = cfg.get_value("audio", "voice_volume", voice_volume)
		voice_mode = int(cfg.get_value("audio", "voice_mode", int(voice_mode))) as VoiceMode
		difficulty = int(cfg.get_value("game", "difficulty", int(difficulty))) as Difficulty
		test_mode = cfg.get_value("debug", "test_mode", test_mode)
		player_name = cfg.get_value("profile", "player_name", player_name)
		ranking_font_size = cfg.get_value("ui", "ranking_font_size", ranking_font_size)
	else:
		# セーブが無くても既定音量をバスへ反映する
		_apply_bus_volume("BGM", bgm_volume)
		_apply_bus_volume("SE", se_volume)
		_apply_bus_volume("VOICE", voice_volume)


func _apply_bus_volume(bus_name: String, linear: float) -> void:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx == -1:
		return
	var db := MIN_DB if linear <= 0.0001 else linear_to_db(linear)
	AudioServer.set_bus_volume_db(idx, db)
