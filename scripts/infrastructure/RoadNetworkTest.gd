extends SceneTree

# godot --headless -s res://scripts/infrastructure/RoadNetworkTest.gd

var failures := 0


func _initialize() -> void:
	var net := RoadNetwork.new()
	var first := net.add_road(Vector2.ZERO, Vector2(100, 0), Vector2(200, 0))
	check(first >= 0 and net.nodes.size() == 2, "cria via")
	var second := net.add_road(Vector2(205, 3), Vector2(300, 50), Vector2(300, 200), 16.0)
	check(second >= 0 and net.nodes.size() == 3, "encaixa no nó existente")
	check(net.add_road(Vector2.ZERO, Vector2(100, 0), Vector2(200, 0), 16.0) == -1, "recusa via repetida")
	check(net.add_road(Vector2.ZERO, Vector2(100, 150), Vector2(200, 0), 16.0) >= 0, "aceita outra curva entre os mesmos nós")
	check(net.add_road(Vector2(500, 500), Vector2(505, 500), Vector2(510, 500)) == -1, "recusa via curta")
	check(net.find_segment(Vector2(100, 5), 10.0) == first, "encontra via")
	net.remove_segment(first)
	check(net.nodes.size() == 3 and net.segments.size() == 2, "mantém nós em uso")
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
