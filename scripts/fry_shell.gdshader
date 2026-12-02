shader_type spatial;
render_mode unshaded, cull_back, depth_draw_never, shadows_disabled;

varying vec3 shell_position;

void vertex() {
	shell_position = VERTEX;
	VERTEX += NORMAL * 0.014;
}

void fragment() {
	float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float rim = pow(1.0 - facing, 2.4);
	float wave = sin(TIME * 4.0 - shell_position.y * 9.0 + shell_position.x * 3.0);
	float sheen = smoothstep(0.25, 0.97, wave);
	ALBEDO = mix(vec3(0.84, 0.92, 1.0), vec3(1.0), sheen);
	ALPHA = clamp(0.12 + rim * 0.38 + sheen * 0.28, 0.0, 0.75);
}
