shader_type spatial;
render_mode diffuse_toon, specular_schlick_ggx;

uniform int ingredient;
uniform vec4 base : source_color;
uniform vec4 accent : source_color;
varying vec3 local;
varying vec3 face;
varying vec3 origin;

void vertex() {
	local = VERTEX;
	face = NORMAL;
	origin = MODEL_MATRIX[3].xyz;
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(41.71, 27.19))) * 4375.31);
}

float fill(float distance_to_edge) {
	float aa = max(fwidth(distance_to_edge), 0.002);
	return 1.0 - smoothstep(-aa, aa, distance_to_edge);
}

void fragment() {
	vec2 p = abs(face.y) > 0.6 ? local.xz : vec2(local.x + local.z, local.y);
	vec2 st = p + origin.xz * 0.31;
	vec3 ink = accent.rgb;
	vec3 col = base.rgb;
	float wet = 0.0;
	if (ingredient == 0) {
		// Butcher-block strips, with long tapered grain marks.
		float row = floor(st.y / 0.88);
		float phase = hash(vec2(row, 4.0));
		float x = st.x + phase * 8.0;
		float seam = abs(fract(st.y / 0.88) - 0.5) - 0.488;
		float joint = abs(fract(x / 5.6) - 0.5) - 0.498;
		col = mix(col, ink, 0.23 * phase + 0.12 * hash(vec2(floor(x / 5.6), row)));
		col = mix(ink, col, fill(max(seam, joint)));
		vec2 grain = vec2(x / 2.7, st.y / 0.44);
		vec2 g = fract(grain) - 0.5;
		g.y += 0.18 * sin(g.x * 4.0 + hash(floor(grain)) * 6.28);
		col = mix(col, ink, 0.52 * fill(length(g * vec2(2.7, 18.0)) - 0.8));
	} else if (ingredient == 3) {
		float r = length(local.xz);
		float angle = atan(local.z, local.x + 0.00001);
		float rind = smoothstep(1.83, 1.90, r);
		float membrane = 1.0 - smoothstep(0.012, 0.035, abs(sin(4.5 * angle)) * r);
		float pith = max(membrane, max(1.0 - smoothstep(0.08, 0.15, r), smoothstep(1.68, 1.75, r)));
		vec3 pulp = mix(col, ink, 0.16 + 0.12 * cos(floor(angle * 4.5 / 3.14159)));
		col = mix(mix(pulp, vec3(0.81, 0.90, 0.47), pith * 0.83), ink, rind);
		wet = (1.0 - rind) * smoothstep(0.8, 0.98, face.y);
		// Small beads stay fixed to the slice. Their bright edge follows the view.
		vec2 grid = local.xz * 2.65;
		vec2 cell_id = floor(grid);
		vec2 bead = fract(grid) - vec2(0.30 + 0.39 * hash(cell_id), 0.32 + 0.35 * hash(cell_id + 5.0));
		float radius = 0.075 + 0.085 * hash(cell_id + 13.0);
		float mask = fill(length(bead) - radius) * wet * step(0.49, hash(cell_id + 11.0));
		col = mix(col, ink, mask * 0.26);
		vec2 view_dir = (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xz;
		vec2 glint = bead + radius * (vec2(0.34, 0.32) - view_dir * 0.22);
		col = mix(col, vec3(0.95, 1.0, 0.8), 0.82 * mask * fill(length(glint) - radius * 0.48));
	} else {
		float cheese = float(ingredient == 1);
		vec2 grid = st * mix(2.5, 0.95, cheese);
		vec2 id = floor(grid);
		vec2 hole = fract(grid) - vec2(0.32 + 0.35 * hash(id), 0.31 + 0.37 * hash(id + 3.0));
		float radius = mix(0.06, 0.24, hash(id + 9.0));
		float d = length(hole * vec2(1.0, 1.28));
		col = mix(col, ink, mix(0.55, 0.84, cheese) * fill(d - radius));
		float lip = fill(length((hole - vec2(0.0, 0.035)) * vec2(1.0, 1.28)) - radius);
		col = mix(col, vec3(1.0, 0.8, 0.47), 0.5 * lip * (1.0 - fill(d - radius)));
	}
	ALBEDO = col;
	ROUGHNESS = mix(0.88, 0.29, wet);
	SPECULAR = 0.36 * wet;
}
