extends SceneTree
const Chat=preload("res://scripts/chat_controller.gd")
const Feed=preload("res://scripts/social_feed.gd")
const Balance=preload("res://scripts/balance_config.gd")
const Person=preload("res://scripts/resident_data.gd")
const Registry=preload("res://scripts/player_control.gd")
const Result=preload("res://scripts/confirmed_game_result.gd")
const Activity=preload("res://scripts/resident_activity.gd").Type
class ReactionOnlyChat extends Chat:
	func _schedule_replies(_handle: Dictionary, _context: Dictionary, _awake: Array, _discussion_state: Dictionary, _created_at: float) -> void:
		pass
var checks:=0
var failures:=0
var sequence:=0
func _initialize() -> void:call_deferred("run")
func check(ok: bool,label: String) -> void:
	checks+=1
	if not ok:failures+=1;push_error(label)
func fixture(size: int,ui: bool=false) -> Dictionary:
	var people: Array=[]
	for index in size:people.append(Person.new("p%d"%index,"Житель %d"%index,25))
	var registry:=Registry.new();registry.setup(people,[])
	var chat:=ReactionOnlyChat.new();chat.thought_min_seconds=120.0;chat.thought_max_seconds=120.0
	var feed: Node=Feed.new() if ui else null
	if feed!=null:root.add_child(feed)
	chat.setup(feed,registry);chat.rng.seed=3291
	return {"people":people,"registry":registry,"chat":chat,"feed":feed}
func context(f: Dictionary,kind: String) -> Dictionary:
	var packet: Dictionary={"source":kind,"context":{},"participants":[]}
	if kind=="mayor":packet.result_type="building.placed"
	elif kind=="system":packet.result_type="building.unlocked"
	elif not f.people.is_empty():packet.participants=[Result.resident(f.people[0],"actor")]
	return packet
func endpoint_seed(lower: int,upper: int,wanted: int) -> int:
	var probe:=RandomNumberGenerator.new()
	for seed_value in 10000:
		probe.seed=seed_value
		if probe.randi_range(lower,upper)==wanted:return seed_value
	check(false,"Native RNG can reach the requested inclusive endpoint")
	return 0
func endpoint_plan(f: Dictionary,packet: Dictionary,high: bool=true) -> Dictionary:
	var population: int=f.registry.get_residents().size()
	var limits: Array=Balance.CHAT_REACTION_PERCENT_RANGES[f.chat._reaction_kind(packet)]
	var lower:=floori(population*float(limits[0])/100.0)
	var upper:=floori(population*float(limits[1])/100.0)
	f.chat.rng.seed=endpoint_seed(lower,upper,upper if high else lower)
	return f.chat._reaction_plan(packet)

func amount(plan: Dictionary) -> int:
	var total:=0
	for count in plan.get("counts",[]):total+=count
	return total
func mayor(f: Dictionary) -> bool:
	sequence+=1
	var receipt:=Result.new(f.registry,"building.placed",str(sequence),600,[],{"building_type":5})
	return f.chat.publish_result(receipt)
func run() -> void:
	if "--capture" not in OS.get_cmdline_user_args():
		ranges_and_limits()
		emotions()
		distributions()
		delayed_delivery()
		removal_and_activity()
		await automatic_delivery()
	await ui_render()
	print("Chat reactions: %d checks, %d failures"%[checks,failures]);quit(int(failures!=0))
func ranges_and_limits() -> void:
	for size in [0,1,2,9,10,11,30,100]:
		var scenario:=fixture(size)
		for kind in Balance.CHAT_REACTION_PERCENT_RANGES:
			var sample_packet:=context(scenario,kind)
			var plan: Dictionary=endpoint_plan(scenario,sample_packet)
			var upper:=floori(size*float(Balance.CHAT_REACTION_PERCENT_RANGES[kind][1])/100.0)
			var cap:=maxi(0,size-int(kind in ["thought","background","story"]))
			check(amount(plan)==mini(upper,cap),"Population upper bound/floor and awake author cap: "+str([size,kind]))
			if amount(plan)==0:check(plan.is_empty(),"Zero total has no pending metadata")
			plan=endpoint_plan(scenario,sample_packet,false)
			check(amount(plan)==mini(floori(size*float(Balance.CHAT_REACTION_PERCENT_RANGES[kind][0])/100.0),cap),"Population lower bound is floored without forcing one reaction")
	var f:=fixture(10)
	var packet:=context(f,"story")
	for person in f.people:person.activity=Activity.SLEEPING
	check(endpoint_plan(f,packet).is_empty(),"Sleeping population cannot react")
	f.people[0].activity=Activity.WORKING
	check(endpoint_plan(f,packet).is_empty(),"Only awake author leaves no eligible responders")
	check(amount(endpoint_plan(f,context(f,"mayor")))==1,"Elder is not subtracted as a resident")
	var announcement:=context(f,"mayor");announcement.participants=[Result.resident(f.people[0],"actor")]
	check(amount(endpoint_plan(f,announcement))==1,"An announcement remains authored by the virtual elder even if its context has participants")
	f.people[0].activity=Activity.SLEEPING;f.people[1].activity=Activity.WORKING
	check(amount(endpoint_plan(f,packet))==1,"Sleeping author is not subtracted from other awake residents")
	var original: RefCounted=f.people[0]
	f.registry.unregister_resident(original.id)
	var replacement:=Person.new(original.id,"Новая личность",25);f.registry.register_resident(replacement)
	check(amount(endpoint_plan(f,packet))==2,"Reused public ID is not mistaken for the original author")
	f=fixture(1);f.chat.rng.seed=42
	var probe:=RandomNumberGenerator.new();probe.seed=42;probe.randi_range(0,0)
	check(f.chat._reaction_plan(context(f,"mayor")).is_empty() and f.chat.rng.state==probe.state,"No delay RNG draw for a zero total")
