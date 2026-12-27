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
	while not net.segments.is_empty():
		net.remove_segment(net.segments.keys()[0])
	check(net.nodes.is_empty(), "remove nós soltos")
	net.free()
	_test_geometry()
	_test_problems()
	_test_random()
	_test_cubic()
	_test_history()
	_test_ramp()
	_test_ramp_sizes()
	print("falhas: ", failures)
	quit(1 if failures > 0 else 0)


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		print("FALHOU: ", what)


func _line(net: RoadNetwork, a: Vector2, b: Vector2, type: RoadType = RoadNetwork.LOCAL) -> Array[int]:
	return net.add_road(a, (a + b) / 2.0, b, 0.0, type)


func _clean(net: RoadNetwork, what: String) -> void:
	var errors := RoadValidator.validate(net)
	check(errors.is_empty(), "%s %s" % [what, errors])
	net.free()


# R1 a R10 do documento de arquitetura.
func _test_problems() -> void:
	var net := RoadNetwork.new()
	_line(net, Vector2(0, 0), Vector2(400, 0))
	_line(net, Vector2(200, 0), Vector2(600, 0))
	_clean(net, "R1: vias sobrepostas")

	net = RoadNetwork.new()
	_line(net, Vector2(0, 0), Vector2(400, 0))
	_line(net, Vector2(100, 0), Vector2(300, 0))
	check(net.segments.size() == 1, "R2: recusa não pode partir a via original")
	net.free()

	net = RoadNetwork.new()
	_line(net, Vector2(10, -100), Vector2(10, 100))
	_line(net, Vector2(0, 0), Vector2(200, 0))
	_clean(net, "R3: cruzamento perto da ponta")

	net = RoadNetwork.new()
	_line(net, Vector2(0, 0), Vector2(200, 0))
	_line(net, Vector2(0, 8), Vector2(200, 8))
	_line(net, Vector2(100, -100), Vector2(100, 100))
	_clean(net, "R4: duas paralelas próximas")

	net = RoadNetwork.new()
	_line(net, Vector2(0, 0), Vector2(200, 0))
	check(_line(net, Vector2(0, 5), Vector2(200, 5)).is_empty(), "R5: paralela em cima")
	net.free()

	net = RoadNetwork.new()
	_line(net, Vector2(0, 0), Vector2(200, 0))
	check(_line(net, Vector2(0, 0), Vector2.from_angle(deg_to_rad(3)) * 200.0).is_empty(), "R6: ângulo de 3 graus")
	net.free()

	net = RoadNetwork.new()
	_line(net, Vector2(0, 0), Vector2(200, 0))
	var near := _line(net, Vector2(100, 100), Vector2(100, 8))
	check(near.is_empty() or net.segments.size() == 3, "R7: quase encostando")
	net.free()

	net = RoadNetwork.new()
	var control := Vector2(7, 7.0 * tan(deg_to_rad(65)))
	check(net.add_road(Vector2.ZERO, control, Vector2(14, 0)).is_empty(), "R8: raio impraticável")
	net.free()

	net = RoadNetwork.new()
	_line(net, Vector2(0, 0), Vector2(400, 0))
	_line(net, Vector2(200, -100), Vector2(200, 100))
	for id in net.segments.keys():
		if net.segments.has(id) and absf(net.segments[id].c1.x - 200.0) < 1.0:
			net.remove_segment(id)
	check(net.segments.size() == 1, "R9: une a via depois de apagar a transversal")
	net.free()

	net = RoadNetwork.new()
	_line(net, Vector2(0, 0), Vector2(200, 0))
	_line(net, Vector2(0, 0), Vector2(200, 0), RoadNetwork.AVENUE)
	check(net.segments.size() == 1 and net.segments.values()[0].type == RoadNetwork.AVENUE, "R10: troca o tipo")
	net.free()


func _test_geometry() -> void:
	var line := RoadGeometry.curve_points(Vector2.ZERO, Vector2(100.0 / 3.0, 0), Vector2(200.0 / 3.0, 0), Vector2(100, 0))
	check(is_equal_approx(RoadGeometry.length(line), 100.0), "comprimento")
	check(is_equal_approx(RoadGeometry.accumulated_lengths(line)[-1], 100.0), "comprimento acumulado")
	check(absf(RoadGeometry.closest(line, Vector2(25, 10)).t - 0.25) < 0.01, "ponto mais próximo")
	var other := RoadGeometry.quadratic_points(Vector2(10, -20), Vector2(10, 0), Vector2(10, 20), 8.0)
	check(RoadGeometry.intersections(line, other).size() == 1, "cruzamento na ponta")
	check(RoadGeometry.min_radius(Vector2.ZERO, Vector2(30, 0), Vector2(60, 0), Vector2(100, 0)) == INF, "reta sem raio")
	check(RoadGeometry.min_radius(Vector2.ZERO, Vector2(55, 0), Vector2(100, 45), Vector2(100, 100)) > 50.0, "raio de curva ampla")


