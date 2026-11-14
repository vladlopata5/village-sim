extends "res://tests/test_free_grass_mowing.gd"
class Rolls extends RefCounted:
	var value:=0.0
	var calls:=0
	func randf() -> float:calls+=1;return value
func wheat(world: Node) -> int:
	var total:=0
	for drop in world.ground_resources.drops:
		if drop.resource_type==R.WHEAT:total+=drop.amount
	return total
func run() -> void:
	for chance in [0.0,0.099999,0.1,0.99]:
		var e:=fixture();var w=e.world;var a=e.actor;var random=Rolls.new();random.value=chance;a.farmer.grain_rng=random
		check(w.warehouse_data.resources.get_amount(R.WHEAT)==0,"No starting grain")
		var growth_state: int=w.natural_grass._random.state
		check(a.farmer.request_work() and arrive(a),"Real grass operation")
		w.game_time.advance(10)
		check(straw(w)==1 and wheat(w)==int(chance<0.1),"Straw plus 10 percent grain")
		check(w.building_unlocks.is_unlocked(preload("res://scripts/building_type.gd").Type.FARM)==(chance<0.1),"Only actual grain opens farm")
		check(a.data.get_skill_xp(Skill.FARMING)==1 and random.calls==1 and w.natural_grass._random.state==growth_state,"XP precedes bonus and independent one draw")
		a.farmer._minute(w.game_time.total_minutes+10)
		check(random.calls==1 and wheat(w)==int(chance<0.1),"Duplicate no extra grain draw")
		if chance<0.1:
			var cell: Vector2i=e.cell+Vector2i(0,1)
			w.natural_grass._cells[cell]=true;w.natural_grass._notify([cell])
			check(a.farmer.request_work() and arrive(a),"Second mow after opening")
			w.game_time.advance(10)
			check(random.calls==2 and wheat(w)==2,"Grain remains available after farm opens")
		w.free()
	var cancel_e:=fixture();var cancel_w=cancel_e.world;var cancel_a=cancel_e.actor;var cancel_random=Rolls.new();cancel_a.farmer.grain_rng=cancel_random
	check(cancel_a.farmer.request_work() and arrive(cancel_a),"Cancelled mow starts")
	cancel_w.game_time.advance(3);cancel_a.farmer.cancel();cancel_w.game_time.advance(10)
	check(cancel_random.calls==0 and wheat(cancel_w)==0,"Cancelled operation has no roll")
	cancel_w.free()
	var blocked:=fixture();var blocked_w=blocked.world;var blocked_a=blocked.actor;var blocked_rng=Rolls.new();blocked_a.farmer.grain_rng=blocked_rng
	blocked_w.ground_resources.added.connect(func(drop):
		if drop.resource_type!=R.STRAW:return
		for y in range(-8,9):
			for x in range(-8,9):
				var target: Vector2i=blocked.cell+Vector2i(x,y)
				if blocked_w._ground_cell_allowed(target):blocked_w.ground_resources.try_place(R.LOG,50,target))
	check(blocked_a.farmer.request_work() and arrive(blocked_a),"Blocked extra grain fixture")
	blocked_w.game_time.advance(10)
	check(blocked_rng.calls==1 and wheat(blocked_w)==0 and not blocked_w.building_unlocks.is_unlocked(preload("res://scripts/building_type.gd").Type.FARM) and straw(blocked_w)==1,"Failed grain placement loses extra only, no reroll or unlock")
	blocked_w.free();print("Grain checks: ",checks," failures: ",failures);quit(1 if failures else 0)
