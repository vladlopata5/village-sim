extends RefCounted
## Three independent signals sampled in metres. Water raises the local moisture baseline.
var _moisture: FastNoiseLite
var _forest: FastNoiseLite
var _stone: FastNoiseLite

func _init(seed_value: int, wavelengths: Vector3) -> void:
	_moisture = _field(seed_value, "moisture", wavelengths.x)
	_forest = _field(seed_value, "forest", wavelengths.y)
	_stone = _field(seed_value, "stone", wavelengths.z)

static func _field(seed_value: int, layer: String, wavelength: float) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = ("%d/%s" % [seed_value,layer]).hash()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 1.0/wavelength
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 3
	return noise

func moisture(point: Vector2, water_distance: float) -> float:
	return lerpf(_value(_moisture,point),1.0,0.6*exp(-water_distance/8.0))

func forest(point: Vector2) -> float:
	return _value(_forest,point)

func stone(point: Vector2) -> float:
	return _value(_stone,point)

static func _value(field: FastNoiseLite, point: Vector2) -> float:
	return clampf(0.5+0.75*field.get_noise_2dv(point),0.0,1.0)
