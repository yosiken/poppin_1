shader_type canvas_item;
render_mode blend_premul_alpha, unshaded;
//
// イベントの会話で、背景が黒いときに立ち絵の後ろへ当てるスポットライト。
//
// Cutscene（cutscene.gd）が背景の上・立ち絵の下に画面ぴったりの板を1枚置いて、
// これを掛ける。光は足し算で重ね、
// 光の外側は darken のぶんだけ暗くする（舞台の暗がり）。
// 光は2本（左の立ち絵・右の立ち絵）。位置と強さは毎フレーム cutscene.gd が流し込む。
//
//   spot_a / spot_b = (中心の x, 床の y, 強さ 0〜1, 光源の y)   すべて画面のピクセル
//
// 光源は画面の上の外に置き、そこから床へ向かって円すいに広がる。
// 床には楕円の明るいたまりを作る（立ち絵の足元。たいていウインドウに半分隠れる）。
//
// 画面は hdr_2d（リニア）なので、少しの値でもかなり明るく見える。
// 1.0 を超えるとグレアが掛かるので、足しても 1 を超えない強さにしてある
//

uniform vec2 screen_size = vec2(1920.0, 1080.0);
uniform vec4 spot_a = vec4(0.0);
uniform vec4 spot_b = vec4(0.0);
// 光の当たっていない所を暗くする強さ（0 で暗くしない、1 で真っ黒）。cutscene.gd が流し込む
uniform float darken = 0.0;

// 光の色
uniform vec4 light_color : source_color = vec4(1.0, 0.95, 0.84, 1.0);
// 光の筋の半分の幅。光源の所 / 床の所 (px)
uniform float top_width = 60.0;
uniform float bottom_width = 330.0;
// 光の筋の明るさ
uniform float cone_strength = 0.11;
// 床のたまりの明るさ
uniform float pool_strength = 0.28;
// 床のたまりの縦のつぶれ具合（横幅に対する縦の比）
uniform float pool_squash = 0.2;
// 筋の縁のぼかし。0 でくっきり、1 で中心からずっとぼける
uniform float softness = 0.22;
// 筋の中に入る、ゆっくり揺れる光の線の濃さ。0 で無し
uniform float ray_amount = 0.25;
// 光のゆらぎ（明るさの揺れ）。0 で一定
uniform float flicker = 0.03;

float hash(float n) {
	return fract(sin(n) * 43758.5453);
}

float noise1(float x) {
	float i = floor(x);
	float f = fract(x);
	return mix(hash(i), hash(i + 1.0), f * f * (3.0 - 2.0 * f));
}

// 戻り値 x = 光の明るさ、y = 光の形（0〜1。暗がりを抜く量）
vec2 spot(vec2 p, vec4 s, float seed) {
	if (s.z <= 0.001) {
		return vec2(0.0);
	}
	float top = s.w;
	float floor_y = s.y;
	float span = max(floor_y - top, 1.0);
	float t = clamp((p.y - top) / span, 0.0, 1.0);

	// 光の筋（円すい）
	float w = mix(top_width, bottom_width, t);
	float d = abs(p.x - s.x) / w;
	float edge = 1.0 - smoothstep(1.0 - softness, 1.0, d);
	float core = mix(0.7, 1.0, 1.0 - d * d);
	float down = mix(0.6, 1.0, t);                  // 床に近いほど少し明るい
	// 床より下は消す（たまりの奥側の縁で終わらせる）
	float below = 1.0 - smoothstep(floor_y - bottom_width * pool_squash * 0.3,
		floor_y + bottom_width * pool_squash * 0.6, p.y);
	// 筋の中の光の線。光源から放射状に伸びるよう、角度で模様を作る
	float ang = (p.x - s.x) / w;
	float rays = noise1(ang * 9.0 + seed * 17.0 + TIME * 0.15)
		* noise1(ang * 23.0 - seed * 5.0 - TIME * 0.1);
	float ray_mul = mix(1.0, 0.6 + rays * 0.9, ray_amount);
	float cone_shape = edge * below;
	float cone = cone_shape * core * down * ray_mul * cone_strength;

	// 床のたまり
	vec2 q = (p - vec2(s.x, floor_y)) / vec2(bottom_width * 1.05, bottom_width * pool_squash);
	float r = length(q);
	float pool_shape = 1.0 - smoothstep(0.35, 1.0, r);
	float pool = pool_shape * pool_strength;

	float flick = 1.0 - flicker + flicker * noise1(TIME * 3.0 + seed * 31.0);
	return vec2((cone + pool) * s.z * flick, max(cone_shape, pool_shape) * s.z);
}

void fragment() {
	vec2 p = UV * screen_size;
	vec2 a = spot(p, spot_a, 1.0);
	vec2 b = spot(p, spot_b, 2.0);
	float l = min(a.x + b.x, 0.9);
	float lit = clamp(max(a.y, b.y), 0.0, 1.0);
	// premul: 結果 = 光 + 元の色 × (1 - 暗さ)
	COLOR = vec4(light_color.rgb * l, darken * (1.0 - lit));
}