func emotions() -> void:
	var chat:=Chat.new()
	for a in ["POSITIVE","NEUTRAL","NEGATIVE"]:
		for b in ["POSITIVE","NEUTRAL","NEGATIVE"]:
			var expected: String="positive" if a==b and a=="POSITIVE" else "negative" if a==b and a=="NEGATIVE" else "neutral"
			check(chat._reaction_emotion({"context":{"reaction_1":a,"reaction_2":b}})==expected,"All nine reaction pairs use agreed emotional context")
	for pair in [[0.0,"negative"],[24.99,"negative"],[25.0,"neutral"],[50.0,"neutral"],[74.99,"neutral"],[75.0,"positive"],[100.0,"positive"]]:
		check(chat._reaction_emotion({"source":"thought","context":{"mood":pair[0]}})==pair[1],"Thought mood boundary: "+str(pair))
	for pair in [["building.unlocked","positive"],["skill.raised","positive"],["shepherd.status","negative"],["building.placed","mayor"],["unknown","neutral"]]:
		check(chat._reaction_emotion({"result_type":pair[0]})==pair[1],"Known domain context and neutral fallback")
	check(chat._reaction_kind({"source":"background","definition_id":"personal.skill_progress_advanced"})=="system","Skill background definition remains a system notification")
func distributions() -> void:
	var f:=fixture(40)
	for emotion in Balance.CHAT_REACTION_WEIGHTS:
		var packet:=context(f,"mayor" if emotion=="mayor" else "story")
		packet.context={"reaction_1":"POSITIVE" if emotion=="positive" else "NEGATIVE" if emotion=="negative" else "NEUTRAL","reaction_2":"POSITIVE" if emotion=="positive" else "NEGATIVE" if emotion=="negative" else "NEUTRAL"}
		var totals: Array=[0,0,0,0,0,0];var delay_sum:=0.0;var delayed:=0
		for sample in 1500:
			var plan: Dictionary=f.chat._reaction_plan(packet)
			if plan.is_empty():continue
			delayed+=1;delay_sum+=plan.delay
			check(plan.delay>=2.0 and plan.delay<=8.0,"All reaction delays are within configurable bounds")
			for index in 6:totals[index]+=plan.counts[index]
		var total:=amount({"counts":totals})
		var shares: Array=[]
		for index in 6:
			var share:=float(totals[index])*100.0/total;shares.append(snappedf(share,0.1))
			check(absf(share-Balance.CHAT_REACTION_WEIGHTS[emotion][index])<2.0,"Weighted reaction frequencies match configured weights")
		check(absf(delay_sum/delayed-5.0)<0.2,"Uniform 2–8 second delay has expected mean")
		print("REACTION_SAMPLE ",emotion," count=",total," shares=",shares)
func delayed_delivery() -> void:
	var f:=fixture(10,true);f.chat.rng.seed=endpoint_seed(1,7,7)
	# Changing the population from the UI callback must not recalculate the saved set.
	f.feed._column.child_entered_tree.connect(func(_row):
		for person in f.people:person.activity=Activity.SLEEPING,CONNECT_ONE_SHOT)
	check(mayor(f) and f.chat._pending_reactions.size()==1,"Message and complete reaction plan are created together")
	var message: Label=f.feed.messages.back()
	check(amount({"counts":f.chat._pending_reactions[0].counts})==7 and not message.get_parent().has_node("Reactions"),"Plan uses original population and is initially hidden")
	var quiet: float=f.chat._next_thought;var published: float=f.chat._last_publication;var state: int=f.chat.rng.state
	var delay: float=f.chat._pending_reactions[0].due-f.chat._elapsed
	var counts: Array=f.chat._pending_reactions[0].counts.duplicate()
	var expected: PackedStringArray=[]
	for index in 6:
		if counts[index]>0:expected.append("%s %d"%[Balance.CHAT_REACTION_SYMBOLS[index],counts[index]])
	f.chat.advance(delay-0.001)
	check(not message.get_parent().has_node("Reactions"),"No reveal before the sampled deadline")
	f.chat.advance(100.0,true)
	check(f.chat._pending_reactions.size()==1 and not message.get_parent().has_node("Reactions"),"Pause freezes reaction delay")
	f.chat.advance(0.0011)
	check(message.get_parent().get_node("Reactions").text=="   ".join(expected) and f.chat._pending_reactions.is_empty(),"All counters appear together once at deadline")
	check(f.chat._next_thought==quiet and f.chat._last_publication==published and f.chat.rng.state==state,"Reaction reveal consumes no RNG and does not reset silence")
	check(not f.feed.set_reactions(message,[1,1,1,1,1,1]),"Counters cannot accumulate or be revealed twice")
	f.feed.free()
