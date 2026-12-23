extends SceneTree

# godot --headless -s res://scripts/infrastructure/RoadNetworkTest.gd

var failures := 0


func _initialize() -> void:
	var net := RoadNetwork.new()
	var first := net.add_road(Vector2.ZERO, Vector2(200, 0), Vector2(400, 0))
	check(first.size() == 1 and net.nodes.size() == 2, "cria via")
	check(net.add_road(Vector2.ZERO, Vector2(200, 0), Vector2(400, 0), 16.0).is_empty(), "recusa via repetida")
	net.add_road(Vector2(400, 0), Vector2(500, 0), Vector2(500, 200), 16.0)
	check(net.nodes.size() == 3 and net.segments.size() == 2, "encaixa na ponta")
	net.add_road(Vector2(200, 3), Vector2(200, 100), Vector2(200, 200), 16.0)
	check(net.nodes.size() == 5 and net.segments.size() == 4, "junção em T divide a via")
	net.add_road(Vector2(100, -100), Vector2(100, 0), Vector2(100, 100))
	check(net.nodes.size() == 8 and net.segments.size() == 7, "cruzamento divide as duas")
	net.add_road(Vector2(50, 50), Vector2(150, 50), Vector2(250, 50))
	check(net.nodes.size() == 12 and net.segments.size() == 12, "dois cruzamentos na mesma via")
	for id in net.segments.keys():
		net.remove_segment(id)
	check(net.nodes.is_empty(), "remove nós soltos")
	net.free()
	print("falhas: ", failures)
	quit(1 if failures > 0 else 0)


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		print("FALHOU: ", what)
