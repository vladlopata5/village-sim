extends RefCounted
## Temporary spatial observer, using existing movement traces, not a tick scan.
const Animal=preload("res://scripts/animal_data.gd")
const Unlocks=preload("res://scripts/building_unlocks.gd")
const T=preload("res://scripts/building_type.gd").Type
const RADIUS=5.0*preload("res://scripts/build_grid.gd").CELL_SIZE
var _world: Node
var _rows: Dictionary={}
var _buckets: Dictionary={}
var distance_checks:=0
var observing:=false
func setup(world: Node) -> void:
	_world=world
	world.building_unlocks.unlocked.connect(_opened)
	world.player_control.residents_changed.connect(_sync)
	_sync()
func _opened(type: int) -> void:
	if type==T.SHEPHERD_HUT:stop()
func _bucket(point: Vector3) -> Vector2i:return Vector2i(floori(point.x/RADIUS),floori(point.z/RADIUS))
func _sync() -> void:
	stop(false)
	if _world.building_unlocks.is_unlocked(T.SHEPHERD_HUT):return
	observing=true
	for runtime in _world.resident_runtimes:
		if _world.player_control.get_resident(runtime.data.id)==runtime.data and is_instance_valid(runtime.view) and runtime.view.is_inside_tree():_bind(runtime.view,false)
	for body in _world.animal_executors:
		if is_instance_valid(body) and body.is_inside_tree() and not body.is_queued_for_deletion():_bind(body,true)
	for row in _rows.values():
		if not observing:break
		var body: Node3D=row.body.get_ref()
		if body!=null:_moved(body.global_position,body.global_position,false,body.get_instance_id())
func _bind(body: Node3D, animal: bool) -> void:
	var key:=body.get_instance_id()
	var callback:=_moved.bind(key)
	_rows[key]={"body":weakref(body),"animal":animal,"bucket":_bucket(body.global_position),"callback":callback,"tracing":body.movement.trace_enabled}
	var cell: Vector2i=_rows[key].bucket
	if not _buckets.has(cell):_buckets[cell]=[]
	_buckets[cell].append(key)
	body.movement.trace_enabled=true
	body.movement.traversed.connect(callback)
	if not animal:
		var activity_callback:=_position_changed.bind(key)
		_rows[key]["activity_callback"]=activity_callback
		body.resident_data.activity_changed.connect(activity_callback)
func _position_changed(key: int) -> void:
	if not _rows.has(key):return
	var body: Node3D=_rows[key].body.get_ref()
	if body!=null:_moved(body.global_position,body.global_position,false,key)
func _moved(start: Vector3, end: Vector3, _finished: bool, key: int) -> void:
	if not observing or not _rows.has(key):return
	var row: Dictionary=_rows[key]
	var body: Node3D=row.body.get_ref()
	if body==null or not body.is_inside_tree() or body.is_queued_for_deletion():return
	var cell:=_bucket(end)
	if row.bucket!=cell:
		_buckets[row.bucket].erase(key)
		if _buckets[row.bucket].is_empty():_buckets.erase(row.bucket)
		if not _buckets.has(cell):_buckets[cell]=[]
		_buckets[cell].append(key);row.bucket=cell
	var low:=_bucket(start.min(end)-Vector3(RADIUS,0,RADIUS))
	var high:=_bucket(start.max(end)+Vector3(RADIUS,0,RADIUS))
	for y in range(low.y,high.y+1):
		for x in range(low.x,high.x+1):
			for candidate in _buckets.get(Vector2i(x,y),[]).duplicate():
				if not observing:return
				var other: Dictionary=_rows[candidate]
				if row.animal==other.animal:continue
				var target: Node3D=other.body.get_ref()
				if target==null or not target.is_inside_tree() or target.is_queued_for_deletion():continue
				var sheep: Node3D=body if row.animal else target
				var resident: Node3D=target if row.animal else body
				if sheep.data.status!=Animal.Status.WILD:continue
				if _world.player_control.get_resident(resident.resident_data.id)!=resident.resident_data:continue
				distance_checks+=1
				var point:=Vector2(target.global_position.x,target.global_position.z)
				var closest:=Geometry2D.get_closest_point_to_segment(point,Vector2(start.x,start.z),Vector2(end.x,end.z))
				if point.distance_squared_to(closest)<=RADIUS*RADIUS+0.000000001:
					_world._observe_work_result("sheep",String(sheep.data.id)+":"+str(sheep.get_instance_id()),resident.resident_data,1,Unlocks.identity(resident.resident_data))
func stop(disconnect_registry: bool=true) -> void:
	observing=false
	for row in _rows.values():
		var body: Node3D=row.body.get_ref()
		if body==null:continue
		if body.movement.traversed.is_connected(row.callback):body.movement.traversed.disconnect(row.callback)
		if row.has("activity_callback") and body.resident_data.activity_changed.is_connected(row.activity_callback):body.resident_data.activity_changed.disconnect(row.activity_callback)
		if not row.tracing and body.movement.traversed.get_connections().is_empty():body.movement.trace_enabled=false
	_rows.clear();_buckets.clear()
	if disconnect_registry and _world!=null:
		if _world.player_control.residents_changed.is_connected(_sync):_world.player_control.residents_changed.disconnect(_sync)
		if _world.building_unlocks.unlocked.is_connected(_opened):_world.building_unlocks.unlocked.disconnect(_opened)
