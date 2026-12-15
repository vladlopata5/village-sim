extends Node3D
## Preview only: no collider, entity, resource container or navigation registration.
const Grid = preload("res://scripts/build_grid.gd")
var placement: RefCounted
var entrance_view := MeshInstance3D.new()
var box_view := MeshInstance3D.new()
var cells_view := MeshInstance3D.new()
var _ui: Control
var _camera: Camera3D
var _hint: PanelContainer
var _hint_text: Label
var material := StandardMaterial3D.new()
var _size := Vector2i.ZERO
func setup(model: RefCounted, ui: Control = null, camera: Camera3D = null) -> void:
	placement = model
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.no_depth_test = true # Invalid overlap preview must remain visible through the existing building.
	add_child(entrance_view)
	var platform := BoxMesh.new()
	platform.size = Vector3(1,0.08,1)
	platform.material=material
	entrance_view.mesh=platform
	add_child(box_view)
	add_child(cells_view)
	_ui = ui
	_camera = camera
	if _ui != null:
		_hint = PanelContainer.new()
		_hint.theme_type_variation = &"WindowPanel"
		_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_hint.z_index = 3
		_hint_text = Label.new()
		_hint_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_hint_text.custom_minimum_size.x = 224
		_hint_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_hint_text.add_theme_font_size_override("font_size",13)
		_hint.add_child(_hint_text)
		_ui.add_child(_hint)
		_hint.hide()
	refresh()
func refresh() -> void:
	visible = placement.is_active() and placement.has_ground_position
	if not visible:
		if is_instance_valid(_hint): _hint.hide()
		return
	position = placement.world_position
	var size: Vector2i = placement.grid.rotated_size(placement.selected_definition.footprint_cells, placement.quarter_turns)
	if size != _size:
		_size = size
		var box := BoxMesh.new()
		box.size = Vector3(size.x * Grid.CELL_SIZE, 0.6, size.y * Grid.CELL_SIZE)
		box.material = material
		box_view.mesh = box
		box_view.position.y = 0.3
		var lines := ImmediateMesh.new()
		lines.surface_begin(Mesh.PRIMITIVE_LINES, material)
		var width := size.x * Grid.CELL_SIZE
		var depth := size.y * Grid.CELL_SIZE
		for x in range(size.x + 1):
			lines.surface_add_vertex(Vector3(x * Grid.CELL_SIZE - width/2,0.04,-depth/2))
			lines.surface_add_vertex(Vector3(x * Grid.CELL_SIZE - width/2,0.04,depth/2))
		for z in range(size.y + 1):
			lines.surface_add_vertex(Vector3(-width/2,0.04,z * Grid.CELL_SIZE - depth/2))
			lines.surface_add_vertex(Vector3(width/2,0.04,z * Grid.CELL_SIZE - depth/2))
		lines.surface_end()
		cells_view.mesh = lines
	var entrance: Rect2 = placement.proposed_entrance_zone()
	entrance_view.global_position=Vector3(entrance.get_center().x,0.04,entrance.get_center().y)
	var reason: String = placement.validation_reason()
	material.albedo_color = Color(0.2,0.9,0.45,0.5) if reason.is_empty() else Color(1,0.2,0.2,0.5)
	_show_rejection(reason)

func _show_rejection(reason: String) -> void:
	if not is_instance_valid(_hint): return
	if reason.is_empty() or _camera.is_position_behind(global_position):
		_hint.hide()
		return
	if reason != _hint_text.text:
		_hint_text.text = reason
		_hint.reset_size()
	var anchor := _camera.unproject_position(global_position + Vector3.UP*0.6)
	var point: Variant = _ui.placement_hint_position(anchor,_hint.size)
	_hint.visible = point is Vector2
	if _hint.visible: _hint.global_position = point

func _exit_tree() -> void:
	if is_instance_valid(_hint): _hint.queue_free()
