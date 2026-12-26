class_name CurveDraft
extends RefCounted

# Curva em edição: duas pontas e duas alças. São dois arcos que se encontram no
# meio das alças, sem quina, o que permite curvas em "S" e chegar alinhado.

enum Handle { START, FIRST, SECOND, END }

const HANDLE_REACH: float = 0.4 # comprimento inicial da alça / distância

var points: Array[Vector2] = [] # indexado por Handle
var locked := [Vector2.ZERO, Vector2.ZERO] # direção presa de cada alça (ou zero)
var _cache_key := []
var _cache: Array = []


func _init(net: RoadNetwork, start: Dictionary, end: Dictionary) -> void:
	points = [start.position, Vector2.ZERO, Vector2.ZERO, end.position]
	_reset_handle(net, 0, start)
	_reset_handle(net, 1, end)


# A alça acompanha a via de onde sai; solta, aponta para a outra ponta.
func _reset_handle(net: RoadNetwork, side: int, anchor: Dictionary) -> void:
	var from: Vector2 = anchor.position
	var offset: Vector2 = points[Handle.END if side == 0 else Handle.START] - from
	var direction := offset.normalized()
	var best := -INF
	for exit in net.exit_directions(anchor):
		if exit.dot(offset) > best:
			best = exit.dot(offset)
			direction = exit
	# Numa ponta solta a alça fica presa à direção da via: não há como criar quina.
	var dead_end: bool = anchor.node >= 0 and net.nodes[anchor.node].segments.size() == 1
	locked[side] = direction if dead_end else Vector2.ZERO
	points[Handle.FIRST if side == 0 else Handle.SECOND] = from + direction * offset.length() * HANDLE_REACH


func move_handle(handle: int, position: Vector2, free: bool) -> void:
	var side := 0 if handle == Handle.FIRST else 1
	var origin := points[Handle.START if side == 0 else Handle.END]
	if not free and locked[side] != Vector2.ZERO:
		position = origin + locked[side] * maxf((position - origin).dot(locked[side]), 4.0)
	points[handle] = position


func move_end(net: RoadNetwork, anchor: Dictionary) -> void:
	points[Handle.END] = anchor.position
	_reset_handle(net, 1, anchor)


# Trechos a construir: [início, controle, fim].
func arcs() -> Array:
	var a := points[Handle.START]
	var b := points[Handle.END]
	var first := points[Handle.FIRST]
	var second := points[Handle.SECOND]
	var chord := a.direction_to(b)
	if absf(chord.cross(first - a)) < 0.5 and absf(chord.cross(second - a)) < 0.5:
		return [[a, (a + b) / 2.0, b]] # reta: um trecho só
	var joint := (first + second) / 2.0
	return [[a, first, joint], [joint, second, b]]


# Planos de todos os trechos, conferidos em uma cópia da rede.
func plans(net: RoadNetwork, type: RoadType) -> Array:
	var key := [points.duplicate(), type, net.revision]
	if key == _cache_key:
		return _cache
	var trial := net.copy()
	var result: Array = []
	for arc in arcs():
		var plan := RoadPlanner.plan(trial, arc[0], arc[1], arc[2], type, 1.0)
		result.append(plan)
		if trial.apply(plan).is_empty():
			break
	trial.free()
	_cache_key = key
	_cache = result
	return result


# Constrói tudo ou nada.
func build(net: RoadNetwork, type: RoadType) -> bool:
	var checked := plans(net, type)
	if checked.any(func(p): return not p.ok()):
		return false
	for arc in arcs():
		net.apply(RoadPlanner.plan(net, arc[0], arc[1], arc[2], type, 1.0))
	return true
