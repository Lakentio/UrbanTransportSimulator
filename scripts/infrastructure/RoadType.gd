class_name RoadType
extends Resource

# Medidas e cores de um tipo de via, em metros (1 unidade = 1 m).

@export var display_name: String = "Rua local"
@export var lanes: int = 2
@export var asphalt_width: float = 8.0
@export var sidewalk_width: float = 2.5 # de cada lado
@export var median_width: float = 0.0 # canteiro central
@export var min_radius: float = 12.0 # curva mais fechada
@export var parking_width: float = 0.0 # estacionamento, de cada lado
# Distância do eixo ao centro de cada faixa, no mesmo sentido (mão direita).
@export var lane_offsets := PackedFloat32Array([2.0])
@export var far_pixels: float = 1.2 # largura mínima na tela, de longe
@export var far_color := Color(0.62, 0.63, 0.62)
@export var asphalt_color := Color(0.27, 0.28, 0.29)
@export var sidewalk_color := Color(0.70, 0.69, 0.65)
@export var curb_color := Color(0.45, 0.45, 0.43)
@export var line_color := Color(0.93, 0.80, 0.35)


func total_width() -> float:
	return asphalt_width + sidewalk_width * 2.0
