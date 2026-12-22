extends Node
## HighlandClock — the single time source for the whole game.
##
## OWNER: architect (shared, read-only for pillar agents).
##
## Holds the time of day in hours (0.0 .. 24.0) and ticks it forward. The
## atmosphere reads it to move the sun, the terrain reads it to tint the fog,
## gameplay reads it to spawn different wildlife later. Because everything
## reads one clock, pausing the game or changing the day length is one write.

signal time_changed(hours: float)
signal day_passed(day: int)

const MINUTES_PER_DAY := 1440.0

var hours: float = 8.5
var day: int = 1
var running: bool = true


func _process(delta: float) -> void:
	if not running:
		return
	# HighlandConfig.day_length_minutes is real minutes per in-game day.
	var per_second := MINUTES_PER_DAY / (maxf(HighlandConfig.day_length_minutes, 0.5) * 60.0)
	advance(per_second * delta / 60.0)


## Move the clock forward by `h` hours, wrapping past midnight.
func advance(h: float) -> void:
	if h == 0.0:
		return
	hours += h
	while hours >= 24.0:
		hours -= 24.0
		day += 1
		day_passed.emit(day)
	time_changed.emit(hours)


func set_hours(value: float) -> void:
	hours = fposmod(value, 24.0)
	time_changed.emit(hours)


## 0.0 at sunrise, 1.0 at sunset, <0 or >1 at night.
func day_fraction() -> float:
	return (hours - 6.0) / 12.0


func is_night() -> bool:
	return hours < 5.75 or hours > 18.5


## Human readable "06:42".
func clock_text() -> String:
	var h := int(floor(hours)) % 24
	var m := int(floor(fposmod(hours, 1.0) * 60.0))
	return "%02d:%02d" % [h, m]
