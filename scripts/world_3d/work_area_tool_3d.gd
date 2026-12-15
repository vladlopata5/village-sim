extends Node3D
## Editing state and map interaction. Only Main commits its validated result.
const Region = preload("res://scripts/cell_region.gd")
const View = preload("res://scripts/world_3d/cell_region_view_3d.gd")
const Area = preload("res://scripts/work_area.gd")
const Coordinates = preload("res://scripts/world_3d/world_coordinates.gd")
const Grid = preload("res://scripts/build_grid.gd")
const Balance = preload("res://scripts/balance_config.gd")
const Handles := [Vector2i(-1,-1), Vector2i(0,-1), Vector2i(1,-1), Vector2i(-1,0), Vector2i.ZERO,
	Vector2i(1,0), Vector2i(-1,1), Vector2i(0,1), Vector2i(1,1)]
enum Tool { TRANSFORM, ADD, ERASE }
signal changed

var edited_area: Area
var edited_revision := -1
var edited_presentation := -1
var draft_name := ""
var draft_color := 0
var _original_name := ""
var _original_color := 0
var _original_region: Region
var _stroke_start: Region
var _undo: Array[Region] = []
var resident_id := ""
var preview: Region
var tool := Tool.TRANSFORM
var brush_size := 3
var feedback := ""
var _registry: RefCounted
var _outline := View.new()
var _brush := View.new()
var _handles: Array[MeshInstance3D] = []
var _drag_region: Region
var _drag_handle := Vector2i.ZERO
var _anchor := Vector2.ZERO
var _last_delta := Vector2i.ZERO
var _last_brush: Variant
var _hover_cell: Variant
var _painting := false
var _editable := false

func _ready() -> void:
	add_child(_outline)
	add_child(_brush)
	for direction in Handles:
		var handle := MeshInstance3D.new()
		var box := BoxMesh.new()
		var side := 0.64 if direction == Vector2i.ZERO else 0.44
		box.size = Vector3(side, 0.11, side)
		handle.mesh = box
		handle.material_override = View.material(Color("#ffc670") if direction == Vector2i.ZERO else Color("#8ceeff"))
		handle.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_handles.append(handle)
		add_child(handle)
	hide()

func start(registry: RefCounted, focus: Vector3, for_resident: String = "", area: Area = null, initial_region: Region = null, initial_name := "") -> void:
	_registry = registry
	edited_area = area
	edited_revision = area.revision if area != null else -1
	edited_presentation = area.presentation_revision if area != null else -1
	_original_name = area.display_name if area != null else initial_name
	if _original_name.is_empty(): _original_name = registry.next_name()
	_original_color = area.color_index if area != null else registry.next_color()
	draft_name = _original_name
	draft_color = _original_color
	resident_id = for_resident
	tool = Tool.TRANSFORM
	feedback = ""
	end_drag()
	_hover_cell = null
	if area != null:
		preview = area.region
	elif initial_region != null:
		preview = initial_region
	else:
		var size: Vector2i = Balance.WORK_AREA_INITIAL_SIZE.min(Balance.WORK_AREA_MAX_SIZE).min(_registry.grid.grid_size())
		size.x = mini(size.x, Balance.WORK_AREA_MAX_CELLS)
		size.y = mini(size.y, floori(float(Balance.WORK_AREA_MAX_CELLS) / size.x))
		var center: Vector2i = _registry.grid.world_to_cell(focus)
		var start_cell := (center - Vector2i(Vector2(size) * 0.5)).clamp(Vector2i.ZERO, _registry.grid.grid_size() - size)
		preview = Region.new(_registry.grid, Region.rectangle(Rect2i(start_cell, size)))
	feedback = _registry.validation_error(preview)
	_original_region = preview
	_undo.clear()
	set_editable(true)
	_draw()

func active() -> bool: return preview != null

func dirty() -> bool:
	return active() and (not preview.same_cells(_original_region) or draft_name != _original_name or draft_color != _original_color)

func rename_draft(value: String) -> bool:
	if not active() or not Area.valid_name(value): return false
	draft_name = value.strip_edges()
	changed.emit()
	return true

func choose_color(index: int) -> void:
	if not active() or index < 0 or index >= Area.PALETTE.size() or draft_color == index: return
	draft_color = index
	_update_color()
	changed.emit()

func undo_geometry() -> void:
	if not active(): return
	end_drag()
	if _undo.is_empty(): return
	preview = _undo.pop_back()
	feedback = ""
	_draw()

func cancel() -> void:
	end_drag()
	preview = null
	_original_region = null
	_undo.clear()
	edited_area = null
	edited_revision = -1
	resident_id = ""
	_hover_cell = null
	_outline.show_region(null)
	_brush.show_region(null)
	if _brush.has_meta("rect"): _brush.remove_meta("rect")
	hide()
	changed.emit()

func set_editable(value: bool) -> void:
	_editable = value and active()
	visible = _editable
	if not _editable: end_drag()
	_refresh_brush()

func select_tool(value: int) -> void:
	if value == tool: return
	end_drag()
	tool = value
	feedback = ""
	_draw()

func adjust_brush(amount: int) -> void:
	if tool == Tool.TRANSFORM: return
	var next := clampi(brush_size + amount, 1, Balance.WORK_AREA_MAX_BRUSH_SIZE)
	if next == brush_size: return
	brush_size = next
	_refresh_brush(true)
	changed.emit()

