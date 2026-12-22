
shader_type canvas_item;

varying vec2 world_position;

uniform float terrain_scale = 0.0015;
uniform float world_seed = 12345.0;

uniform float water_level = -0.24;
uniform float beach_level = -0.12;


// Hash determinístico.
float hash(vec2 p) {
	return fract(
		sin(
			dot(p, vec2(127.1, 311.7)) + world_seed * 0.01
		) * 43758.5453
	);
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


float ridged_fbm(vec2 p) {
	float result = 0.0;
	float amplitude = 0.5;

	for (int i = 0; i < 5; i++) {
		float noise_value = value_noise(p);

		float ridge = 1.0 - abs(
			2.0 * noise_value - 1.0
		);

		ridge = pow(ridge, 2.0);

		result += ridge * amplitude;

		p *= 2.0;
		amplitude *= 0.5;
	}

	return result;
}



// Elevação compartilhada com TerrainData.gd.

float sample_elevation(vec2 world_pos) {
	vec2 p = world_pos * terrain_scale;

	// Estrutura continental: grandes massas terrestres.
	float continental = fbm(
		p * 0.12 + vec2(120.4, 35.7)
	);

	// Relevo regional: planícies, vales e elevações.
	float regional = fbm(
		p * 0.48 + vec2(17.2, 9.1)
	);

	// Irregularidades locais.
	float local = fbm(
		p * 2.2 + vec2(42.1, 25.8)
	);


	// Deformação do domínio: quebra padrões regulares.
	vec2 warp = vec2(
		fbm(p * 0.16 + vec2(83.6, 51.4)),
		fbm(p * 0.16 + vec2(29.3, 74.8))
	);

	vec2 mountain_p = p + (
		warp - vec2(0.5)
	) * 2.2;

	// Define regiões de concentração montanhosa.
	float mountain_region = fbm(
		mountain_p * 0.20 + vec2(61.2, 38.5)
	);

	float mountain_mask = smoothstep(
		0.52,
		0.70,
		mountain_region
	);

	// Estrutura principal das montanhas.
	float ridge_large = ridged_fbm(
		mountain_p * 0.75 + vec2(12.8, 91.4)
	);

	// Picos e cristas menores.
	float ridge_detail = ridged_fbm(
		mountain_p * 1.55 + vec2(47.2, 16.9)
	);

	float mountain_texture = (
		ridge_large * 0.70
		+ ridge_detail * 0.30
	);

	// Evita gerar montanhas nos oceanos.
	float land_mask = smoothstep(
		0.43,
		0.55,
		continental
	);

	float mountain_relief = (
		mountain_mask
		* land_mask
		* (
			0.12
			+ pow(mountain_texture, 1.5) * 0.48
		)
	);


	return (
		(continental - 0.47) * 3.0
		+ (regional - 0.5) * 0.72
		+ (local - 0.5) * 0.10
		+ mountain_relief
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

	vec3 color;

	if (elevation < -0.35) {
		color = vec3(0.08, 0.18, 0.28);
	}
	else if (elevation < -0.12) {
		color = vec3(0.22, 0.38, 0.43);
	}
	else if (elevation < 0.05) {
		color = vec3(0.72, 0.65, 0.46);
	}
	else if (elevation < 0.30) {
		color = vec3(0.38, 0.52, 0.32);
	}
	else if (elevation < 0.55) {
		color = vec3(0.28, 0.43, 0.29);
	}
	else {
		color = vec3(0.62, 0.58, 0.53);
	}

	COLOR = vec4(color, 1.0);
}



// void fragment() {
	//float elevation = sample_elevation(world_position);
	//float moisture = sample_moisture(world_position);
//
	//vec3 deep_water = vec3(0.08, 0.19, 0.27);
	//vec3 shallow_water = vec3(0.19, 0.36, 0.42);
	//vec3 beach = vec3(0.68, 0.62, 0.44);
//
	//vec3 dry_land = vec3(0.58, 0.52, 0.36);
	//vec3 grassland = vec3(0.42, 0.50, 0.32);
	//vec3 forest = vec3(0.25, 0.39, 0.26);
	//vec3 highland = vec3(0.48, 0.46, 0.40);
//
	//vec3 color;
//
	//if (elevation < water_level - 0.12) {
	//	color = deep_water;
//
	//} else if (elevation < water_level) {
	//	color = shallow_water;
//
	//} else if (elevation < beach_level) {
	//	color = beach;
//
	//} else {
	//	color = mix(
	//		dry_land,
	//		grassland,
	//		smoothstep(0.25, 0.55, moisture)
	//	);
//
	//	color = mix(
	//		color,
	//		forest,
	//		smoothstep(0.55, 0.85, moisture)
	//	);
//
	//	color = mix(
	//		color,
	//		highland,
	//		smoothstep(0.55, 0.85, elevation)
	//	);
	//}
//
	//COLOR = vec4(color, 1.0);
// }
