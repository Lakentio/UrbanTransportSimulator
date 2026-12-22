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
		var world_ms := Time.get_ticks_msec() - start

		var broken := 0
		for i in hydrology.downstream.size():
			var next := hydrology.downstream[i]
			if next < 0:
				if not hydrology._is_border(i) and hydrology.is_sea[i] == 0:
					broken += 1
			elif hydrology.filled[next] >= hydrology.filled[i]:
				broken += 1

		# A borda entre duas regiões vizinhas precisa ser idêntica.
		start = Time.get_ticks_msec()
		hydrology.go_to_region(Vector2i(7, 8))
		var region_ms := Time.get_ticks_msec() - start
		var left := [terrain.elevations, terrain.river]
		hydrology.go_to_region(Vector2i(8, 8))
		var right := [terrain.elevations, terrain.river]
		var seams := 0
		var p := TerrainDataModel.PADDING
		for layer in 2:
			for y in TerrainDataModel.GRID_SIZE:
				var row := y * TerrainDataModel.GRID_SIZE
				if absf(left[layer][row + p + TerrainDataModel.REGION_CELLS] - right[layer][row + p]) > 0.001:
					seams += 1
		failures += broken + seams
		print("seed %d: mundo %d ms, região %d ms, falhas de drenagem %d, emendas erradas %d, trechos de rio %d" % [
			seed_value, world_ms, region_ms, broken, seams, hydrology.river_segments.size()])
		terrain.free()
		hydrology.free()
	quit(1 if failures > 0 else 0)