func removal_and_activity() -> void:
	var f:=fixture(30,true)
	mayor(f)
	var receipt:=Result.new(f.registry,"social.resolved","suppressed",600,[],{})
	var packet: Dictionary={"result_id":receipt.snapshot().id,"result_type":"social.resolved","definition_id":"social.work_business_chat","source":"background","participants":[{"id":"p0"}],"context":{}}
	var state: int=f.chat.rng.state;var count: int=f.chat._pending_reactions.size()
	check(not f.chat.publish(packet,receipt) and f.chat._pending_reactions.size()==count and f.chat.rng.state==state,"Suppressed messages do not create reaction work or draw chat RNG")
	var expired: Label=f.feed.messages[0];f.feed.expire_message(expired);f.chat.advance(1.0,true)
	check(f.chat._pending_reactions.is_empty(),"Expired message removes waiting reactions even on pause")
	for index in 12:mayor(f)
	check(f.feed.messages.size()==4 and f.chat._pending_reactions.size()<=4,"Capacity eviction bounds pending work to existing messages")
	f.feed.free();f.chat.advance(20.0)
	check(f.chat._pending_reactions.is_empty(),"Destroyed feed/labels leave no pending references")
func automatic_delivery() -> void:
	var tiny:=fixture(1,true)
	check(mayor(tiny) and tiny.chat._pending_reactions.is_empty(),"Published zero-reaction messages create no deferred work")
	tiny.feed.free()
	var f:=fixture(10,true);f.chat=Chat.new();f.chat.setup(f.feed,f.registry,self)
	f.chat.rng.seed=endpoint_seed(1,7,7);mayor(f)
	var message: Label=f.feed.messages.back()
	var due: float=f.chat._pending_reactions[0].due
	paused=true
	f.chat._last_tick_usec=Time.get_ticks_usec()-10000000
	f.chat._on_frame()
	check(not message.get_parent().has_node("Reactions"),"Attached real clock does not reveal reactions while SceneTree is paused")
	paused=false
	f.chat._last_tick_usec=Time.get_ticks_usec()-ceili((due+0.01)*1000000.0)
	await process_frame;await process_frame
	check(message.get_parent().has_node("Reactions") and f.chat._pending_reactions.is_empty(),"Existing automatic ChatController frame callback delivers the delayed set")
	f.chat.setup(null);f.feed.free()

func ui_render() -> void:
	var feed:=Feed.new();feed.theme=preload("res://assets/ui/game_theme.tres");root.add_child(feed)
	feed.set_anchors_preset(Control.PRESET_TOP_LEFT);feed.position=Vector2(24,24);feed.size=Vector2(720,430)
	var a: Label=feed.add_message("Староста; Размещено строительство; Лесопилка.")
	check(feed.set_reactions(a,[5,2,0,0,0,1]) and a.get_parent().get_node("Reactions").text=="👍 5   ❤️ 2   💩 1","UI renders only nonzero counters in fixed symbol order")
	var b: Label=feed.add_message("Повседневная мысль; Тоби; настроение 65; деятельность WORKING.")
	check(feed.set_reactions(b,[1,2,3,4,5,6]),"All six reaction types coexist below one message")
	var line: Label=b.get_parent().get_node("Reactions")
	var font: Font=line.get_theme_font("font")
	for symbol in Balance.CHAT_REACTION_SYMBOLS:
		check(font.has_char(symbol.unicode_at(0)),"Game reaction font supports "+symbol)
	check(line.mouse_filter==Control.MOUSE_FILTER_IGNORE and b.get_parent().mouse_filter==Control.MOUSE_FILTER_IGNORE,"Reaction rows remain noninteractive and click-through")
	check(feed.get_children().filter(func(node):return node is Timer).size()==2,"Only existing message-expiry timers exist, no reaction timers")
	await process_frame;await process_frame
	var args:=OS.get_cmdline_user_args()
	if "--capture" in args:
		await RenderingServer.frame_post_draw
		check(root.get_texture().get_image().save_png(args[args.find("--capture")+1])==OK,"Rendered reaction UI saved for visual inspection")
	feed.free()
