shader_type canvas_item;
uniform float hover = 0.0;
uniform float selected = 0.0;
uniform float empty_slot = 0.0;
uniform vec4 ink : source_color = vec4(0.055,0.085,0.105,1.0);
void fragment() {
	vec4 face = texture(TEXTURE, UV);
	float r = length(UV-vec2(0.5));
	float disk = 1.0-smoothstep(0.393,0.405,r);
	vec3 surface = mix(ink.rgb,face.rgb,face.a);
	float edge = smoothstep(0.411,0.418,r)*(1.0-smoothstep(0.429,0.436,r));
	float halo = exp(-pow((r-0.449)/0.023,2.0))*(hover*0.65+selected*0.25);
	vec3 color = mix(vec3(0.45,0.46,0.46),vec3(0.57,0.92,1.0),hover);
	color = mix(color,vec3(0.91,0.77,0.45),selected*(1.0-hover));
	float alpha = max(disk,max(edge,halo));
	vec3 rgb = (surface*disk+color*(edge+halo))/max(alpha,0.0001);
	COLOR = vec4(rgb,alpha);
	if (empty_slot > 0.5) {
		float ring = smoothstep(0.393,0.405,r)*(1.0-smoothstep(0.431,0.443,r));
		COLOR = vec4(0.65,0.78,0.80,ring*0.85);
	}
}
