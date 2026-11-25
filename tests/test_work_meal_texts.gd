extends "res://tests/test_work_meal_events.gd"

func _run() -> void:
	all_gender_forms()
	live_text_choices()
	invalid_text_rejects_everything()
	grammar_witnesses()
	corrected_sentence_cases()
	print("WORK/MEAL texts: %d checks, %d failures"%[checks,failures])
	quit(int(failures!=0))

func all_gender_forms() -> void:
	var definitions: Array=JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/social_work_meal.json")).definitions
	var total := 0
	for definition in definitions:
		total+=definition.params.chat_text.size()+definition.text.chronicle.size()+definition.params.get("memory_text",[]).size()
		for genders in 4:
			var a:=Data.new("a","Анна" if genders&1 else "Степан",25)
			var b:=Data.new("b","Марина" if genders&2 else "Иван",25)
			a.grammatical_gender=Traits.GrammaticalGender.FEMININE if genders&1 else Traits.GrammaticalGender.MASCULINE
			b.grammatical_gender=Traits.GrammaticalGender.FEMININE if genders&2 else Traits.GrammaticalGender.MASCULINE
			var values: Dictionary={"actor":a.event_text_projection(),"other":b.event_text_projection()}
			var chat_owner: RefCounted=a if definition.effects[0].owner.role=="actor" else b
			var chat_partner: RefCounted=b if chat_owner==a else a
			var channels: Array=[["chronicle",definition.text.chronicle,values],["chat",definition.params.chat_text,{"speaker":chat_owner.event_text_projection(),"partner":chat_partner.event_text_projection()}]]
			if definition.params.has("memory_text"):
				for owner in definition.effect_groups:
					var person: RefCounted=a if owner.effects[0].owner.role=="actor" else b
					var partner: RefCounted=b if person==a else a
					channels.append(["memory/"+person.id,definition.params.memory_text,{"speaker":person.event_text_projection(),"partner":partner.event_text_projection()}])
			for channel in channels:
				check(Renderer.validate_choice(channel[1],channel[2].keys()).ok,"Every alternative uses existing participant grammar")
				for variant in channel[1]:
					var rendered:=Renderer.render(variant,channel[2])
					check(rendered.ok and not rendered.text.is_empty() and not "{" in rendered.text and not " с со " in rendered.text,"Each variant renders with every participant gender and actual local perspective")
					if genders==1:print("WORK_MEAL_EXAMPLE ",JSON.stringify({"id":definition.id,"channel":channel[0],"text":rendered.text}))
	check(total==220,"Exactly 90 chat, 90 chronicle and 40 shared memory variants")

func live_text_choices() -> void:
	for context_index in 2:
		for combination in legacy_combinations(context_index):
			var chats: Array=[];var chronicles: Array=[];var memories: Array=[]
			for variant in 5:
				var f:=story(context_index,combination)
				var owners:=owners_for(combination)
				var rolls: Array=[0.0]
				for owner in owners:rolls.append(0.0)
				rolls.append((variant+.1)/5.0)
				for owner in owners:rolls.append(((variant+2)%5+.1)/5.0)
				rolls.append(((variant+4)%5+.1)/5.0)
				f.service.executor.rng.values=rolls
				var messages: Array=[];f.service.resident_message.connect(func(_id,_name,text):messages.append(text))
				check(fire_story(f,context_index).status=="completed","Every variant commits through the real executor")
				var definition:=definition_for(f,story_id(context_index,combination))
				var speaker: RefCounted=f.a if SPEAKERS[combination]=="actor" else f.b
				var partner: RefCounted=f.b if speaker==f.a else f.a
				check(messages==[Renderer.render(definition.params.chat_text[variant],{"speaker":speaker.event_text_projection(),"partner":partner.event_text_projection()}).text],"Chat uses its independent selected variant and actual speaker")
				var history: String=f.service.chronicle.entries()[0].text
				check(history==Renderer.render(definition.text.chronicle[(variant+4)%5],{"actor":f.a.event_text_projection(),"other":f.b.event_text_projection()}).text,"Chronicle selects independently from chat")
				chats.append(messages[0]);chronicles.append(history)
				for owner in owners:
					var person: RefCounted=f.a if owner=="actor" else f.b
					var target: RefCounted=f.b if person==f.a else f.a
					var memory_text: String=person.memories.find()[0].text
					check(memory_text==Renderer.render(definition.params.memory_text[(variant+2)%5],{"speaker":person.event_text_projection(),"partner":target.event_text_projection()}).text,"Personal record has its own variant and the opposite participant as partner")
					if owner==owners[0]:memories.append(memory_text)
				check(f.service.executor.rng.draws==rolls.size(),"Variant selection consumes exactly the existing consequence/text draws")
				cleanup(f)
			check(distinct(chats)==5 and distinct(chronicles)==5 and (memories.is_empty() or distinct(memories)==5),"All five real variants appear in every applicable channel")

