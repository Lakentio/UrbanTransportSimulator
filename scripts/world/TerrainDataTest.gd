extends SceneTree

const TERRAIN_DATA = preload(
    "res://scripts/world/TerrainData.gd"
)

func _initialize() -> void:
	var seed_value := 12345

	var points := [
		Vector2(0.0, 0.0),
		Vector2(500.0, 500.0),
		Vector2(1000.0, 1000.0),
		Vector2(-500.0, 800.0)
	]

	for point in points:
		var elevation := TERRAIN_DATA.sample_elevation(
			point,
			seed_value
		)

		var slope := TERRAIN_DATA.sample_slope(
			point,
			seed_value
		)

		var surface := TERRAIN_DATA.sample_surface(
			point,
			seed_value
		)

		print("Posição: ", point)
		print("Elevação: ", elevation)
		print("Declividade: ", slope, " graus")
		print("Superfície: ", surface)
		print("----------------------")

	quit()
