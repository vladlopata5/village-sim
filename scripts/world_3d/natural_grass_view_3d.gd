extends MultiMeshInstance3D
## One light batch; no per-tuft Nodes, physics, navigation or movement modifiers.
var grass: RefCounted
var _slots: Dictionary={}
var _cells: Array=[]
var _dirty: Dictionary={}
func setup(model: RefCounted) -> void:
	grass=model
	var tool:=SurfaceTool.new(); tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var blade:=BoxMesh.new(); blade.size=Vector3(0.025,0.22,0.035)
	for offset in [Vector3(-0.09,0.11,-0.04),Vector3(0.06,0.14,0.02),Vector3(0,0.10,0.10)]:
		tool.append_from(blade,0,Transform3D(Basis.IDENTITY,offset))
	multimesh=MultiMesh.new(); multimesh.transform_format=MultiMesh.TRANSFORM_3D
	multimesh.mesh=tool.commit(); multimesh.instance_count=grass.geometry.grid_size().x*grass.geometry.grid_size().y
	multimesh.visible_instance_count=0
	var material:=StandardMaterial3D.new(); material.albedo_color=Color("527c29"); material.roughness=1.0
	material_override=material; cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	grass.changed.connect(_queue); _queue(grass.cells()); flush()
func _queue(points: Array) -> void:
	var empty:=_dirty.is_empty()
	for cell in points: _dirty[cell]=true
	if empty and not _dirty.is_empty(): flush.call_deferred()
func _write(cell: Vector2i, index: int) -> void:
	multimesh.set_instance_transform(index,Transform3D(Basis.IDENTITY,grass.geometry.cell_to_world(cell)))
func flush() -> void:
	for cell in _dirty:
		if grass.has_grass(cell):
			if not _slots.has(cell): _slots[cell]=_cells.size(); _cells.append(cell)
			_write(cell,_slots[cell])
		elif _slots.has(cell):
			var index: int=_slots[cell]; var last: Vector2i=_cells.back()
			_cells.pop_back(); _slots.erase(cell)
			if index<_cells.size(): _cells[index]=last; _slots[last]=index; _write(last,index)
	multimesh.visible_instance_count=_cells.size(); _dirty.clear()
