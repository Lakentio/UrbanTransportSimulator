extends CanvasLayer

# Barra de escala no canto inferior esquerdo: um comprimento redondo em metros.

const MAX_PIXELS: float = 160.0

var _control := Control.new()
var _zoom := 0.0


func _ready() -> void:
	_control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_control.draw.connect(_draw_bar)
	add_child(_control)


func _process(_delta: float) -> void:
	var zoom := get_viewport().get_canvas_transform().get_scale().x
	_control.position = Vector2(16, get_viewport().get_visible_rect().size.y - 20)
	if not is_equal_approx(zoom, _zoom):
		_zoom = zoom
		_control.queue_redraw()


func _draw_bar() -> void:
	var meters := 1.0
	for candidate in [2, 5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000, 10000]:
		if candidate * _zoom <= MAX_PIXELS:
			meters = candidate
	var width := meters * _zoom
	for pass_data in [[Color.BLACK, 5.0], [Color.WHITE, 2.0]]:
		_control.draw_line(Vector2.ZERO, Vector2(width, 0), pass_data[0], pass_data[1])
		for x in [0.0, width]:
			_control.draw_line(Vector2(x, -6), Vector2(x, 2), pass_data[0], pass_data[1])
	var text := "%d m" % meters if meters < 1000 else "%d km" % (meters / 1000)
	var font := ThemeDB.fallback_font
	_control.draw_string_outline(font, Vector2(4, -8), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, 6, Color.BLACK)
	_control.draw_string(font, Vector2(4, -8), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)
