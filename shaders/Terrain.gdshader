shader_type canvas_item;

varying vec2 world_position;

// R = elevação, G = rio, B = umidade, A = praia (gerados na CPU).
uniform sampler2D map_data : filter_linear, repeat_disable;
uniform vec2 map_origin;
uniform float cell_size = 32.0;
uniform float shade_strength = 2.2;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	vec2 grid = (world_position - map_origin) / cell_size;
	vec4 data = texture(map_data, (grid + 0.5) / vec2(textureSize(map_data, 0)));
	float elevation = data.r;
	float moisture = data.b;
	float sea_level = -0.24;

	vec3 color;

	if (elevation < sea_level) {
		color = mix(vec3(0.22, 0.38, 0.43), vec3(0.08, 0.18, 0.28), smoothstep(0.02, 0.35, sea_level - elevation));
	} else if (data.g > 0.0) {
		color = vec3(0.22, 0.38, 0.43);
	} else if (data.a > 0.0) {
		color = vec3(0.72, 0.65, 0.46);
	} else {
		// Campo claro, campo verde e mata.
		color = mix(vec3(0.53, 0.60, 0.35), vec3(0.40, 0.55, 0.32), smoothstep(0.32, 0.50, moisture));
		color = mix(color, vec3(0.22, 0.37, 0.25), smoothstep(0.57, 0.63, moisture));
		color = mix(color, vec3(0.47, 0.47, 0.36), smoothstep(0.20, 0.50, elevation));
		// Rocha surge aos poucos no alto das montanhas.
		color = mix(color, vec3(0.62, 0.58, 0.53), smoothstep(0.46, 0.66, elevation));
		// Sombreado com luz vinda do noroeste: revela colinas e vales.
		vec2 texel = vec2(1.0) / vec2(textureSize(map_data, 0));
		vec2 uv = (grid + 0.5) * texel;
		float west = texture(map_data, uv - vec2(texel.x * 2.0, 0.0)).r;
		float east = texture(map_data, uv + vec2(texel.x * 2.0, 0.0)).r;
		float north = texture(map_data, uv - vec2(0.0, texel.y * 2.0)).r;
		float south = texture(map_data, uv + vec2(0.0, texel.y * 2.0)).r;
		color *= 1.0 + clamp(((east - west) + (south - north)) * shade_strength, -0.22, 0.20);
		// Topos mais claros, fundos mais escuros.
		color *= 1.0 + clamp(elevation - 0.1, -0.2, 0.4) * 0.3;
	}

	COLOR = vec4(color, 1.0);
}
