class_name RoadArc

# Arco que sai de `start` no sentido `direction` e termina em `end`, escrito
# como uma ou duas Béziers cúbicas: [início, c1, c2, fim].

const MAX_PIECE: float = PI * 1.01 # até meia-volta é um trecho só
const STRAIGHT_SNAP: float = PI / 60.0 # 3 graus


# Quanto o arco gira, com sinal. A corda faz metade desse ângulo com a saída.
static func turn(start: Vector2, direction: Vector2, end: Vector2) -> float:
	var half := direction.angle_to(end - start)
	return 0.0 if absf(half) < STRAIGHT_SNAP else half * 2.0


static func cubic(start: Vector2, direction: Vector2, end: Vector2) -> Array:
	var angle := turn(start, direction, end)
	if angle == 0.0:
		var controls := RoadGeometry.straight_controls(start, end)
		return [start, controls[0], controls[1], end]
	var radius := start.distance_to(end) / (2.0 * sin(absf(angle) / 2.0))
	var reach := 4.0 / 3.0 * tan(absf(angle) / 4.0) * radius
	return [start, start + direction * reach, end - direction.rotated(angle) * reach, end]


static func pieces(start: Vector2, direction: Vector2, end: Vector2) -> Array:
	var angle := turn(start, direction, end)
	if absf(angle) <= MAX_PIECE:
		return [cubic(start, direction, end)]
	# Meio do arco: a corda até ele faz um quarto do giro com a saída.
	var radius := start.distance_to(end) / (2.0 * sin(absf(angle) / 2.0))
	var middle := start + direction.rotated(angle / 4.0) * 2.0 * radius * sin(absf(angle) / 4.0)
	return [cubic(start, direction, middle), cubic(middle, direction.rotated(angle / 2.0), end)]


# Sentido da via que passa pelo ponto, apontando para `toward`; zero se não houver.
static func road_direction(net: RoadNetwork, anchor: Dictionary, toward: Vector2) -> Vector2:
	var along: Array[Vector2] = []
	if anchor.segment >= 0:
		var s: Dictionary = net.segments[anchor.segment]
		along.append(RoadGeometry.direction_at(net.nodes[s.a].position, s.c1, s.c2,
			net.nodes[s.b].position, anchor.t))
	elif anchor.node >= 0 and net.nodes[anchor.node].segments.size() > 1:
		for id in net.nodes[anchor.node].segments:
			var points: PackedVector2Array = net.segments[id].points
			along.append(points[0].direction_to(points[1]) if net.segments[id].a == anchor.node
				else points[-1].direction_to(points[-2]))
	var best := Vector2.ZERO
	for direction in along:
		for candidate in [direction, -direction]:
			if best == Vector2.ZERO or candidate.dot(toward) > best.dot(toward):
				best = candidate
	return best


# Liga duas direções dadas (faz "S"): usada para entrar em outra via.
static func joined(start: Vector2, departure: Vector2, end: Vector2, arrival: Vector2) -> Array:
	var reach := start.distance_to(end) * 0.39
	return [start, start + departure * reach, end - arrival * reach, end]


# Planos dos trechos, conferidos em uma cópia da rede.
static func plans(net: RoadNetwork, curves: Array, type: RoadType, ramp: bool = false) -> Array:
	var trial := net.copy()
	var result: Array = []
	for c in curves:
		var plan := RoadPlanner.plan_cubic(trial, c[0], c[1], c[2], c[3], type, 1.0, ramp)
		result.append(plan)
		if trial.apply(plan).is_empty():
			break
	trial.free()
	return result


# Constrói todos os trechos ou nenhum.
static func build(net: RoadNetwork, curves: Array, type: RoadType, ramp: bool = false) -> bool:
	if plans(net, curves, type, ramp).any(func(p): return not p.ok()):
		return false
	for c in curves:
		net.apply(RoadPlanner.plan_cubic(net, c[0], c[1], c[2], c[3], type, 1.0, ramp))
	return true
