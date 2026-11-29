shader_type canvas_item;
//
// ステージの色調補正（スクリーンフィルター）。
//
// Main の ScreenFilterRect（画面を覆う ColorRect）に掛ける。そのノードは StageHost の
// すぐ後ろ・Player より前に置いてあるので、この時点の画面＝背景とステージだけになる。
// プレイヤー・イベント・UI はこのあとに描かれるので色が変わらない。
//
// 値は ScreenFilter（.tres）から ScreenFilterRect が流し込む。
//

uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;

uniform vec4 shadow_color : source_color = vec4(0.22, 0.13, 0.32, 1.0);
uniform vec4 midtone_color : source_color = vec4(0.50, 0.36, 0.58, 1.0);
uniform vec4 highlight_color : source_color = vec4(1.0, 0.72, 0.62, 1.0);
uniform float tone_strength = 0.65;
uniform float saturation = 0.85;
uniform float contrast = 1.05;
uniform float brightness = -0.03;
uniform vec4 tint : source_color = vec4(1.0);
uniform float vignette = 0.25;
uniform vec4 vignette_color : source_color = vec4(0.12, 0.05, 0.16, 1.0);
// 「補正しない」印とみなす画面の透明度の上限（outline_unfiltered.gdshader）
uniform float unfiltered_cutoff = 0.6;

float luma(vec3 c) {
	return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

void fragment() {
	vec4 src = texture(screen_tex, SCREEN_UV);
	vec3 c = src.rgb;
	// 画面の透明度が低い所は「補正しない」印（地形の縁取りの線。outline_unfiltered.gdshader が
	// 透明度 0 にする）。ほかの所は透明度 1。線の上に絵が重なると透明度が戻る
	// （ScreenFilterRect が画面を transparent_bg にしているので書き換わる）。
	// 少し透けた絵が重なった所で元の色を少しだけ残すと線がうっすら浮くので、
	// 透明度 unfiltered_cutoff 以上は印なしとみなす
	float keep = clamp(1.0 - src.a / unfiltered_cutoff, 0.0, 1.0);
	vec3 original = c;
	// 1.0 を超える明るさ（熱い板などの発光）はグレアに使うので、補正のあとで足し戻す
	vec3 over = max(c - vec3(1.0), vec3(0.0));
	c = min(c, vec3(1.0));

	float l = luma(c);
	// 鮮やかさ → コントラスト → 明るさ
	c = mix(vec3(l), c, saturation);
	c = (c - 0.5) * contrast + 0.5 + brightness;
	c = max(c, vec3(0.0));

	// 明るさで3色（暗部・中間・明部）の間の色を選び、明るさはそのままに色だけを寄せる。
	// 画面はリニア（hdr_2d）なので、見た目の明るさに直してから位置を決める
	l = luma(c);
	float lp = pow(clamp(l, 0.0, 1.0), 1.0 / 2.2);
	vec3 grad = lp < 0.5
		? mix(shadow_color.rgb, midtone_color.rgb, lp * 2.0)
		: mix(midtone_color.rgb, highlight_color.rgb, lp * 2.0 - 1.0);
	vec3 toned = grad * (l / max(luma(grad), 0.001));
	c = mix(c, toned, tone_strength);

	c *= tint.rgb;

	// 周辺減光
	vec2 d = SCREEN_UV - 0.5;
	float v = smoothstep(0.35, 0.85, length(d * vec2(1.0, 0.75)) * 1.4);
	c = mix(c, vignette_color.rgb * c * 1.5, v * vignette);

	COLOR = vec4(mix(c + over, original, keep), 1.0);
}
