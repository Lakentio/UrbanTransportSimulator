
shader_type canvas_item;

varying vec2 world_position;

uniform float terrain_scale = 0.0015;
uniform float world_seed = 12345.0;

uniform float water_level = -0.24;
uniform float beach_level = -0.12;


// Hash determinístico.
float hash(vec2 p) {
	p += vec2(
		world_seed * 0.001,
		world_seed * 0.002
	);

	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);

	return fract(p.x * p.y);
}


// Ruído contínuo.
float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);

	f = f * f * (3.0 - 2.0 * f);

	float a = hash(i);
	float b = hash(i + vec2(1.0, 0.0));
	float c = hash(i + vec2(0.0, 1.0));
	float d = hash(i + vec2(1.0, 1.0));

	return mix(
		mix(a, b, f.x),
		mix(c, d, f.x),
		f.y
	);
}


// Ruído em múltiplas escalas.
float fbm(vec2 p) {
	float result = 0.0;
	float amplitude = 0.5;

	for (int i = 0; i < 5; i++) {
		result += value_noise(p) * amplitude;

		p *= 2.0;
		amplitude *= 0.5;
	}

	return result;
}


// Elevação compartilhada com TerrainData.gd.
float sample_elevation(vec2 world_pos) {
	vec2 p = world_pos * terrain_scale;

	vec2 warp = vec2(
		fbm(p + vec2(12.3, 45.6)),
		fbm(p + vec2(78.2, 13.7))
	);

	warp = (warp - vec2(0.5)) * 1.15;

	vec2 warped = p + warp;

	float continental = fbm(warped * 0.55);

	float regional = fbm(
		warped * 1.7 + vec2(17.2, 9.1)
	);

	float detail = fbm(
		warped * 6.0 + vec2(42.1, 25.8)
	);

	return (
		(continental - 0.5) * 1.55
		+ (regional - 0.5) * 0.72
		+ (detail - 0.5) * 0.12
	);
}


float sample_moisture(vec2 world_pos) {
	vec2 p = world_pos * terrain_scale;

	return fbm(
		p * 0.75 + vec2(31.7, 12.4)
	);
}


void vertex() {
	world_position = (
		MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)
	).xy;
}


void fragment() {
	float elevation = sample_elevation(world_position);
	float moisture = sample_moisture(world_position);

	vec3 deep_water = vec3(0.08, 0.19, 0.27);
	vec3 shallow_water = vec3(0.19, 0.36, 0.42);
	vec3 beach = vec3(0.68, 0.62, 0.44);

	vec3 dry_land = vec3(0.58, 0.52, 0.36);
	vec3 grassland = vec3(0.42, 0.50, 0.32);
	vec3 forest = vec3(0.25, 0.39, 0.26);
	vec3 highland = vec3(0.48, 0.46, 0.40);

	vec3 color;

	if (elevation < water_level - 0.12) {
		color = deep_water;

	} else if (elevation < water_level) {
		color = shallow_water;

	} else if (elevation < beach_level) {
		color = beach;

	} else {
		color = mix(
			dry_land,
			grassland,
			smoothstep(0.25, 0.55, moisture)
		);

		color = mix(
			color,
			forest,
			smoothstep(0.55, 0.85, moisture)
		);

		color = mix(
			color,
			highland,
			smoothstep(0.55, 0.85, elevation)
		);
	}

	COLOR = vec4(color, 1.0);
}
