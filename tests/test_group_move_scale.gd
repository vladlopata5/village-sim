extends SceneTree

const F = preload("res://tests/residents_ui_fixture.gd")
const Data = preload("res://scripts/resident_data.gd")
const C = preload("res://scripts/world_3d/world_coordinates.gd")
const Layout = preload("res://scripts/world_3d/group_move_positions.gd")
const Grid = preload("res://scripts/navigation_grid.gd")
const Intent = preload("res://scripts/resident_intent.gd")
var checks := 0
var failures := 0

func _initialize() -> void: call_deferred("run")

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func run() -> void:
	var world := F.create(self)
	world.set_process(false)
	world.set_physics_process(false)
	var actors: Array = world.resident_runtimes.duplicate()
	var origin := Vector3(-42,0,16)
	for i in 100:
		var point := origin + Vector3(float(i%10)*0.75,0,floorf(float(i)/10.0)*0.75)
		if i < actors.size():
			actors[i].view.global_position = point
		else:
			var actor = world.register_spawned_resident(Data.new("batch_%03d" % i,"Житель %d" % i,2000),point)
			actor.decision._deciding = true
			actor.view.set_physics_process(false)
			actors.append(actor)
	world.game_ui.open_window(&"residents")
	var table: Control = world.settlement_panel
	table.select_filtered()
	check(world.resident_selection.resident_ids.size()==100,"Select all includes the offscreen portion of the roster")
	world.game_ui.close_window()
	var navigation: RefCounted = world.navigation
	navigation.add_blocker(&"group_boundary_fixture",Rect2(-63,18,3,3))
	navigation.prepare_connectivity()
	var target := C.to_sim(Vector3(-61.5,0,19))
	var pc: RefCounted = world.player_control
	for count in [2,5,20,50,100]:
		var party := actors.slice(0,count)
		var ids := party.map(func(actor): return actor.data.id)
		var start := Time.get_ticks_usec()
		var plan: Dictionary = world._plan_group_move(ids,target)
		var plan_ms := (Time.get_ticks_usec()-start) / 1000.0
		check(plan.size()==count,"Full group receives destinations near the obstacle and map edge: %d" % count)
		var cells := {}
		for actor in party:
			if not plan.has(actor.data.id): continue
			var point := C.to_world(plan[actor.data.id])
			var cell: Vector2i = navigation.world_to_cell(point)
			check(not cells.has(cell) and navigation.can_reach_point(actor.view.get_world_position(),point),"Walkable reachable unique cell for " + actor.data.id)
			cells[cell] = true
		start = Time.get_ticks_usec()
		var accepted: bool = pc.move_group(plan)
		var issue_ms := (Time.get_ticks_usec()-start) / 1000.0
		check(accepted and party.all(func(actor): return actor.intents.current_intent.type==Intent.Type.MOVE_TO),"Batch enters ordinary player movement")
		start = Time.get_ticks_usec()
		for actor in party: actor.view.movement.advance(0.0)
		var route_ms := (Time.get_ticks_usec()-start) / 1000.0
		check(party.all(func(actor): return not actor.view.movement.raw_path.is_empty()),"Ordinary individual routing reaches every endpoint")
		print("Group %d: targets %.3f ms, issue %.3f ms, first individual routes %.3f ms" % [count,plan_ms,issue_ms,route_ms])
		for actor in party: actor.commands.cancel_current()
	var first: Node = actors[0]
	var second: Node = actors[1]
	var retained: RefCounted = first.intents.current_intent
	check(not pc.move_group({first.data.id:target,"missing":target}) and first.intents.current_intent==retained,"Invalid member prevents committing any movement")
	var starts: Array = []
	first.intents.forced_interrupt.connect(func(_previous): starts.append(second.commands.active_command != null),CONNECT_ONE_SHOT)
	check(pc.move_group(world._plan_group_move([first.data.id,second.data.id],target)) and starts == [true],"Both commands exist before starting the first interruption")
	var island := Grid.new(Rect2(0,0,40,20))
	var water := {}
	for y in island.grid_size().y:
		for x in range(34,46): water[Vector2i(x,y)] = true
	island.edit_terrain_cells(water)
	var starts_on_banks := {"left":Vector3(9,0,8),"right":Vector3(28,0,8)}
	check(Layout.plan(island,starts_on_banks,Vector3(31,0,9)).is_empty(),"A river prevents issuing movement to only the reachable members")
	world.free()
	print("Group movement: %d checks, %d failures" % [checks,failures])
	quit(int(failures>0))
