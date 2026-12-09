package t3

import "core:fmt"
import "core:sys/posix"

Snooze_Preset :: struct {
	label: string,
	until: i64,
}

@(private = "file")
local_tm :: proc(unix: i64) -> posix.tm {
	t := posix.time_t(unix)
	tm: posix.tm
	posix.localtime_r(&t, &tm)
	return tm
}

// Local wall-clock time on the day `days` after `now`, at hour:00. mktime resolves DST.
@(private = "file")
local_at :: proc(now: i64, days: int, hour: int) -> i64 {
	tm := local_tm(now)
	tm.tm_mday += i32(days)
	tm.tm_hour = i32(hour)
	tm.tm_min = 0
	tm.tm_sec = 0
	tm.tm_isdst = -1
	return i64(posix.mktime(&tm))
}

snooze_presets :: proc(now: i64) -> []Snooze_Preset {
	tm := local_tm(now)
	to_monday := (1 - tm.tm_wday + 7) % 7
	if to_monday == 0 do to_monday = 7
	out := make([]Snooze_Preset, 4, context.temp_allocator)
	out[0] = {"In 1 hour", now + 3600}
	out[1] = {"In 3 hours", now + 3 * 3600}
	out[2] = {"Tomorrow 9am", local_at(now, 1, 9)}
	out[3] = {"Next Monday 9am", local_at(now, int(to_monday), 9)}
	return out
}

@(private = "file")
MONTHS := [?]string{"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"}
@(private = "file")
WEEKDAYS := [?]string{"Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"}

// "now", "5m", "3h", "2d", then "Dec 3".
rel_time :: proc(unix, now: i64) -> string {
	d := now - unix
	switch {
	case d < 60:
		return "now"
	case d < 3600:
		return fmt.tprintf("%dm", d / 60)
	case d < 86400:
		return fmt.tprintf("%dh", d / 3600)
	case d < 7 * 86400:
		return fmt.tprintf("%dd", d / 86400)
	}
	tm := local_tm(unix)
	return fmt.tprintf("%s %d", MONTHS[tm.tm_mon], tm.tm_mday)
}

// The wake time as the snooze menu words it: "3pm", "3:30pm", "Mon 9am" on another day.
wake_label :: proc(until, now: i64) -> string {
	tm := local_tm(until)
	hour := tm.tm_hour % 12
	if hour == 0 do hour = 12
	ampm := tm.tm_hour < 12 ? "am" : "pm"
	clock := tm.tm_min == 0 ? fmt.tprintf("%d%s", hour, ampm) : fmt.tprintf("%d:%02d%s", hour, tm.tm_min, ampm)

	now_tm := local_tm(now)
	if tm.tm_yday == now_tm.tm_yday && tm.tm_year == now_tm.tm_year do return clock
	return fmt.tprintf("%s %s", WEEKDAYS[tm.tm_wday], clock)
}
