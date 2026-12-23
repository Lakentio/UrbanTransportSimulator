extends Node2D

# R: construir (início, fim, curvatura). X: apagar. ESC ou botão direito: voltar.

enum Mode { NONE, BUILD, DELETE }

const SNAP_PIXELS: float = 16.0
const PREVIEW_COLOR := Color(1.0, 0.85, 0.2, 0.8)
const DELETE_COLOR := Color(0.95, 0.25, 0.2, 0.9)

@onready var network: RoadNetwork = $"../RoadNetwork"

var mode := Mode.NONE
var _clicks: Array[Vector2] = [] # início e fim já escolhidos
var _mouse := Vector2.ZERO
var _label := Label.new()


func _ready() -> void:
	z_index = 5
	var layer := CanvasLayer.new()
	_label.position = Vector2(12, 34)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 6)
	layer.add_child(_label)
	add_child(layer)
	_set_mode(Mode.NONE)


func _set_mode(value: Mode) -> void:
	mode = value
	_clicks.clear()
	_label.text = [
		"R: construir estrada  |  X: apagar",
		"Construindo: início, fim e curvatura  |  ESC: cancelar",
		"Apagando: clique em uma estrada  |  ESC: sair",
	][mode]
	queue_redraw()


func _process(_delta: float) -> void:
	if mode != Mode.NONE:
		queue_redraw() # o zoom e a câmera mudam o encaixe sem mover o mouse


# Distância de encaixe constante na tela, em qualquer zoom.
func _snap_radius() -> float:
	return SNAP_PIXELS / get_viewport().get_canvas_transform().get_scale().x


func _snapped(position: Vector2) -> Vector2:
	var id := network.find_node(position, _snap_radius())
	return network.nodes[id].position if id >= 0 else position


# Ponto de controle que faz a curva passar pelo mouse; quase reta vira reta.
func _control_for(mouse: Vector2) -> Vector2:
	var middle := (_clicks[0] + _clicks[1]) / 2.0
	var closest := Geometry2D.get_closest_point_to_segment(mouse, _clicks[0], _clicks[1])
	if mouse.distance_to(closest) < _snap_radius():
		return middle
	return mouse * 2.0 - middle


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_R:
			_set_mode(Mode.BUILD)
		elif event.keycode == KEY_X:
			_set_mode(Mode.DELETE)
		elif event.keycode == KEY_ESCAPE:
			_set_mode(Mode.NONE)
		return
	if not event is InputEventMouse:
		return
	_mouse = make_input_local(event).position
	if mode == Mode.NONE or not event is InputEventMouseButton or not event.pressed:
		return
	if event.button_index == MOUSE_BUTTON_RIGHT:
		# Desfaz o último clique; sem cliques, sai da ferramenta.
		if _clicks.is_empty():
			_set_mode(Mode.NONE)
		else:
			_clicks.pop_back()
	elif event.button_index == MOUSE_BUTTON_LEFT:
		_click(_mouse)
	else:
		return # a roda do mouse continua com a câmera
	get_viewport().set_input_as_handled()
	queue_redraw()


func _click(position: Vector2) -> void:
	if mode == Mode.DELETE:
		network.remove_segment(network.find_segment(position, _snap_radius()))
	elif _clicks.size() < 2:
		var point := _snapped(position)
		if _clicks.is_empty() or point.distance_to(_clicks[0]) >= RoadNetwork.MIN_LENGTH:
			_clicks.append(point)
	else:
		var end := _clicks[1]
		if network.add_road(_clicks[0], _control_for(position), end, _snap_radius()) >= 0:
			# A próxima via começa onde esta terminou.
			_clicks.assign([end])


func _draw() -> void:
	var radius := _snap_radius() / 2.0
	if mode == Mode.DELETE:
		var id := network.find_segment(_mouse, _snap_radius())
		if id >= 0:
			draw_polyline(network.segments[id].points, DELETE_COLOR, 24.0, true)
	elif mode == Mode.BUILD:
		draw_circle(_snapped(_mouse), radius, PREVIEW_COLOR, false, radius / 4.0)
		for point in _clicks:
			draw_circle(point, radius / 2.0, PREVIEW_COLOR)
		if _clicks.size() == 1:
			draw_line(_clicks[0], _snapped(_mouse), PREVIEW_COLOR, 12.0, true)
		elif _clicks.size() == 2:
			var points := RoadNetwork.curve_points(_clicks[0], _control_for(_mouse), _clicks[1])
			draw_polyline(points, PREVIEW_COLOR, 24.0, true)
