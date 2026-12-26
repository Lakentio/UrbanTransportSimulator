class_name PathDraft
extends RefCounted

# Estrada sendo desenhada ponto a ponto. Cada par de pontos vira uma Bézier
# cúbica; as tangentes são automáticas até o jogador arrastar uma alça.

const AUTO_REACH: float = 0.39 # comprimento da alça / distância ao vizinho

var points: Array[Dictionary] = [] # {anchor, position, direction, in, out}

var _cache_key := []
var _cache: Array = []


func add(anchor: Dictionary) -> bool:
	if not points.is_empty() \
			and anchor.position.distance_to(points[-1].position) < RoadNetwork.MIN_LENGTH:
		return false
	points.append({"anchor": anchor, "position": anchor.position,
		"direction": Vector2.ZERO, "in": -1.0, "out": -1.0})
	return true


func move(index: int, anchor: Dictionary) -> void:
	points[index].anchor = anchor
	points[index].position = anchor.position


func copy() -> PathDraft:
	var other := PathDraft.new()
	other.points = points.duplicate(true)
	return other


# Direção presa: numa ponta solta a via continua sem quina.
func _locked(net: RoadNetwork, index: int) -> Vector2:
	var anchor: Dictionary = points[index].anchor
	if anchor.node < 0 or not net.nodes.has(anchor.node) or net.nodes[anchor.node].segments.size() != 1:
		return Vector2.ZERO
	var exit := net.exit_directions(anchor)[0]
	return exit if index == 0 else -exit


# Sentido de percurso no ponto.
func direction(net: RoadNetwork, index: int) -> Vector2:
	var point: Dictionary = points[index]
	if point.direction != Vector2.ZERO:
		return point.direction
	var last := points.size() - 1
	if index > 0 and index < last:
		return points[index - 1].position.direction_to(points[index + 1].position)

	var other: int = 1 if index == 0 else index - 1
	var chord: Vector2 = point.position.direction_to(points[other].position) * (1.0 if index == 0 else -1.0)
	# Preso a uma via: sai dela (ou chega nela) alinhado.
	var exits := net.exit_directions(point.anchor)
	if not exits.is_empty():
		var sign := 1.0 if index == 0 else -1.0
		var best := exits[0]
		for exit in exits:
			if (exit * sign).dot(chord) > (best * sign).dot(chord):
				best = exit
		return best * sign
	# Ponta solta: completa o arco iniciado no vizinho.
	var neighbor_known: bool = last > 1 or points[other].direction != Vector2.ZERO \
		or not net.exit_directions(points[other].anchor).is_empty()
	if neighbor_known:
		return direction(net, other).reflect(chord)
	return chord


func _length(index: int, side: String) -> float:
	if points[index][side] >= 0.0:
		return points[index][side]
	var other := index + (1 if side == "out" else -1)
	other = clampi(other, 0, points.size() - 1)
	if other == index:
		other = index - 1 if index > 0 else index + 1
	return points[index].position.distance_to(points[other].position) * AUTO_REACH


# Alças visíveis: {index, side ("in"/"out"), position}.
func handles(net: RoadNetwork) -> Array:
	var result := []
	for i in points.size():
		if points.size() < 2:
			break
		var along := direction(net, i)
		if i > 0:
			result.append({"index": i, "side": "in", "position": points[i].position - along * _length(i, "in")})
		if i < points.size() - 1:
			result.append({"index": i, "side": "out", "position": points[i].position + along * _length(i, "out")})
	return result


# Os dois lados de um ponto ficam alinhados; cada um tem seu comprimento.
func move_handle(net: RoadNetwork, index: int, side: String, position: Vector2, free: bool) -> void:
	var sign := 1.0 if side == "out" else -1.0
	var offset: Vector2 = (position - points[index].position) * sign
	var locked := _locked(net, index)
	if locked != Vector2.ZERO and not free:
		points[index].direction = locked
		points[index][side] = maxf(offset.dot(locked), 4.0)
	else:
		points[index].direction = offset.normalized()
		points[index][side] = maxf(offset.length(), 4.0)


# Trechos: [início, c1, c2, fim].
func curves(net: RoadNetwork) -> Array:
	var result := []
	for i in points.size() - 1:
		var a: Vector2 = points[i].position
		var b: Vector2 = points[i + 1].position
		result.append([a, a + direction(net, i) * _length(i, "out"),
			b - direction(net, i + 1) * _length(i + 1, "in"), b])
	return result


# Planos de todos os trechos, conferidos em uma cópia da rede.
func plans(net: RoadNetwork, type: RoadType) -> Array:
	var shape := curves(net)
	var key := [shape, type, net.revision]
	if key == _cache_key:
		return _cache
	var trial := net.copy()
	var result: Array = []
	for c in shape:
		var plan := RoadPlanner.plan_cubic(trial, c[0], c[1], c[2], c[3], type, 1.0)
		result.append(plan)
		if trial.apply(plan).is_empty():
			break
	trial.free()
	_cache_key = key
	_cache = result
	return result


# Constrói a estrada inteira ou nada.
func build(net: RoadNetwork, type: RoadType) -> bool:
	if points.size() < 2 or plans(net, type).any(func(p): return not p.ok()):
		return false
	for c in curves(net):
		net.apply(RoadPlanner.plan_cubic(net, c[0], c[1], c[2], c[3], type, 1.0))
	return true
