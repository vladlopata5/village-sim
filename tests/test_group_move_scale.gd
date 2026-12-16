extends SceneTree

const F = preload("res://tests/residents_ui_fixture.gd")
const Data = preload("res://scripts/resident_data.gd")
const C = preload("res://scripts/world_3d/world_coordinates.gd")
const Layout = preload("res://scripts/world_3d/group_move_positions.gd")
const Command = preload("res://scripts/player_command.gd")
const Budget = preload("res://scripts/world_3d/group_route_budget.gd")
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
		var route_usec := 0
		var frames := 0
		var pending := party.duplicate()
		while not pending.is_empty() and frames < count:
			start = Time.get_ticks_usec()
			for actor in pending: actor.view.movement.advance(0.0)
			pending = pending.filter(func(actor): return actor.view.movement.raw_path.is_empty())
			route_usec += Time.get_ticks_usec()-start
			frames += 1
			if not pending.is_empty(): await process_frame
		check(pending.is_empty(),"Ordinary individual routing reaches every endpoint")
		if count <= Budget.IMMEDIATE_GROUP_SIZE: check(frames==1,"Small groups build routes on the first step")
		print("Group %d: targets %.3f ms, issue %.3f ms, first individual routes %.3f ms across %d frames" % [count,plan_ms,issue_ms,route_usec / 1000.0,frames])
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
	await check_pending_commands(world,actors)
	world.free()
	await process_frame
	print("Group movement: %d checks, %d failures" % [checks,failures])
	quit(int(failures>0))

func check_pending_commands(world: Node, actors: Array) -> void:
	var pc: RefCounted = world.player_control
	var budget: RefCounted = pc._group_route_budget
	var party := actors.slice(0,Budget.IMMEDIATE_GROUP_SIZE+1)
	var ids := party.map(func(actor): return actor.data.id)
	var old: Dictionary = world._plan_group_move(ids,C.to_sim(Vector3(-39,0,21)))
	var replacement: Dictionary = world._plan_group_move(ids,C.to_sim(Vector3(-43,0,12)))
	await process_frame
	var frame := Engine.get_process_frames()
	check(budget.can_start(frame),"A new frame starts with a full routing budget")
	budget.record_elapsed(Budget.LIMIT_USEC)
	check(not budget.can_start(frame),"No new initial route starts after the frame budget is spent")
	check(pc.move_group(old),"All residents accept the order while routing is deferred")
	var prior: Array = party.map(func(actor): return actor.commands.active_command)
	var seen := {}
	for actor in party:
		var id: String = actor.data.id
		actor.view.movement.path_changed.connect(func(points):
			if not points.is_empty():
				if not seen.has(id): seen[id] = []
				seen[id].append(points[-1]))
		actor.view.movement.advance(0.1)
	check(seen.is_empty() and party.all(func(actor): return actor.commands.active_command != null and actor.intents.current_intent.type==Intent.Type.MOVE_TO),"Waiting actors retain the player intent without planning or resuming prior work")
	check(pc.move_group(replacement) and prior.all(func(command): return command.state==Command.State.CANCELLED),"Replacement immediately cancels all earlier commands")
	party[1].commands.cancel_current()
	pc.unregister_resident(ids[2])
	check(party[2].commands.active_command==null,"Unregistration cancels the pending command")
	var changed_target := C.to_world(replacement[ids[3]])
	world.navigation.add_blocker(&"changed_pending_target",Rect2(Vector2(changed_target.x,changed_target.z)-Vector2.ONE*0.1,Vector2.ONE*0.2))
	world.game_time.toggle_pause()
	for actor in party: actor.view.set_physics_process(true)
	world.game_time.set_speed(4)
	for tick in 3: await physics_frame
	check(seen.is_empty() and party[0].commands.active_command!=null,"Pause holds pending orders even when game speed changes")
	world.game_time.toggle_pause()
	for actor in party: actor.view.set_physics_process(false)
	await process_frame
	check(budget.can_start(Engine.get_process_frames()),"Deferred routes can start in the next rendered frame")
	for tick in party.size():
		for actor in party: actor.view.movement.advance(0.0)
		if seen.size() == party.size()-3: break
		await process_frame
	check(not seen.has(ids[1]) and not seen.has(ids[2]) and not seen.has(ids[3]),"Cancelled, removed and no-longer-reachable residents never calculate a stale route")
	check(party[3].commands.active_command==null,"Blocked endpoint fails through ordinary movement cancellation")
	for id: String in ids:
		if id in ids.slice(1,4): continue
		check(seen.get(id,[]) == [C.to_world(replacement[id])],"Only the latest route is planned for "+id)
	for actor in party: actor.commands.cancel_current()
