package t3

import "app:agent"
import "app:keys"
import "libs:dui"

key_context :: proc(ui: ^dui.UI, s: ^State) -> keys.Context {
	composer := s.composer_id != 0 && ui.focus == s.composer_id
	search := s.sidebar.search_id != 0 && ui.focus == s.sidebar.search_id
	return {composer_focus = composer, turn_running = agent.is_running(s.selected), text_focus = composer || search}
}

// The chord the user pressed. dui reports ⌘. as Escape on macOS, the system's cancel key.
event_chord :: proc(e: dui.Event) -> keys.Chord {
	if e.cmd_period do return {.Period, {.Cmd}}
	return {e.key, e.mods}
}

// Runs the commands bound to this frame's key presses, before any widget sees them.
dispatch_keys :: proc(ui: ^dui.UI, s: ^State) {
	if s.settings.recording do return

	ctx := key_context(ui, s)
	for &e in ui.events {
		if e.kind != .Key || e.handled || e.key == .None do continue
		if e.key == .Enter && dui.composing(ui) do continue
		command, found := keys.resolve(&s.keymap, event_chord(e), ctx)
		if !found && e.cmd_period do command, found = keys.resolve(&s.keymap, {e.key, e.mods}, ctx)
		if !found do continue
		e.handled = true
		run_command(ui, s, command)
	}
}

run_command :: proc(ui: ^dui.UI, s: ^State, command: keys.Command) {
	switch command {
	case .Thread_New:
		project := current_project(s)
		new_thread_draft(ui, s, project != nil ? project.id : 0)
	case .Thread_Settle:
		if s.selected != 0 do toggle_settle(ui, s, s.selected)
	case .Thread_Snooze:
		if s.selected != 0 do s.sidebar.snooze_thread = s.selected
	case .Thread_Next:
		select_adjacent(ui, s, 1)
	case .Thread_Previous:
		select_adjacent(ui, s, -1)
	case .Thread_Stop:
		stop_turn(ui, s)
	case .Thread_Steer_Queued:
		steer_queued(ui, s)
	case .Composer_Send:
		send_message(ui, s)
	case .Composer_Send_Alternate:
		send_message(ui, s, alternate = true)
	case .Composer_Focus:
		s.focus_composer = true
	case .Sidebar_Toggle:
		s.sidebar_open = !s.sidebar_open
	case .Search_Focus:
		s.sidebar_open = true
		s.sidebar.focus_search = true
	case .Model_Picker:
		s.model_picker_open = true
	case .Settings_Open:
		s.settings_open = !s.settings_open
	}
	ui.dirty = true
}