func distinct(values: Array) -> int:
	var unique := {}
	for value in values:unique[value]=true
	return unique.size()

func invalid_text_rejects_everything() -> void:
	var f:=story(0,0)
	var definition:=definition_for(f,story_id(0,0))
	definition.params.chat_text[4]="{partner.name:unknown_case}"
	check(not f.service.catalog.load_data({"definitions":[definition]},f.service.facts),"Even an unselected invalid alternative is rejected by catalog validation")
	# Bypass loading only to test the executor's independent preparation boundary.
	f.service.catalog._by_trigger["social.resolved"]=[definition]
	var messages: Array=[];f.service.resident_message.connect(func(_id,_name,text):messages.append(text))
	check(fire_story(f,0).status!="completed" and messages.is_empty() and f.service.chronicle.size()==0 and f.a.memories.size()+f.b.memories.size()+f.a.moodlets.size()+f.b.moodlets.size()==0,"Invalid unused wording cannot partially apply an event")
	cleanup(f)

func corrected_sentence_cases() -> void:
	# These expected cases and agreement forms are written independently of the
	# catalog and NameGrammar. Merely rendering without an error is not enough.
	var catalog: Array=JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/social_work_meal.json")).definitions
	for genders in 4:
		var af: Array=["Анна","Анны","Анне","Анну","Анной","Анне"] if genders&1 else ["Степан","Степана","Степану","Степана","Степаном","Степане"]
		var bf: Array=["Марина","Марины","Марине","Марину","Мариной","Марине"] if genders&2 else ["Иван","Ивана","Ивану","Ивана","Иваном","Иване"]
		var a:=Data.new("a",af[0],25)
		var b:=Data.new("b",bf[0],25)
		a.grammatical_gender=Traits.GrammaticalGender.FEMININE if genders&1 else Traits.GrammaticalGender.MASCULINE
		b.grammatical_gender=Traits.GrammaticalGender.FEMININE if genders&2 else Traits.GrammaticalGender.MASCULINE
		var expected: Dictionary={"an":af[0],"ag":af[1],"ad":af[2],"ai":af[4],"bn":bf[0],"bg":bf[1],"bi":bf[4],
			"aknew":"знала" if genders&1 else "знал","afelt":"испытала" if genders&1 else "испытал",
			"aself":"самой" if genders&1 else "самому","aobject":"собеседницу" if genders&1 else "собеседника",
			"btried":"попыталась" if genders&2 else "попытался","bself":"Сама" if genders&2 else "Сам",
			"bjoker":"шутница" if genders&2 else "шутник","bstayed":"осталась" if genders&2 else "остался",
			"bpleased":"довольна" if genders&2 else "доволен","bcontinued":"продолжила" if genders&2 else "продолжил",
			"bate":"ела" if genders&2 else "ел","bcaused":"доставила" if genders&2 else "доставил",
			"bown":"самой" if genders&2 else "самого","with_b":"с Мариной" if genders&2 else "с Иваном"}
		var witnesses: Array=[
			["work_pleasant_encounter","chronicle",0,"Среди повседневных забот {an} и {bn} встретились и обменялись добрыми словами. Встреча оставила участникам приятное впечатление."],
			["work_ill_timed_joke","chronicle",1,"{bn} {btried} развеселить {aobject}, но {an} не оценила выбранную тему. {bself} {bjoker} {bstayed} вполне {bpleased}.".replace("не оценила","не оценила" if genders&1 else "не оценил")],
			["work_in_the_way","chronicle",3,"{an} {afelt} заметное раздражение из-за неловких перемещений {bg}. {bself} {bn} {bcontinued} свои дела как ни в чём не бывало."],
			["work_in_the_way","chronicle",4,"Встреча {ag} и {bg} превратилась в небольшую борьбу за свободный проход. О существовании борьбы {aknew} только {an}."],
			["work_argument","chronicle",0,"Между {ai} и {bi} вспыхнула перепалка по поводу повседневных дел. Обе стороны остались при своём мнении и в плохом настроении."],
			["work_argument","chronicle",3,"Повседневные хлопоты стали поводом для ссоры между {ai} и {bi}. Предмет разногласий вскоре утратил значение, чего нельзя сказать об обиде."],
			["meal_pleasant_company","chronicle",0,"Совместная трапеза {ag} и {bg} прошла в тёплой обстановке. Участники остались довольны и едой, и обществом."],
			["meal_pleasant_company","chronicle",2,"{an} и {bn} разделили стол и провели время в хорошем настроении. Встреча оставила у участников приятные впечатления."],
			["meal_treat","memory",1,"Хорошо, когда можно проявить немного щедрости. От этого и {aself} становится лучше."],
			["meal_quiet_lunch","chronicle",0,"{an} и {bn} провели трапезу почти в полном молчании. Участники отнеслись к этому совершенно спокойно."],
			["meal_bad_manners","chronicle",2,"{bn} {bate} без особых церемоний, чем {bcaused} {ad} немало неудобства. Для {bown} {bg} обед прошёл совершенно обычно."],
			["meal_last_piece","chronicle",1,"Последняя порция стала причиной разногласия между {ai} и {bi}. Участники сочли свои притязания совершенно справедливыми."],
			["meal_last_piece","chat",3,"Никто не уступил в споре {with_b}. Зато мы вдвоём испортили аппетит."]]
		for witness in witnesses:
			var definition: Dictionary=catalog.filter(func(d):return d.id=="social."+witness[0])[0]
			var template: String=definition.text.chronicle[witness[2]] if witness[1]=="chronicle" else definition.params[witness[1]+"_text"][witness[2]]
			var values: Dictionary={"actor":a.event_text_projection(),"other":b.event_text_projection(),"speaker":a.event_text_projection(),"partner":b.event_text_projection()}
			var rendered:=Renderer.render(template,values)
			check(rendered.ok and rendered.text==witness[3].format(expected),"Exact independent grammar witness: %s/%s/%d genders=%d"%[witness[0],witness[1],witness[2],genders])
	# The same corrected catalog templates honor explicit fictional names and
	# indeclinability; the fixes do not depend on Иван/Анна substitutions.
	var fictional_actor:=Data.new("a","Зарг",25)
	check(fictional_actor.set_name_forms({"nom":"Зарг","gen":"Зарга","dat":"Заргу","acc":"Зарга","ins":"Заргом","prep":"Зарге"}),"Explicit fictional participant forms")
	var fictional_partner:=Data.new("b","Кай-Рин",25)
	fictional_partner.name_indeclinable=true
	fictional_partner.grammatical_gender=Traits.GrammaticalGender.FEMININE
	var fictional_values: Dictionary={"actor":fictional_actor.event_text_projection(),"other":fictional_partner.event_text_projection()}
	var fictional_definition: Dictionary=catalog.filter(func(d):return d.id=="social.work_in_the_way")[0]
	check(Renderer.render(fictional_definition.text.chronicle[3],fictional_values).text=="Зарг испытал заметное раздражение из-за неловких перемещений Кай-Рин. Сама Кай-Рин продолжила свои дела как ни в чём не бывало.","Repeated name references keep independent cases and factual gender")
	fictional_definition=catalog.filter(func(d):return d.id=="social.work_argument")[0]
	check(Renderer.render(fictional_definition.text.chronicle[3],fictional_values).text=="Повседневные хлопоты стали поводом для ссоры между Заргом и Кай-Рин. Предмет разногласий вскоре утратил значение, чего нельзя сказать об обиде.","Instrumental uses explicit name forms without inventing unknown declensions")

