shader_type canvas_item;
render_mode unshaded, blend_add;

uniform vec4 tint : source_color = vec4(0.941, 0.812, 0.482, 1.0);
uniform float alpha_mult = 0.28;
uniform bool defeat = false;

void fragment() {
	vec2 uv = UV;
	// Map full quad height onto the emblem region (above the card text box)
	float sample_y = uv.y * 0.70;
	vec2 sample_uv = vec2(uv.x, sample_y);

	// Defeat: diagonal slash tear shifting the two halves apart
	float tear = 0.0;
	if (defeat) {
		float line = (uv.y - 0.5) - (uv.x - 0.5) * 0.42;
		float side = line > 0.0 ? 1.0 : -1.0;
		sample_uv += vec2(0.028 * side, -0.018 * side);
		tear = exp(-abs(line) * 120.0) * 0.35;
	}

	if (sample_uv.x < 0.0 || sample_uv.x > 1.0 || sample_uv.y < 0.0 || sample_uv.y > 0.71) {
		COLOR = vec4(0.0);
	} else {
		vec4 tex = texture(TEXTURE, sample_uv);
		// Extract glowing emblem mask from dark-backed cards while preserving PNG alpha
		float lum = max(tex.r, max(tex.g, tex.b));
		float crest = smoothstep(0.14, 0.62, lum) * tex.a;
		float edge_fade = smoothstep(0.0, 0.08, uv.x) * smoothstep(1.0, 0.92, uv.x)
			* smoothstep(0.0, 0.08, uv.y) * smoothstep(1.0, 0.84, uv.y);
		float mask = crest * edge_fade;
		COLOR = vec4(tint.rgb * (1.0 + tear), (mask * alpha_mult) + tear * edge_fade * alpha_mult * 0.6);
	}
}
