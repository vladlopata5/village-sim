extends "res://tests/test_work_meal_events.gd"

func _run() -> void:
	for context_index in 2:
		for combination in legacy_combinations(context_index):
			var f:=story(context_index,combination)
			var definition:=definition_for(f,story_id(context_index,combination))
			var random:=RandomNumberGenerator.new();random.seed=73921+100*context_index+combination
			f.service.executor.rng=random
			var counts: Array=[0,0,0,0]
			for iteration in 10000:
				var chosen: Dictionary=f.service.executor._choose(definition)
				var mask := 0
				for side in 2:
					var owner: String="actor" if side==0 else "other"
					var remembered: bool=chosen.items.any(func(item):return item.description.op=="memory.add" and item.description.owner.role==owner)
					var moodlet: bool=chosen.items.any(func(item):return item.description.op=="moodlet.add" and item.description.owner.role==owner)
					if remembered:mask|=1<<side
					check(moodlet==(remembered and combination in [0,8]),"Statistical choices never detach a moodlet from its corresponding memory")
				counts[mask]+=1
			var expected: Array=[.25,.25,.25,.25] if combination in [0,8] else [.5,.5,0,0] if combination==1 else [.5,0,.5,0] if combination==2 else [1.0,0,0,0]
			for mask in 4:check(absf(counts[mask]/10000.0-expected[mask])<.02,"Observed 50-percent marginals and independent joint outcomes match the definition")
			print("WORK_MEAL_PROBABILITY ",JSON.stringify({"id":definition.id,"sample":10000,"memory_outcomes":counts,"expected":expected}))
			cleanup(f)
	print("WORK/MEAL probabilities: %d checks, %d failures"%[checks,failures])
	quit(int(failures!=0))
