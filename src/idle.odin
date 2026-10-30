package app

import "core:math"
import rl "vendor:raylib"

RAYLIB_SHARED :: #config(RAYLIB_SHARED, false)

when ODIN_OS == .Darwin && !RAYLIB_SHARED {
	foreign import raylib_glfw "vendor:raylib/macos/libraylib.a"

	@(default_calling_convention = "c")
	foreign raylib_glfw {
		glfwWaitEventsTimeout :: proc(timeout: f64) ---
	}

	wait_events :: proc(timeout: f64) -> bool {
		glfwWaitEventsTimeout(timeout)
		return true
	}
} else {
	wait_events :: proc(timeout: f64) -> bool {
		return false
	}
}

animating :: proc() -> bool {
	if ui.down || ui.drag != .None do return true
	if app.sidebar_anim != (app.sidebar_open ? 1 : 0) do return true
	if app.diff_anim != (app.diff_open ? 1 : 0) do return true
	if len(app.toast_text) > 0 && ui.time - app.toast_t < 2.6 do return true
	for p in app.projects do for t in p.threads {
		if t.status == .Running || t.sim.active || t.scroll != t.scroll_target do return true
	}
	return false
}

idle_wait :: proc() {
	if state.busy_frames > 0 {
		state.busy_frames -= 1
		return
	}
	if animating() do return
	timeout := 1.0
	if f := ui.focus; f != nil {
		phase := math.mod(rl.GetTime() - f.blink, 1.06)
		timeout = min(timeout, phase < 0.6 ? 0.6 - phase : 1.06 - phase)
	}
	if wait_events(max(timeout, 0.01)) do state.busy_frames = 2
}
