shader_type spatial;
render_mode diffuse_toon, specular_disabled;
uniform vec4 paint : source_color;
uniform vec4 canvas : source_color = vec4(1.0, 0.93, 0.78, 1.0);

void fragment() {
	ALBEDO = mix(paint.rgb, canvas.rgb, UV.x);
}