func press(point: Vector3, screen: Vector2, camera: Camera3D) -> void:
	if not _editable: return
	var cell: Vector2i = preview.grid.world_to_cell(point)
	if tool != Tool.TRANSFORM:
		_stroke_start = preview
		_painting = true
		_last_brush = null
		pointer(point)
		return
	var closest := 13.0
	for index in _handles.size():
		var handle := _handles[index]
		if camera.is_position_behind(handle.global_position): continue
		var distance := screen.distance_to(camera.unproject_position(handle.global_position))
		if distance > closest: continue
		closest = distance
		_drag_handle = Handles[index]
		_drag_region = preview
		_stroke_start = preview
		_anchor = Coordinates.world_plane(point)
		_last_delta = Vector2i.ZERO

func end_drag() -> void:
	if _stroke_start != null and preview != null and not preview.same_cells(_stroke_start):
		_undo.append(_stroke_start)
	_stroke_start = null
	_drag_region = null
	_painting = false
	_last_brush = null

func pointer(point: Variant) -> void:
	if not _editable: return
	if point == null:
		_set_hover(null)
		_last_brush = null
		return
	var cell: Vector2i = preview.grid.world_to_cell(point)
	if _drag_region != null:
		var delta := Vector2i(((Coordinates.world_plane(point) - _anchor) / Grid.CELL_SIZE).round())
		if delta != _last_delta:
			_last_delta = delta
			_transform(delta)
		return
	_set_hover(cell)
	if _painting and cell != _last_brush:
		var previous = cell if _last_brush == null else _last_brush
		_last_brush = cell
		_paint_line(previous, cell)

func _transform(delta: Vector2i) -> void:
	var rect := _drag_region.bounds
	if _drag_handle == Vector2i.ZERO:
		rect.position += delta
		if not _check_bounds(rect): return
		_accept(_drag_region.translated(delta))
		return
	var low := rect.position
	var high := rect.end
	if _drag_handle.x < 0: low.x += delta.x
	if _drag_handle.y < 0: low.y += delta.y
	if _drag_handle.x > 0: high.x += delta.x
	if _drag_handle.y > 0: high.y += delta.y
	rect = Rect2i(low, high - low)
	if _check_bounds(rect): _accept(_drag_region.resized(rect))

func _check_bounds(rect: Rect2i) -> bool:
	if rect.size.x <= 0 or rect.size.y <= 0: _report("Нужна хотя бы одна клетка")
	elif not _registry.grid_bounds().encloses(rect): _report("За пределами карты")
	elif rect.size.x > Balance.WORK_AREA_MAX_SIZE.x or rect.size.y > Balance.WORK_AREA_MAX_SIZE.y:
		_report("Достигнут предел ширины или высоты")
	else: return true
	return false

func _paint_line(from: Vector2i, to: Vector2i) -> void:
	var points := {}
	for cell in preview.cells: points[cell] = true
	if not _registry.grid_bounds().encloses(_brush_rect(from)) or not _registry.grid_bounds().encloses(_brush_rect(to)):
		_report("Кисть ограничена краем карты")
		return
	var difference := to - from
	var steps := maxi(absi(difference.x), absi(difference.y))
	for index in range(steps + 1):
		var cell := from if steps == 0 else Vector2i(Vector2(from).lerp(Vector2(to), float(index) / steps).round())
		for brush_cell in Region.rectangle(_brush_rect(cell)):
			if tool == Tool.ADD: points[brush_cell] = true
			else: points.erase(brush_cell)
	_accept(points.keys())

func _accept(cells: Array) -> void:
	var shape := Region.new(_registry.grid, cells)
	var error: String = _registry.validation_error(shape)
	if not error.is_empty():
		_report(error)
		return
	if shape.same_cells(preview):
		_report("")
		return
	preview = shape
	feedback = ""
	_draw()

func _report(message: String) -> void:
	if feedback == message: return
	feedback = message
	_update_color()
	changed.emit()

func _brush_rect(cell: Vector2i) -> Rect2i:
	return Rect2i(cell - Vector2i.ONE * floori(brush_size * 0.5), Vector2i.ONE * brush_size)

func _set_hover(cell: Variant) -> void:
	if _hover_cell == cell: return
	_hover_cell = cell
	_refresh_brush()

func _refresh_brush(force: bool = false) -> void:
	var show_brush := _editable and tool != Tool.TRANSFORM and _hover_cell != null
	_brush.visible = show_brush
	if not show_brush: return
	var box := _brush_rect(_hover_cell)
	if force or _brush.get_meta("rect", Rect2i()) != box:
		_brush.set_meta("rect", box)
		_brush.show_region(Region.new(_registry.grid, Region.rectangle(box.intersection(_registry.grid_bounds()))))
	_update_color()

func _update_color() -> void:
	var area_color: Color = Area.PALETTE[draft_color]
	_outline.set_fill_color(Color(area_color, 0.26))
	_outline.set_outline_color(area_color if feedback.is_empty() else Color("#ff946b"))
	if _brush.visible:
		var valid: bool = _registry.grid_bounds().encloses(_brush_rect(_hover_cell)) and feedback.is_empty()
		var color := (Color("#a8ef82") if tool == Tool.ADD else Color("#ff9c7e")) if valid else Color("#ff604b")
		_brush.set_outline_color(color)
		_brush.set_fill_color(Color(color, 0.25))

func _draw() -> void:
	_outline.show_region(preview)
	var rect := preview.bounds
	var origin := preview.grid.bounds.position
	for index in _handles.size():
		var direction: Vector2i = Handles[index]
		var offset := Vector2(rect.position) + (Vector2(direction) + Vector2.ONE) * 0.5 * Vector2(rect.size)
		var point := origin + offset * Grid.CELL_SIZE
		_handles[index].position = Vector3(point.x, 0.12, point.y)
		_handles[index].visible = tool == Tool.TRANSFORM
	_refresh_brush()
	_update_color()
	changed.emit()
