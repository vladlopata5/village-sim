extends RefCounted
## Shared compact markers for rows, palette and area headings.
const Area = preload("res://scripts/work_area.gd")
static var _dots: Array[Texture2D] = []
static var _target: Texture2D

static func dot(index: int) -> Texture2D:
	if _dots.is_empty():
		for color in Area.PALETTE:
			var image := Image.create_empty(14, 14, false, Image.FORMAT_RGBA8)
			for y in 14:
				for x in 14:
					var edge := Vector2(x - 6.5, y - 6.5).length()
					if edge < 7.0: image.set_pixel(x, y, Color(color, clampf(7.0 - edge, 0.0, 1.0)))
			_dots.append(ImageTexture.create_from_image(image))
	return _dots[index]

static func target() -> Texture2D:
	if _target != null: return _target
	var image := Image.create_empty(20,20,false,Image.FORMAT_RGBA8)
	for y in 20:
		for x in 20:
			var point := Vector2(x - 9.5, y - 9.5)
			var radius := point.length()
			var axis := minf(absf(point.x), absf(point.y))
			var alpha := maxf(1.0 - absf(radius - 6.0), (1.4 - axis) if radius > 3.0 and radius < 9.5 else 0.0)
			if alpha > 0.0: image.set_pixel(x,y,Color(0.74,0.88,0.94,clampf(alpha,0.0,1.0)))
	_target = ImageTexture.create_from_image(image)
	return _target
