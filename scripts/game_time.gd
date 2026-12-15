extends Node
## Simulation time has no dependencies on the visual world.
const Season = preload("res://scripts/season.gd")
const SUPPORTED_SPEEDS := [1, 2, 4, 10, 20]
const MAX_FRAME_SECONDS := 0.1
const MINUTES_PER_DAY := 1440
const NIGHT_START := 1380 # 23:00, existing schedule boundary.
const NIGHT_END := 360 # 06:00 of the next day.
signal season_changed(previous: Season.Type, current: Season.Type)
signal minute_changed(total_minutes: int)
signal phase_changed(phase: String)
signal speed_changed(multiplier: int)

@export_range(0.1, 60.0) var game_minutes_per_second: float = 1.0
var total_minutes: int = 360
var speed_multiplier: int = 1
var _fractional_minutes: float = 0.0
var _last_tick_usec: int = 0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_last_tick_usec = Time.get_ticks_usec()

func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	var elapsed := float(now - _last_tick_usec) / 1000000.0
	# Reset to the real timestamp so time beyond the frame limit is discarded.
	_last_tick_usec = now
	advance(minf(elapsed, MAX_FRAME_SECONDS))

func advance(real_seconds: float) -> void:
	if get_tree().paused or real_seconds <= 0.0:
		return
	_fractional_minutes += real_seconds * game_minutes_per_second * speed_multiplier
	var whole_minutes := int(floor(_fractional_minutes))
	_fractional_minutes -= whole_minutes
	_advance_game_minutes(whole_minutes)

func _advance_game_minutes(whole_minutes: int) -> void:
	# Emit every crossed phase, even when a long frame spans several phases.
	for _minute in range(whole_minutes):
		var previous_phase := get_phase()
		total_minutes += 1
		# Absolute midnight, no second calendar state and no per-frame polling.
		if total_minutes % MINUTES_PER_DAY == 0:
			var current_season := get_season()
			var previous_season := Season.for_day(get_day()-1)
			if current_season != previous_season:
				season_changed.emit(previous_season,current_season)
		minute_changed.emit(total_minutes)
		var current_phase := get_phase()
		if current_phase != previous_phase:
			phase_changed.emit(current_phase)

# Temporary developer controls: explicit jumps work even while paused.
func debug_skip_minutes(minutes: int) -> void:
	if minutes <= 0:
		return
	if is_processing():
		_process(0.0)
	_advance_game_minutes(minutes)
	_last_tick_usec = Time.get_ticks_usec()

func debug_next_phase() -> void:
	if is_processing():
		_process(0.0)
	var minute_of_day := total_minutes % 1440
	var next_boundary := 1440 + 360
	for boundary in [360, 420, 1020, 1380]:
		if boundary > minute_of_day:
			next_boundary = boundary
			break
	_fractional_minutes = 0.0
	_advance_game_minutes(next_boundary - minute_of_day)
	_last_tick_usec = Time.get_ticks_usec()

func set_speed(multiplier: int) -> void:
	if multiplier not in SUPPORTED_SPEEDS:
		return
	if is_processing():
		_process(0.0)
	speed_multiplier = multiplier
	speed_changed.emit(multiplier)

func toggle_pause() -> void:
	_process(0.0)
	get_tree().paused = not get_tree().paused
	_last_tick_usec = Time.get_ticks_usec()

func get_day() -> int:
	# Deliberate whole-day/season arithmetic preserves exact large integer calendars.
	@warning_ignore("integer_division")
	return total_minutes/MINUTES_PER_DAY+1
func get_season() -> Season.Type:
	return Season.for_day(get_day())
func get_season_name() -> String:
	return Season.display_name(get_season())

func get_clock_text() -> String:
	var minute_of_day := total_minutes % 1440
	return "%02d:%02d" % [int(minute_of_day / 60.0), minute_of_day % 60]

func get_phase() -> String:
	var minute_of_day := total_minutes % 1440
	if minute_of_day >= NIGHT_END and minute_of_day < 420:
		return "Утро"
	if minute_of_day >= 420 and minute_of_day < 1020:
		return "День"
	if minute_of_day >= 1020 and minute_of_day < NIGHT_START:
		return "Вечер"
	return "Ночь"

# Includes the current night, or the next night when called during the day.
func night_interval_at_or_after(minute: int) -> Vector2i:
	var day:=floori(float(minute)/MINUTES_PER_DAY)*MINUTES_PER_DAY
	if posmod(minute,MINUTES_PER_DAY)<NIGHT_END:day-=MINUTES_PER_DAY
	return Vector2i(day+NIGHT_START,day+MINUTES_PER_DAY+NIGHT_END)

func debug_set_time_of_day(hour: int, minute: int) -> bool:
	if not OS.is_debug_build() or hour<0 or hour>23 or minute<0 or minute>59: return false
	if is_processing(): _process(0.0)
	_fractional_minutes=0.0
	_advance_game_minutes(posmod(hour*60+minute-total_minutes%1440,1440))
	_last_tick_usec=Time.get_ticks_usec()
	return true
func debug_next_day() -> void:
	if not OS.is_debug_build(): return
	if is_processing(): _process(0.0)
	_fractional_minutes=0.0
	_advance_game_minutes(1440-total_minutes%1440)
	_last_tick_usec=Time.get_ticks_usec()
