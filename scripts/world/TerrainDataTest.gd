extends SceneTree

# godot --headless -s res://scripts/world/TerrainDataTest.gd

func _initialize() -> void:
	var failures := 0
	for seed_value in [12345, 1, 777]:
		var terrain := TerrainDataModel.new()
		terrain.world_seed = seed_value
		var hydrology := HydrologyData.new()
		hydrology.terrain_data = terrain
		var start := Time.get_ticks_msec()
		hydrology.generate_world()
		terrain.set_hydrology(hydrology.river_segments, hydrology.lakes)
		var world_ms := Time.get_ticks_msec() - start

		var broken := 0
		for i in hydrology.downstream.size():
			var next := hydrology.downstream[i]
			if next < 0:
				if not hydrology._is_border(i) and hydrology.is_sea[i] == 0:
					broken += 1
			elif hydrology.filled[next] >= hydrology.filled[i]:
				broken += 1

		# Blocos vizinhos precisam ser idênticos na borda, nos dois sentidos.
		var seams := 0
		var p := TerrainChunk.PADDING
		var size := TerrainChunk.GRID_SIZE
		var chunk_count := 0
		start = Time.get_ticks_msec()
		for cy in range(0, 3):
			for cx in range(0, 3):
				var base := terrain.get_chunk(Vector2(cx, cy) * TerrainChunk.SIZE)
				for axis in [Vector2i(1, 0), Vector2i(0, 1)]:
					var other := terrain.get_chunk(Vector2(base.coords + axis) * TerrainChunk.SIZE)
					for k in TerrainChunk.CELLS + 1:
						var a: int = (p + k) * size + p + TerrainChunk.CELLS if axis.x == 1 else (p + TerrainChunk.CELLS) * size + p + k
						var b: int = (p + k) * size + p if axis.x == 1 else p * size + p + k
						for layer in ["elevations", "moisture", "river", "beach"]:
							if absf(base.get(layer)[a] - other.get(layer)[b]) > 0.001:
								seams += 1
		chunk_count = terrain.chunks.size()
		var chunk_ms := (Time.get_ticks_msec() - start) / chunk_count
		failures += broken + seams
		print("seed %d: mundo %d ms, bloco %d ms, falhas de drenagem %d, emendas erradas %d" % [
			seed_value, world_ms, chunk_ms, broken, seams])
		terrain.free()
		hydrology.free()
	quit(1 if failures > 0 else 0)
