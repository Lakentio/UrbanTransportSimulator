class_name RoadArc

# Arco que sai de `start` no sentido `direction` e termina em `end`, escrito
# como uma ou duas Béziers cúbicas: [início, c1, c2, fim].

const MAX_PIECE: float = PI * 0.55 # acima disso um trecho só perde a forma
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


# Planos dos trechos, conferidos em uma cópia da rede.
static func plans(net: RoadNetwork, curves: Array, type: RoadType) -> Array:
	var trial := net.copy()
	var result: Array = []
	for c in curves:
		var plan := RoadPlanner.plan_cubic(trial, c[0], c[1], c[2], c[3], type, 1.0)
		result.append(plan)
		if trial.apply(plan).is_empty():
			break
	trial.free()
	return result


# Constrói todos os trechos ou nenhum.
static func build(net: RoadNetwork, curves: Array, type: RoadType) -> bool:
	if plans(net, curves, type).any(func(p): return not p.ok()):
		return false
	for c in curves:
		net.apply(RoadPlanner.plan_cubic(net, c[0], c[1], c[2], c[3], type, 1.0))
	return true
