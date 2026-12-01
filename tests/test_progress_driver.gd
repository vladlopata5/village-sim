extends SceneTree
const Data=preload("res://scripts/resident_data.gd")
const S=preload("res://scripts/skill_type.gd").Type
const Ops=preload("res://scripts/work_operation_skills.gd")
class Rolls extends RefCounted:
	var value:=0.0
	var calls:=0
	func randf() -> float:calls+=1;return value
var failures:=0
func check(ok: bool, message: String) -> void:
	if not ok:failures+=1;push_error(message)
func record(now: int, occurrence: String) -> Dictionary:
	return {"id":"progress_driver","type":"progress_driver","created_minute":now,"expires_at_minute":now+1440,"source_occurrence_id":occurrence,"context":{"display_name":"Двигатель прогресса"},"modifiers":[{"channel":"mood.offset","value":10},{"channel":"xp_double_chance","chance":0.5}]}
func _initialize() -> void:
	var a=Data.new("xp","Иван",22);var rolls=Rolls.new();a.xp_rng=rolls
	a.award_skill_xp(Ops.for_operation(&"chop_tree"))
	check(rolls.calls==0 and a.get_skill_xp(S.FORESTRY)==8,"No RNG before active bonus")
	check(a.moodlets.add(record(0,"one")) and a.mood==60,"Mood +10")
	a.award_skill_xp(Ops.for_operation(&"chop_tree"))
	check(rolls.calls==1 and a.get_skill_xp(S.FORESTRY)==24 and a.get_skill_xp(S.WOODWORKING)==6,"One shared roll doubles whole package")
	rolls.value=0.5;a.award_skill_xp(Ops.for_operation(&"chop_tree"))
	check(rolls.calls==2 and a.get_skill_xp(S.FORESTRY)==32 and a.get_skill_xp(S.WOODWORKING)==8,"Boundary 0.5 does not double")
	rolls.value=0.0;a._skill_xp[S.WOODWORKING]=999;a._skill_xp[S.FORESTRY]=9999
	a.award_skill_xp(Ops.for_operation(&"chop_tree"))
	check(a.get_skill_xp(S.FORESTRY)==10000 and a.get_skill_xp(S.WOODWORKING)==1000,"Both training caps after multiplication")
	var before: int=rolls.calls;a.award_skill_xp(Ops.for_operation(&"chop_tree"))
	check(rolls.calls==before,"No RNG for fully capped package")
	a.moodlets.advance(10)
	check(a.moodlets.add(record(10,"two")) and not a.moodlets.add(record(10,"two")) and a.moodlets.size()==1 and a.mood==60,"Refresh no stacking or duplicate occurrence")
	a.moodlets.advance(1449);a.add_skill_xp(S.LOGISTICS,3)
	check(a.get_skill_xp(S.LOGISTICS)==6,"Direct XP path and refreshed deadline")
	a.moodlets.advance(1450);before=rolls.calls;a.add_skill_xp(S.LOGISTICS,3)
	check(a.get_skill_xp(S.LOGISTICS)==9 and rolls.calls==before and a.mood==50,"Exact expiry disables both channels")
	var b=Data.new("future","Анна",22);b.xp_rng=rolls;b.moodlets.add(record(20,"future"));b.moodlets.advance(19)
	before=rolls.calls;b.add_skill_xp(S.LOGISTICS,1);check(rolls.calls==before,"Future bonus inactive")
	b.moodlets.advance(20);b.add_skill_xp(S.LOGISTICS,1);check(b.get_skill_xp(S.LOGISTICS)==3,"Activation boundary")
	var c=Data.new("repeat","Пётр",22);var d=Data.new("repeat","Пётр",22)
	c.moodlets.add(record(0,"c"));d.moodlets.add(record(0,"d"))
	var opinion_state: int=c.opinion_rng.state
	var doubled:=0
	for i in 1000:
		c._skill_xp[S.LOGISTICS]=0;d._skill_xp[S.LOGISTICS]=0
		c.add_skill_xp(S.LOGISTICS,1);d.add_skill_xp(S.LOGISTICS,1)
		check(c.get_skill_xp(S.LOGISTICS)==d.get_skill_xp(S.LOGISTICS),"Reproducible personal XP RNG")
		if c.get_skill_xp(S.LOGISTICS)==2:doubled+=1
	check(doubled>430 and doubled<570 and c.opinion_rng.state==opinion_state,"50 percent and independent opinion stream")
	var builder:=Data.new("builder","Мария",22)
	builder.xp_rng=rolls
	builder.moodlets.add(record(0,"building_unlocked"))
	before=rolls.calls
	builder.credit_construction_minutes(31)
	builder.credit_construction_minutes(28)
	check(builder.get_skill_xp(S.CONSTRUCTION)==0 and rolls.calls==before,"Partial building work does not roll the XP modifier")
	builder.credit_construction_minutes(1)
	check(builder.get_skill_xp(S.CONSTRUCTION)==40 and rolls.calls==before+1,"The regular modifier doubles the twenty-point construction award")
	print("Doubled: ",doubled,"/1000; failures: ",failures);quit(1 if failures else 0)
