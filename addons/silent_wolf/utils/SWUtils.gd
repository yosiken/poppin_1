extends Node

const SWLogger = preload("res://addons/silent_wolf/utils/SWLogger.gd")

static func get_timestamp() -> int:
	var unix_time: float = Time.get_unix_time_from_system()
	var unix_time_int: int = unix_time
	var timestamp = round((unix_time - unix_time_int) * 1000.0)
	return timestamp


static func check_http_response(response_code, headers, body):
	SWLogger.debug("response code: " + str(response_code))
	SWLogger.debug("response headers: " + str(headers))
	SWLogger.debug("response body: " + str(body.get_string_from_utf8()))

	var check_ok = true
	if response_code == 0:
		no_connection_error()
		# Popping で変更: 元は false を返して、結果のシグナルを出さずに終わっていた。
		# 呼び出し側は結果を await しているので、つながらないと永遠に待ち続ける
		# （ランキングが "Loading..." のまま）。true を返して先へ進め、
		# 空の本文を parse_json_body が失敗の結果にする
	elif response_code == 403:
		forbidden_error()
	return check_ok


## Popping で追加: レスポンスの本文を JSON として読む。
## サーバーが落ちていると 502 などで HTML や空の本文が返り、JSON として読めない（null になる）。
## そのまま build_result(json_body: Dictionary) に渡すと型エラーで止まるので、
## 読めなかったときは失敗の結果（success = false）として返す。
## 呼び出し側は success を見てから中身を読むので、これで「読み込み失敗」として扱われる
static func parse_json_body(response_code, body: PackedByteArray) -> Dictionary:
	# JSON.parse_string は失敗するとエンジンのエラーを出すので、JSON を作って読む
	var json := JSON.new()
	if json.parse(body.get_string_from_utf8()) == OK and json.data is Dictionary:
		return json.data
	# 失敗の記録は呼び出し側が error として残すので、ここでは出さない
	if response_code == 0:
		return {"success": false, "error": "Could not connect to the SilentWolf backend"}
	return {"success": false,
		"error": "SilentWolf backend returned a non-JSON response (HTTP " + str(response_code) + ")"}


static func no_connection_error():
	SWLogger.error("Godot couldn't connect to the SilentWolf backend. There are several reasons why this might happen. See https://silentwolf.com/troubleshooting for more details. If the problem persists you can reach out to us: https://silentwolf.com/contact")


static func forbidden_error():
	SWLogger.error("You are not authorized to call the SilentWolf API - check your API key configuration or contact us: https://silentwolf.com/contact")


static func obfuscate_string(string: String) -> String:
	return string.replace(".", "*")
