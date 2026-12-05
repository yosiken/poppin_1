shader_type canvas_item;
//
// ふつうの画像（PNG）の、明るい所だけを光らせる。
//
// Sprite2D / TextureRect などのマテリアルに貼る。画像の明るさが threshold を超えた所だけを
// emission 倍に明るくして 1.0 を超えさせ、画面のグレア（game.gd の Glare。1.0 を超えた所だけ
// にじむ）で光って見せる。暗い所は元のまま。
//
// 光らせる所を自分で決めたいときは mask_texture に白黒の画像を入れる（白 = 光る、黒 = 光らない）。
// マスクは元の画像と同じ大きさ・同じ並びで描く。
//
// 明るさはその点の R・G・B のいちばん大きい値で見る。白だけでなく、赤や青のランプのような
// 色の付いた明るい所も光る。
//
// グレアは Main を通して遊んだときだけ掛かる。エディタの 2D 画面では明るさが上がるだけで、にじまない。
//
// マテリアルを複数の絵で共有すると値も共有になる。絵ごとに変えたいときは、
// インスペクタでマテリアルを右クリック →「ユニーク化」してから変える
//

// これより明るい所を光らせる（0〜1。画像の色の明るさ）
uniform float threshold : hint_range(0.0, 1.0, 0.01) = 0.75;
// 光り始めから最大になるまでの幅。0 でくっきり、大きいほどなだらか
uniform float softness : hint_range(0.0, 1.0, 0.01) = 0.15;
// 光る所を何倍に明るくするか。1 で光らない。上げるほど強くにじむ
uniform float emission : hint_range(1.0, 8.0, 0.05) = 2.5;
// 光の色。白で元の色のまま光る。色を付けると、光る所だけその色に寄る
uniform vec4 glow_tint : source_color = vec4(1.0);

// 光らせる所を決める白黒の画像を使う
uniform bool use_mask = false;
// 白 = 光る、黒 = 光らない。use_mask が入っているときは、明るさの判定と掛け合わせる
// （明るさで選ばずマスクだけで決めたいときは threshold を 0、softness を 0 にする）
uniform sampler2D mask_texture : hint_default_white;

// 明滅。0 で一定。1 で 0〜emission の間を行き来する
uniform float pulse_amount : hint_range(0.0, 1.0, 0.01) = 0.0;
// 明滅の速さ（1 秒に何回）
uniform float pulse_speed : hint_range(0.0, 10.0, 0.05) = 1.0;

void fragment() {
	// COLOR は 画像の色 × modulate
	vec3 rgb = COLOR.rgb;
	float b = max(rgb.r, max(rgb.g, rgb.b));
	float f = smoothstep(threshold, threshold + max(softness, 0.0001), b);
	if (use_mask) {
		f *= texture(mask_texture, UV).r;
	}
	float pulse = 1.0 - pulse_amount * 0.5 * (1.0 + sin(TIME * pulse_speed * 6.2831853));
	float k = mix(1.0, emission, pulse);
	COLOR.rgb = rgb * mix(vec3(1.0), glow_tint.rgb * k, f);
}
