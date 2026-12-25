extends Node2D

# Carros decorativos (4,5 x 2 m), que servem de régua enquanto não existe a
# simulação de tráfego: andam na mão direita e sorteiam o caminho em cada nó.
# Não evitam uns aos outros. V liga e desliga.

const CAR := Vector2(4.5, 2.0)
const SPEED: float = 11.0 # m/s, cerca de 40 km/h
const METERS_PER_CAR: float = 70.0
const MAX_CARS: int = 300
const MIN_ZOOM: float = 0.6
const COLORS: Array[Color] = [
	Color(0.90, 0.90, 0.92), Color(0.75, 0.22, 0.20),
	Color(0.22, 0.42, 0.72), Color(0.93, 0.72, 0.18),
]

@onready var network: RoadNetwork = $"../RoadNetwork"

var _cars: Array[Dictionary] = []
var _lengths := {} # id do segmento -> metros
var _total := 0.0


func _ready() -> void:
	network.segment_added.connect(_add)
	network.segment_removed.connect(_remove)


func _add(id: int) -> void:
	var points: PackedVector2Array = network.segments[id].points
	var length := 0.0
	for i in points.size() - 1:
		length += points[i].distance_to(points[i + 1])
	_lengths[id] = length
	_total += length


func _remove(id: int) -> void:
	_total -= _lengths.get(id, 0.0)
	_lengths.erase(id)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_V:
		visible = not visible


func _process(delta: float) -> void:
	_cars = _cars.filter(func(car): return _lengths.has(car.segment))
	var wanted := mini(int(_total / METERS_PER_CAR), MAX_CARS)
	if _cars.size() > wanted:
		_cars.resize(wanted)
	while _cars.size() < wanted:
		var id: int = _lengths.keys().pick_random()
		_cars.append({"segment": id, "forward": randf() < 0.5, "at": randf() * _lengths[id],
			"lane": randi() % 2, "color": COLORS.pick_random()})
	for car in _cars:
		car.at += SPEED * delta
		if car.at >= _lengths[car.segment]:
			_turn(car)
	queue_redraw()


# No fim do trecho, segue por outro; em rua sem saída, faz o retorno.
func _turn(car: Dictionary) -> void:
	var segment: Dictionary = network.segments[car.segment]
	var node: int = segment.b if car.forward else segment.a
	var options: Array = network.nodes[node].segments.filter(func(id): return id != car.segment)
	car.at = 0.0
	if not options.is_empty():
		car.segment = options.pick_random()
		car.forward = network.segments[car.segment].a == node
	else:
		car.forward = not car.forward


func _draw() -> void:
	if get_viewport().get_canvas_transform().get_scale().x < MIN_ZOOM:
		return
	for car in _cars:
		if not network.segments.has(car.segment):
			continue # removido depois do último _process
		var segment: Dictionary = network.segments[car.segment]
		var points: PackedVector2Array = segment.points
		var offsets: PackedFloat32Array = segment.type.lane_offsets
		var left: float = car.at if car.forward else _lengths[car.segment] - car.at
		var i := 0
		while i < points.size() - 2 and left > points[i].distance_to(points[i + 1]):
			left -= points[i].distance_to(points[i + 1])
			i += 1
		var along := points[i].direction_to(points[i + 1])
		var position_on_road := points[i] + along * left
		if not car.forward:
			along = -along
		var right := -along.orthogonal()
		draw_set_transform(position_on_road + right * offsets[car.lane % offsets.size()], along.angle())
		draw_rect(Rect2(-CAR / 2.0, CAR), car.color)
		draw_rect(Rect2(0.3, -0.8, 1.0, 1.6), Color(0.15, 0.20, 0.28)) # para-brisa
