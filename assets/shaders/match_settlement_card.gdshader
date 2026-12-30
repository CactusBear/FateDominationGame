shader_type canvas_item;
render_mode unshaded;

uniform vec4 accent : source_color = vec4(0.941, 0.812, 0.482, 1.0);
uniform bool defeat = false;
uniform float age = 0.0;
uniform float alpha_mult = 1.0;

void fragment() {
	vec4 tex = texture(TEXTURE, UV);
	vec3 col = tex.rgb;
	float luma = dot(col, vec3(0.299, 0.587, 0.114));

	if (defeat) {
		// Defeat grading: desaturated, slightly high-contrast, dark crimson vignette
		col = mix(col, vec3(luma), 0.76);
		col = pow(max(col, vec3(0.0)), vec3(1.16)) * 0.74;
		float d = length((UV - vec2(0.5, 0.40)) * vec2(1.0, 1.15));
		float vig = smoothstep(0.32, 0.88, d);
		col = mix(col, vec3(0.09, 0.015, 0.032), vig * 0.68);
		float edge_red = smoothstep(0.0, 0.42, 1.0 - UV.y) * 0.12;
		col += vec3(0.66, 0.09, 0.15) * edge_red;
	} else {
		// Victory grading: crisp contrast & subtle saturation lift
		col = mix(vec3(luma), col, 1.08);
		col = (col - 0.5) * 1.05 + 0.5;
		float d = length((UV - vec2(0.5, 0.42)) * vec2(1.0, 1.15));
		float vig = smoothstep(0.46, 0.92, d);
		col = mix(col, vec3(0.02, 0.03, 0.06), vig * 0.42);

		// Diagonal glossy sweeping sheen across the card
		float cycle = mod(max(age - 0.7, 0.0), 5.2);
		float t = clamp(cycle / 1.45, 0.0, 1.0);
		float pos = mix(-0.75, 1.85, t);
		float band = UV.x + (UV.y - 0.5) * 0.52;
		float sheen_core = exp(-pow((band - pos) / 0.055, 2.0));
		float sheen_wide = exp(-pow((band - pos) / 0.16, 2.0));
		vec3 sheen_col = mix(accent.rgb, vec3(1.0, 0.99, 0.94), 0.72);
		col += sheen_col * (sheen_core * 0.28 + sheen_wide * 0.12) * step(cycle, 1.45);
	}

	COLOR = vec4(clamp(col, vec3(0.0), vec3(1.0)), tex.a * alpha_mult);
}
