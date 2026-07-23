shader_type spatial;

// Procedural ground plane: grid, checkerboard or flat, dissolving into the
// background with distance. Procedural rather than a texture because the web
// bundle is already ~104 MB and a tiling floor texture would be pure added
// download for something four lines of maths gives exactly.
//
// Lit (not unshaded) on purpose: receiving the key light's shadow is most of
// what makes the model look like it is standing on something.

render_mode cull_disabled, diffuse_burley;

uniform vec4 base_color : source_color = vec4(0.180, 0.196, 0.220, 1.0);
uniform vec4 line_color : source_color = vec4(0.300, 0.330, 0.380, 1.0);
// The colour the floor dissolves into -- set to the background so the quad's
// own edge is never visible.
uniform vec4 fade_color : source_color = vec4(0.063, 0.071, 0.086, 1.0);

uniform float cell = 0.1;
uniform float major_every = 10.0;
uniform float fade_start = 1.5;
uniform float fade_end = 9.0;
// 0 = grid, 1 = checker, 2 = solid.
uniform int style = 0;

varying vec3 world_position;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// Screen-space-constant line width: fwidth gives the world-space size of one
// pixel here, so lines stay ~1px however close the camera gets instead of
// ballooning into stripes.
float grid_mask(vec2 position, float scale, float width) {
	vec2 coord = position / scale;
	vec2 distance_to_line = abs(fract(coord - 0.5) - 0.5) / fwidth(coord);
	return 1.0 - min(min(distance_to_line.x, distance_to_line.y) / width, 1.0);
}

void fragment() {
	vec2 plane = world_position.xz;
	vec3 surface;

	if (style == 1) {
		vec2 tile = floor(plane / cell);
		float checker = mod(tile.x + tile.y, 2.0);
		surface = mix(base_color.rgb, line_color.rgb, checker);
	} else if (style == 2) {
		surface = base_color.rgb;
	} else {
		float minor = grid_mask(plane, cell, 1.0);
		float major = grid_mask(plane, cell * major_every, 1.5);
		surface = mix(base_color.rgb, line_color.rgb, max(minor * 0.55, major));
	}

	float camera_distance = distance(world_position, CAMERA_POSITION_WORLD);
	float dissolve = smoothstep(fade_start, fade_end, camera_distance);

	// Hand the far floor over to EMISSION rather than just tinting ALBEDO
	// toward the background. A faded albedo is still lit, and the ambient plus
	// three-light rig lifts it straight back out of the background, leaving a
	// hard horizon line. Driving albedo to black while raising unlit emission
	// makes the distance fade actually reach the background colour.
	ALBEDO = surface * (1.0 - dissolve);
	EMISSION = fade_color.rgb * dissolve;
	ROUGHNESS = 0.95;
	SPECULAR = 0.05;
}
