shader_type spatial;

uniform vec4 sauce_color : source_color;
uniform float drift = 0.09;

void vertex() {
	float fall = 0.5 - VERTEX.y;
	VERTEX.xz *= 1.0 + 0.07 * sin(13.0 * fall - 9.0 * TIME);
	VERTEX.x += drift * fall * (1.7 - 0.7 * fall);
}

void fragment() {
	ALBEDO = sauce_color.rgb;
	ALPHA = sauce_color.a;
	ROUGHNESS = 0.19;
	SPECULAR = 0.68;
}
