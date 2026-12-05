shader_type canvas_item;
render_mode blend_disabled;
//
// 地形の縁取りの線（TerrainSprite の Outline）に「色調補正を掛けない」印を付ける。
//
// 色はそのまま書き、画面の透明度だけを 0 にする（ふだん画面はどこも透明度 1）。
// あとで描かれる色調補正（screen_filter.gdshader）は、透明度が 1 に満たない所ほど
// 補正前の色を残すので、線は元の色で見える。
// 線より後に描かれた絵が上に重なると、その絵が透明度を 1 に戻すので、
// 隠れている線は補正が掛かったまま隠れている（半透明の絵なら、その割合だけ補正が掛かる）。
//
// blend_disabled なので線の半透明は効かない（縁取りの色の透明度 0.9 が 1 になる）。
// 縞の絵の透明な所は描かない
//

void fragment() {
	vec4 c = COLOR;
	if (c.a < 0.02) {
		discard;
	}
	COLOR = vec4(c.rgb, 0.0);
}
