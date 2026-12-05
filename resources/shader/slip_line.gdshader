shader_type canvas_item;
//
// 滑る面の線（TerrainSprite が引く Line2D）。氷の結晶のようなボロノイ模様にする。
//
//   - 模様はワールド座標で敷く。線ごとに貼り直さないので、隣の線と柄が繋がる
//   - セルごとに明るさを少し変え、セルの境目を明るい線にする（結晶の割れ目）
//   - 境目と線の縁は 1.0 を超える明るさにして、画面のグレア（Main の Glare）を少し拾わせる
//   - 点はゆっくり動かして、模様がじわじわ揺れるようにする
//
// 色は Line2D の default_color（TerrainSprite の slip_color）から取る。
// 線の幅方向の位置は UV.y（0〜1）。TerrainSprite が LINE_TEXTURE_STRETCH にして渡している。
//

// セルの大きさ（ワールド px）
uniform float cell_size : hint_range(2.0, 80.0) = 11.0;
// 点の動く速さ
uniform float drift_speed : hint_range(0.0, 2.0) = 0.35;
// 境目の線の太さ（セルの大きさに対する割合）
uniform float border_width : hint_range(0.0, 0.5) = 0.09;
// セルごとの明るさのばらつき
uniform float cell_variation : hint_range(0.0, 1.0) = 0.35;
// 境目の色（明るい水色）
uniform vec4 border_color : source_color = vec4(0.85, 0.97, 1.0, 1.0);
// 線の上下の縁を明るくする幅（UV.y で 0〜0.5）
uniform float rim_width : hint_range(0.0, 0.5) = 0.18;
// 発光。境目と縁を 1.0 を超える明るさにする量。0 で光らない（グレアが掛からない）
uniform float emission : hint_range(0.0, 3.0) = 1.0;

varying vec2 world_pos;

vec2 hash2(vec2 p) {
	p = vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)));
	return fract(sin(p) * 43758.5453);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	vec2 p = world_pos / cell_size;
	vec2 ip = floor(p);
	vec2 fp = p - ip;

	// いちばん近い点（f1）と2番目に近い点（f2）。境目は f2 - f1 が小さい所
	float f1 = 8.0;
	float f2 = 8.0;
	vec2 nearest = vec2(0.0);
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 g = vec2(float(x), float(y));
			vec2 h = hash2(ip + g);
			vec2 o = 0.5 + 0.4 * sin(TIME * drift_speed + 6.2831853 * h);
			float d = length(g + o - fp);
			if (d < f1) {
				f2 = f1;
				f1 = d;
				nearest = ip + g;
			} else if (d < f2) {
				f2 = d;
			}
		}
	}
	float border = 1.0 - smoothstep(0.0, border_width, f2 - f1);

	// セルの中：線の色をセルごとに少し明るく・暗く
	float shade = 1.0 + (hash2(nearest).x - 0.5) * 2.0 * cell_variation;
	vec3 col = COLOR.rgb * shade;
	// 中心ほど少し明るい（セルの盛り上がり）
	col *= mix(1.15, 0.85, smoothstep(0.0, 0.7, f1));

	// 線の上下の縁
	float across = abs(UV.y - 0.5) * 2.0;           // 中央 0、縁 1
	float rim = smoothstep(1.0 - rim_width * 2.0, 1.0, across);

	// 境目と縁を明るい色へ寄せ、1.0 を超えた分がグレアになる
	float glow = max(border, rim * 0.8);
	col = mix(col, border_color.rgb, glow * 0.85);
	col *= 1.0 + emission * glow;

	// 縁のぎりぎりはなめらかに消す
	float alpha = 1.0 - smoothstep(0.9, 1.0, across);
	COLOR = vec4(col, COLOR.a * alpha);
}
