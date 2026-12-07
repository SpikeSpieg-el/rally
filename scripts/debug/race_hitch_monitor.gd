## Wall-clock race hitch context, not a CPU profiler or an input-buffer fix.
## No error/warning spam, per-frame disk I/O, event flushing or input resets.
extends RefCounted

const LOG_PATH := "user://race_hitches.jsonl"
const HITCH_USEC := 250000
const REPORT_INTERVAL_USEC := 5000000
const MAX_LOG_BYTES := 131072

var _previous_usec := -1
var _last_report_usec := -1


## Separate detection from reporting so the hot path allocates no context.
## Inactive/loading/paused/unfocused frames break the measurement interval.
func sample(now_usec: int, active: bool) -> int:
	if not active:
		_previous_usec = -1
		return 0
	var previous := _previous_usec
	_previous_usec = now_usec
	if previous < 0 or now_usec < previous:
		return 0
	var elapsed := now_usec - previous
	if elapsed < HITCH_USEC:
		return 0
	if _last_report_usec >= 0 and now_usec - _last_report_usec < REPORT_INTERVAL_USEC:
		return 0
	_last_report_usec = now_usec
	return elapsed


func report(elapsed_usec: int, context: Dictionary) -> void:
	var entry := context.duplicate()
	entry["frame_gap_ms"] = float(elapsed_usec) / 1000.0
	entry["uptime_ms"] = Time.get_ticks_msec()
	entry["engine"] = Engine.get_version_info().get("string", "unknown")
	entry["platform"] = OS.get_name()
	entry["physics_hz"] = Engine.physics_ticks_per_second
	var line := JSON.stringify(entry)
	print("Rally hitch: ", line, " | ", LOG_PATH)
	# Bound disk growth and writes. If storage is unavailable, console context
	# is still useful; never produce another error flood while diagnosing one.
	var file: FileAccess = null
	if FileAccess.file_exists(LOG_PATH):
		file = FileAccess.open(LOG_PATH, FileAccess.READ_WRITE)
		if file != null and file.get_length() + line.to_utf8_buffer().size() + 1 <= MAX_LOG_BYTES:
			file.seek_end()
		else:
			file = null
	if file == null:
		file = FileAccess.open(LOG_PATH, FileAccess.WRITE)
	if file != null:
		file.store_line(line)
