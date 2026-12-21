shader_type canvas_item;
uniform float arrival = 0.0;
void fragment() {
 vec4 face = texture(TEXTURE, UV);
 float r = length(UV-vec2(0.5));
 float disk = 1.0-smoothstep(0.40,0.415,r);
 float ring = smoothstep(0.423,0.433,r)*(1.0-smoothstep(0.45,0.46,r));
 float gray = dot(face.rgb,vec3(0.299,0.587,0.114));
 vec3 color = mix(vec3(gray)*0.22,face.rgb,arrival);
 vec3 border = mix(vec3(0.20,0.27,0.29),vec3(0.85,0.76,0.49),arrival);
 COLOR = vec4(color*disk+border*ring,max(face.a*disk,ring));
}
