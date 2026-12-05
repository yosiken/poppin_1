shader_type canvas_item;
//
// ゴールのアイテムを「逆光のシルエット」にする。
// 何の絵かが分かるとシナリオのネタバレになるので、形だけを見せる。
//
//   - 絵の中は黒く塗りつぶす（body_color）
//   - 絵の外周に白い縁（rim_width）を付ける
//   - さらに外へ、やわらかい光のにじみ（glow_width）を広げる。ゆっくり明滅させる
//   - 絵の内側の縁もほんの少し明るくして、後ろから光が回り込んでいるように見せる
//
// 縁と光は絵の外に描くので、テクスチャの周りに透明な余白が要る。
// Goal（goal.gd）が実行時に1コマを切り出し、余白を足したテクスチャに差し替えてから使う。
//

uniform vec4 body_color : source_color = vec4(0.03, 0.03, 0.05, 1.0);
uniform vec4 rim_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 glow_color : source_color = vec4(1.0, 0.97, 0.88, 1.0);
// 白い縁の太さ（テクスチャのpx）
uniform float rim_width : hint_range(0.0, 6.0) = 2.0;
// 光のにじみが届く距離（テクスチャのpx）。余白より小さくする
uniform float glow_width : hint_range(0.0, 16.0) = 9.0;
// にじみの濃さ
uniform float glow_strength : hint_range(0.0, 1.0) = 0.75;
// 内側の縁の明るさ（0 で真っ黒のまま）
uniform float inner_light : hint_range(0.0, 1.0) = 0.35;
// 明滅の速さ（秒あたりの回数）と幅
uniform float pulse_speed : hint_range(0.0, 4.0) = 0.6;
uniform float pulse_amount : hint_range(0.0, 1.0) = 0.25;

// 発光。白い縁と光のにじみを 1.0 を超える明るさにして、画面のグレアを拾わせる。
// グレアは 1.0 を超えた所だけに掛かる（Main の WorldEnvironment）。0 で光らない
uniform float emission : hint_range(0.0, 4.0) = 1.6;

const int DIRS = 16;

float alpha_at(sampler2D tex, vec2 uv) {
	if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
		return 0.0;
	}
	return texture(tex, uv).a;
}

// uv から半径 r（px）の円周上に、不透明な画素があるか（最大のアルファ）
float ring(sampler2D tex, vec2 uv, vec2 px, float r) {
	float a = 0.0;
	for (int i = 0; i < DIRS; i++) {
		float ang = 6.2831853 * float(i) / float(DIRS);
		a = max(a, alpha_at(tex, uv + vec2(cos(ang), sin(ang)) * px * r));
	}
	return a;
}

void fragment() {
	vec2 px = TEXTURE_PIXEL_SIZE;
	float a = texture(TEXTURE, UV).a;
	float pulse = 1.0 - pulse_amount * 0.5 + pulse_amount * 0.5 * sin(TIME * 6.2831853 * pulse_speed);

	if (a > 0.5) {
		// 絵の中。縁に近いほど少し明るく（光の回り込み）
		float near_edge = 1.0 - min(ring(TEXTURE, UV, px, 1.5), 1.0);
		vec3 c = mix(body_color.rgb, rim_color.rgb, near_edge * inner_light);
		COLOR = vec4(c, a * body_color.a);
	} else {
		// 絵の外。いちばん近い不透明な画素までの距離を、内側から順に測る
		float dist = 999.0;
		for (float r = 1.0; r <= 16.0; r += 1.0) {
			if (r > max(rim_width, glow_width) + 1.0) {
				break;
			}
			if (ring(TEXTURE, UV, px, r) > 0.5) {
				dist = r;
				break;
			}
		}
		if (dist <= rim_width + 0.5) {
			// 白い縁。絵の半透明な端（a）と重ねて、継ぎ目が黒くならないように
			COLOR = vec4(rim_color.rgb * (1.0 + emission * pulse), rim_color.a);
		} else if (dist < 999.0) {
			float t = clamp((dist - rim_width) / max(glow_width - rim_width, 0.001), 0.0, 1.0);
			float g = glow_strength * pulse * (1.0 - t) * (1.0 - t);
			COLOR = vec4(glow_color.rgb * (1.0 + emission * 0.5), glow_color.a * g);
		} else {
			COLOR = vec4(0.0);
		}
	}
}
