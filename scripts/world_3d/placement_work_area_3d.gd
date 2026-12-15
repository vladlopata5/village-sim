extends Node3D
## Read-only world overlay. Markers use the same source positions as extraction.
const BuildingArea = preload("res://scripts/building_work_area.gd")
const Coords = preload("res://scripts/world_3d/world_coordinates.gd")
const View = preload("res://scripts/world_3d/cell_region_view_3d.gd")
const BuildingView = preload("res://scripts/world_3d/building_view_3d.gd")
const Types = preload("res://scripts/building_type.gd").Type
const Resources = preload("res://scripts/resource_type.gd").Type
const TreeData = preload("res://scripts/tree_data.gd")

var _area := View.new()
var _circle := Node3D.new()
var _circle_fill := MeshInstance3D.new()
var _circle_outline := MeshInstance3D.new()
var _circle_radius := 0.0
var _markers := MultiMeshInstance3D.new()
var _points := PackedVector3Array()
var _key: Array = []
var _resource_revision := -1
var _tree_revision := 0
var _rock_revision := 0
var _trees: Array
var _rocks: Array
var _mycelium: RefCounted
var region: RefCounted

func setup(trees: Array, rocks: Array, mycelium: RefCounted) -> void:
	_trees = trees
	_rocks = rocks
	_mycelium = mycelium
	add_child(_area)
	add_child(_circle)
	_circle.add_child(_circle_fill)
	_circle.add_child(_circle_outline)
	add_child(_markers)
	_circle_fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_circle_outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_circle_fill.material_override = View.material(Color(0.20,0.72,0.86,0.27))
	_markers.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var ring := TorusMesh.new()
	ring.inner_radius = 0.36
	ring.outer_radius = 0.48
	ring.rings = 16
	ring.ring_segments = 6
	ring.material = View.material(Color("#fff18c"))
	_markers.multimesh = MultiMesh.new()
	_markers.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_markers.multimesh.mesh = ring
	hide()

func trees_changed() -> void: _tree_revision += 1
func rocks_changed() -> void: _rock_revision += 1

func refresh(placement: RefCounted) -> void:
	visible = placement.is_active() and placement.has_ground_position and BuildingArea.supports_type(placement.selected_definition.type)
	if not visible: return
	var definition: RefCounted = placement.selected_definition
	var point: Vector3 = placement.world_position
	var size := BuildingArea.square_size(definition.type)
	var key := [definition.type,point,size,definition.work_radius,placement.grid]
	var moved := key != _key
	if moved:
		_key = key
		if size != Vector2i.ZERO:
			region = BuildingArea.square_region(placement.grid,point,size)
			_area.show_region(region,true)
		else:
			region = null
			_show_circle(point,definition.work_radius)
		_area.visible = region != null
		_circle.visible = region == null
	var revision := _source_revision(definition.type)
	if moved or revision != _resource_revision:
		_resource_revision = revision
		_show_sources(definition.type)

func _source_revision(type: int) -> int:
	match type:
		Types.LUMBERJACK_HUT: return _tree_revision
		Types.QUARRY, Types.CLAY_HUT: return _rock_revision
		Types.GATHERER_HUT: return _mycelium.revision
	return -1

func _show_circle(point: Vector3, radius: float) -> void:
	_circle.position = point + Vector3.UP * 0.022
	if radius == _circle_radius: return
	_circle_radius = radius
	var disk := CylinderMesh.new()
	disk.height = 0.005
	disk.top_radius = radius
	disk.bottom_radius = radius
	disk.cap_bottom = false
	_circle_fill.mesh = disk
	_circle_outline.mesh = BuildingView.make_work_area_mesh(radius)

func _show_sources(type: int) -> void:
	_points.clear()
	match type:
		Types.LUMBERJACK_HUT:
			for tree in _trees:
				if tree.state == TreeData.State.STANDING and region.contains(tree.position):
					_points.append(Coords.to_world(tree.position))
		Types.QUARRY, Types.CLAY_HUT:
			var resource := Resources.STONE if type == Types.QUARRY else Resources.CLAY
			for deposit in _rocks:
				if deposit.resource_type == resource and deposit.stock > 0 and region.contains(deposit.position):
					_points.append(Coords.to_world(deposit.position))
		Types.GATHERER_HUT:
			for cell in _mycelium.mushroom_cells():
				if region.has(cell): _points.append(region.grid.cell_to_world(cell))
	var instances := _markers.multimesh
	if _points.size() > instances.instance_count:
		instances.instance_count = maxi(_points.size(),instances.instance_count * 2)
	for i in _points.size():
		instances.set_instance_transform(i,Transform3D(Basis.IDENTITY,_points[i] + Vector3.UP * 0.105))
	instances.visible_instance_count = _points.size()
