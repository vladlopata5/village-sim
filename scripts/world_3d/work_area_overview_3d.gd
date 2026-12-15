extends Node3D
## Cached shapes for the optional settlement-wide map overlay.
const View = preload("res://scripts/world_3d/cell_region_view_3d.gd")
var _areas: RefCounted
var _overlays: Dictionary[StringName, Node3D] = {}
var _active: StringName
var enabled := false

func setup(areas: RefCounted) -> void:
	_areas = areas
	_areas.changed.connect(_refresh)
	_areas.presentation_changed.connect(_refresh)
	hide()

func set_enabled(value: bool) -> void:
	if enabled == value: return
	enabled = value
	visible = enabled
	_refresh()

func set_active(id: StringName) -> void:
	if id == _active: return
	_active = id
	if enabled:
		for key in _overlays: _overlays[key].visible = key != _active

func _refresh() -> void:
	for id in _overlays.keys():
		if _areas.get_area(id) == null:
			_overlays[id].queue_free()
			_overlays.erase(id)
	if not enabled: return
	for area in _areas.all():
		if not _overlays.has(area.id):
			var view := View.new()
			add_child(view)
			_overlays[area.id] = view
		var overlay = _overlays[area.id]
		overlay.visible = area.id != _active
		# Keep overlapping fills legible while the active shape is drawn above them.
		overlay.position.y = -0.025 + (area.get_instance_id() % 29) * 0.001
		overlay.show_region(area.region)
		overlay.set_outline_color(area.color.darkened(0.28))
		overlay.set_fill_color(Color(area.color,0.12))
