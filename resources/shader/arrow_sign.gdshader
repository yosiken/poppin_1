shader_type canvas_item;
//
// 矢印の看板（電光掲示板ふう）。
//
// 矢印の形の Polygon2D（TerrainSprite）に貼る。中身を LED の点の並びにして、
// 「>」の形の光の帯を、矢印の先の方向へ順に流す。高速道路の電光掲示板のような見た目。
//
// 向きはノードのローカル座標の +X（矢印の先が +X 側にある形で描く）。
// 回転・傾き・左右反転はノードの transform で付ければ、流れる向きもそれについてくる。
// 点の間隔はワールドの px で決めるので、ノードを縦横別々に拡大しても点は丸いまま。
//
// 光っている点は 1.0 を超える明るさにしてあり、画面のグレアで少しにじむ。
//
// 名前について: canvas_item の組み込み（UV / COLOR / TIME など）は全て大文字なので、
// ここで宣言するものは全て小文字にしてある
//

// 地の板の色（点の無い所）
uniform vec4 panel_color : source_color = vec4(0.03, 0.035, 0.05, 1.0);
// 消えている点の色
uniform vec4 off_color : source_color = vec4(0.16, 0.1, 0.04, 1.0);
// 光っている点の色。帯の先頭 → 帯の後ろ へ変わる
uniform vec4 head_color : source_color = vec4(1.0, 0.85, 0.3, 1.0);
uniform vec4 tail_color : source_color = vec4(1.0, 0.38, 0.05, 1.0);
// 光っている点の明るさ。1 を超えた分がグレアでにじむ
uniform float emission = 1.8;
// 点の間隔 (px)
uniform float pitch = 9.0;
// 点の大きさ（間隔に対する直径の割合）
uniform float dot_size = 0.72;
// 「>」の帯の間隔 (px)
uniform float spacing = 70.0;
// 帯の太さ（間隔に対する割合）
uniform float band = 0.42;
// 「>」の開き具合。大きいほど鋭い。0 で縦の帯
uniform float slope = 0.75;
// 流れる速さ (px/秒)
uniform float speed = 90.0;
// 矢印の中心線の高さ（ローカル座標の Y）。「>」の折れ目がここに来る
uniform float center_y = 0.0;

varying vec2 lp;

void vertex() {
	// ローカル座標をノードの拡大率でワールドの px に直す（向きはローカルのまま）
	vec2 sc = vec2(length(MODEL_MATRIX[0].xy), length(MODEL_MATRIX[1].xy));
	lp = VERTEX * sc;
}

void fragment() {
	// 点の並び。どの点に入っているかと、点の中での位置
	vec2 cell = floor(lp / pitch);
	vec2 dot_center = (cell + 0.5) * pitch;
	float r = length(lp - dot_center) / pitch;
	float in_dot = 1.0 - smoothstep(dot_size * 0.5 - 0.06, dot_size * 0.5, r);

	// 点の中心で「>」の帯に入っているかを決める（点ごとに丸ごと点く）
	// 中心線から離れるほど後ろへ下げると「>」になる（中心が先に出る）
	float c = dot_center.x + abs(dot_center.y - center_y) * slope;
	float ph = fract((c - TIME * speed) / spacing);
	// ph は矢印の先へ向かって 0 → 1 と増え、1 の手前 band ぶんが帯（1 に近いほど先頭）
	float lit = 1.0 - step(band, 1.0 - ph);
	float k = clamp((1.0 - ph) / max(band, 0.001), 0.0, 1.0);   // 0 = 先頭, 1 = 最後尾
	vec3 on = mix(head_color.rgb, tail_color.rgb, k) * mix(emission, emission * 0.45, k);

	vec3 led = mix(off_color.rgb, on, lit);
	COLOR = vec4(mix(panel_color.rgb, led, in_dot), 1.0);
}