func grammar_witnesses() -> void:
	var f:=story(0,0)
	var definition:=definition_for(f,story_id(0,0))
	var values: Dictionary={"speaker":f.a.event_text_projection(),"partner":f.b.event_text_projection()}
	check(Renderer.render(definition.params.chat_text[0],values).text=="Хорошо встретиться со Степаном среди всей этой суеты. День сразу приятнее!","Instrumental and с/со are handled by the existing renderer")
	check(Renderer.render(definition.params.memory_text[0],{"speaker":f.b.event_text_projection(),"partner":f.a.event_text_projection()}).text=="Приятно встретить Анну среди всей этой суеты. Сразу легче на душе.","The other recipient remembers the correct feminine accusative partner")
	cleanup(f)
	f=story(0,2);f.a.resident_name="Степан";f.a.grammatical_gender=Traits.GrammaticalGender.MASCULINE;f.b.resident_name="Анна";f.b.grammatical_gender=Traits.GrammaticalGender.FEMININE
	definition=definition_for(f,story_id(0,2))
	var rendered:=Renderer.render(definition.text.chronicle[2],{"actor":f.a.event_text_projection(),"other":f.b.event_text_projection()})
	check(rendered.ok and rendered.text=="Во время рабочей встречи Степан сделал неловкий комплимент. Анна осталась недовольна, хотя говорящий рассчитывал на обратное.","Female recipient keeps all predicate agreement while the male actor retains his forms")
	cleanup(f)