# Centenas de pedidos aleatórios com semente fixa: a rede nunca pode ficar inválida.
func _test_random() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2026
	var net := RoadNetwork.new()
	var types := [RoadNetwork.LOCAL, RoadNetwork.COLLECTOR, RoadNetwork.AVENUE]
	var built := 0
	for i in 800:
		var a := Vector2(rng.randf_range(0, 1500), rng.randf_range(0, 1500)).snappedf(8.0)
		var b := a + Vector2(rng.randf_range(-300, 300), rng.randf_range(-300, 300)).snappedf(8.0)
		var c := (a + b) / 2.0
		if i % 3 == 0:
			c += Vector2(rng.randf_range(-80, 80), rng.randf_range(-80, 80))
		if not net.add_road(a, c, b, 1.0, types[i % 3]).is_empty():
			built += 1
		if i % 17 == 0 and not net.segments.is_empty():
			net.remove_segment(net.segments.keys()[rng.randi() % net.segments.size()])
	var errors := RoadValidator.validate(net)
	print("aleatório: %d construídas, %d segmentos, %d erros" % [built, net.segments.size(), errors.size()])
	check(errors.is_empty(), "rede aleatória %s" % [errors.slice(0, 5)])
	net.free()


func _test_cubic() -> void:
	var net := RoadNetwork.new()
	net.apply(RoadPlanner.plan_cubic(net, Vector2(0, 0), Vector2(150, 0), Vector2(150, 100),
		Vector2(300, 100), RoadNetwork.LOCAL))
	check(net.segments.size() == 1, "curva em S")
	var original: Dictionary = net.segments.values()[0].duplicate()
	_line(net, Vector2(150, -60), Vector2(150, 160))
	check(net.segments.size() == 4, "cruzar o S: %d" % net.segments.size())
	for id in net.segments.keys():
		if net.segments.has(id) and absf(net.segments[id].c1.x - 150.0) < 0.1:
			net.remove_segment(id)
	check(net.segments.size() == 1, "S reunido")
	if net.segments.size() == 1:
		var s: Dictionary = net.segments.values()[0]
		check(s.c1.distance_to(original.c1) < 1.0 and s.c2.distance_to(original.c2) < 1.0, "mesmos controles")
	check(net.add_road(Vector2(0, 300), Vector2(50, 300), Vector2(100, 300)).size() == 1, "reta")
	net.free()


func _test_history() -> void:
	var net := RoadNetwork.new()
	check(not net.undo(), "nada a desfazer")
	net.checkpoint()
	_line(net, Vector2(0, 0), Vector2(200, 0))
	net.checkpoint()
	_line(net, Vector2(100, -100), Vector2(100, 100))
	check(net.segments.size() == 4, "cruzamento")
	net.undo()
	check(net.segments.size() == 1 and net.nodes.size() == 2, "desfaz a transversal inteira")
	net.redo()
	check(net.segments.size() == 4 and RoadValidator.validate(net).is_empty(), "refaz")
	net.undo()
	net.undo()
	check(net.segments.is_empty() and net.nodes.is_empty(), "volta ao vazio")
	net.redo()
	net.checkpoint()
	_line(net, Vector2(0, 100), Vector2(200, 100))
	check(not net.redo(), "ação nova apaga o refazer")
	net.free()


func _test_ramp() -> void:
	var net := RoadNetwork.new()
	_line(net, Vector2(0, 0), Vector2(800, 0), RoadNetwork.AVENUE)
	# Sai da avenida a 12 graus e volta a ela do mesmo jeito.
	var out := Vector2.RIGHT.rotated(-RoadPlanner.RAMP_ANGLE)
	var back := Vector2.RIGHT.rotated(RoadPlanner.RAMP_ANGLE)
	var curve := RoadArc.joined(Vector2(150, 0), out, Vector2(600, 0), back)
	check(not RoadPlanner.plan_cubic(net, curve[0], curve[1], curve[2], curve[3],
		RoadNetwork.LOCAL).ok(), "sem o modo de acesso continua recusada")
	check(RoadArc.build(net, [curve], RoadNetwork.LOCAL, true), "via de acesso: %s"
		% [RoadArc.plans(net, [curve], RoadNetwork.LOCAL, true).map(func(p): return p.errors)])
	check(net.segments.size() == 4 and RoadValidator.validate(net).is_empty(), "acesso ligado à avenida")
	net.free()


# Curto demais é recusado; a partir daí qualquer comprimento vale.
func _test_ramp_sizes() -> void:
	var accepted: Array[bool] = []
	for d in [60.0, 120.0, 180.0, 240.0, 320.0, 400.0, 600.0, 900.0]:
		var net := RoadNetwork.new()
		_line(net, Vector2(-600, 0), Vector2(600, 0), RoadNetwork.AVENUE)
		var curve := RoadArc.joined(Vector2(-d / 2.0, 0), Vector2.RIGHT.rotated(-RoadPlanner.RAMP_ANGLE),
			Vector2(d / 2.0, 0), Vector2.RIGHT.rotated(RoadPlanner.RAMP_ANGLE))
		var ok := RoadArc.build(net, [curve], RoadNetwork.RAMP, true)
		accepted.append(ok)
		if ok:
			check(RoadValidator.validate(net).is_empty(), "acesso de %d m" % d)
			var found := 0
			for node in net.nodes:
				var junction := JunctionBuilder.build(net, node)
				if not junction.is_empty() and not junction.ramp.is_empty():
					found += 1
			check(found == 2, "bocas reconhecidas em %d m: %d" % [d, found])
		net.free()
	print("acessos aceitos por tamanho: ", accepted)
	check(not accepted[0] and not accepted[1] and accepted[-1], "curtos recusados, longos aceitos")
	check(accepted.find(true) >= 0 and accepted.slice(accepted.find(true)).all(func(v): return v),
		"sem buracos entre os tamanhos aceitos")
