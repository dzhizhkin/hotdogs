shader_type spatial;
render_mode cull_front, unshaded, shadows_disabled;

uniform vec4 ink : source_color = vec4(0.16, 0.07, 0.05, 1.0);

void vertex() {
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	float pixel_size = 2.0 * abs(clip.w) / (VIEWPORT_SIZE.y * abs(PROJECTION_MATRIX[1][1]));
	// Expand each axis continuously so adjacent flat faces keep a closed silhouette.
	vec3 outward = clamp(VERTEX / 0.035, vec3(-1.0), vec3(1.0));
	vec3 scale = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	VERTEX += outward * (1.35 * pixel_size) / max(scale, vec3(0.0001));
}

void fragment() {
	ALBEDO = ink.rgb;
}
