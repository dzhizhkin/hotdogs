shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform float progress : hint_range(0.0, 1.06) = 0.0;

float hash(vec2 point) {
	return fract(sin(dot(point, vec2(127.1, 311.7))) * 43758.5453);
}

float cloud_noise(vec2 point) {
	vec2 cell = floor(point);
	vec2 f = fract(point);
	vec2 weight = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash(cell), hash(cell + vec2(1.0, 0.0)), weight.x),
		mix(hash(cell + vec2(0.0, 1.0)), hash(cell + vec2(1.0, 1.0)), weight.x),
		weight.y
	);
}

void fragment() {
	vec2 flow = UV * vec2(11.0, 3.4);
	vec2 warp = vec2(cloud_noise(flow + 2.6), cloud_noise(flow.yx + 8.1)) - 0.5;
	float broad = cloud_noise(flow + 1.5 * warp);
	float fine = cloud_noise((flow + warp) * 3.1 + 11.0);
	float milk = smoothstep(0.29, 0.78, 0.72 * broad + 0.28 * fine);

	float across = abs(UV.y * 2.0 - 1.0);
	float front = progress - UV.x - 0.035 * across * across;
	float laid = smoothstep(-0.025, 0.018, front);
	float settled = smoothstep(-0.025, 0.135, front);
	float edge = smoothstep(0.0, 0.045, min(UV.x, 1.0 - UV.x));
	edge *= 1.0 - smoothstep(0.67, 1.0, across / mix(0.57, 1.0, settled));

	ALBEDO = mix(vec3(0.43, 0.46, 0.51), vec3(0.88, 0.9, 0.93), milk);
	ROUGHNESS = mix(0.16, 0.32, milk);
	SPECULAR = 0.68;
	ALPHA = edge * laid * mix(0.55, 1.0, settled) * mix(0.30, 0.83, milk);
}
