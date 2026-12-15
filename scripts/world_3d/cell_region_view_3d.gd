extends Node3D
## No colliders. Meshes change only when the displayed cell set changes.
const Grid = preload("res://scripts/build_grid.gd")
const Edges := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
const Corners := [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN]
var _fill := MeshInstance3D.new()
var _line := MeshInstance3D.new()
var _region: RefCounted
var _rectangle_fill: ArrayMesh
var _rectangle_line: ArrayMesh

func _ready() -> void:
	add_child(_fill)
	add_child(_line)
	_fill.material_override = material(Color(0.20, 0.72, 0.86, 0.27))
	_line.material_override = material(Color("#74e6ff"))
	_fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

static func material(color: Color) -> StandardMaterial3D:
	var result := StandardMaterial3D.new()
	result.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	result.cull_mode = BaseMaterial3D.CULL_DISABLED
	if color.a < 1.0: result.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	result.albedo_color = color
	return result

func set_fill_color(color: Color) -> void:
	_fill.material_override.albedo_color = color

func set_outline_color(color: Color) -> void:
	_line.material_override.albedo_color = color

func show_region(region: RefCounted, reuse_rectangle := false) -> void:
	if region == _region: return
	_region = region
	if region == null or region.cells.is_empty():
		_fill.mesh = null
		_line.mesh = null
		return
	if reuse_rectangle and region.bounds.get_area() == region.cells.size():
		_show_reusable_rectangle(region)
		return
	_fill.transform = Transform3D.IDENTITY
	_line.transform = Transform3D.IDENTITY
	var surface := SurfaceTool.new()
	var boundary := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	boundary.begin(Mesh.PRIMITIVE_LINES)
	if region.bounds.get_area() == region.cells.size():
		var low: Vector2 = region.grid.bounds.position + Vector2(region.bounds.position) * Grid.CELL_SIZE
		_add_quad(surface,boundary,low,Vector2(region.bounds.size) * Grid.CELL_SIZE,[true,true,true,true])
	else:
		for cell: Vector2i in region.cells:
			var low: Vector2 = region.grid.bounds.position + Vector2(cell) * Grid.CELL_SIZE
			var exposed := Edges.map(func(edge): return not region.has(cell + edge))
			_add_quad(surface,boundary,low,Vector2.ONE * Grid.CELL_SIZE,exposed)
	_fill.mesh = surface.commit()
	_line.mesh = boundary.commit()

func _show_reusable_rectangle(region: RefCounted) -> void:
	if _rectangle_fill == null:
		var surface := SurfaceTool.new()
		var boundary := SurfaceTool.new()
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		boundary.begin(Mesh.PRIMITIVE_LINES)
		_add_quad(surface,boundary,Vector2.ZERO,Vector2.ONE,[true,true,true,true])
		_rectangle_fill = surface.commit()
		_rectangle_line = boundary.commit()
	var low: Vector2 = region.grid.bounds.position + Vector2(region.bounds.position) * Grid.CELL_SIZE
	var size: Vector2 = Vector2(region.bounds.size) * Grid.CELL_SIZE
	var pose := Transform3D(Basis.from_scale(Vector3(size.x,1.0,size.y)),Vector3(low.x,0.0,low.y))
	_fill.transform = pose
	_line.transform = pose
	_fill.mesh = _rectangle_fill
	_line.mesh = _rectangle_line

func _add_quad(surface: SurfaceTool, boundary: SurfaceTool, low: Vector2, size: Vector2, exposed: Array) -> void:
	var vertices := PackedVector3Array()
	for corner: Vector2 in Corners:
		var p := low + corner * size
		vertices.append(Vector3(p.x, 0.065, p.y))
	for index in [0, 2, 1, 0, 3, 2]: surface.add_vertex(vertices[index])
	for index in Edges.size():
		if not exposed[index]: continue
		boundary.add_vertex(vertices[index] + Vector3.UP * 0.015)
		boundary.add_vertex(vertices[(index + 1) % 4] + Vector3.UP * 0.015)
