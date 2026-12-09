package t3

import "app:agent"
import "app:db"
import "app:keys"
import "core:mem/virtual"
import "core:strings"
import "libs:dui"

TURNS_PAGE :: 20
SETTLED_PAGE :: 10

Thread_Status :: enum u8 {
	None,
	Working,
	Done,
	Failed,
}

// What sending while a turn runs does. The alternate shortcut does the other one.
Follow_Up :: enum u8 {
	Steer,
	Queue,
}

Section :: enum u8 {
	Working,
	Active,
	Snoozed,
	Settled,
}

// Runtime state of a thread that talked to Claude since the app started.
Live :: struct {
	// The db turn new items go to.
	turn:        i64,
	// ui.time when the current work began.
	started:     f64,
	// Assistant text streamed and not finished yet.
	text:        strings.Builder,
	// One entry per message written to Claude and not echoed yet: true if already in the timeline.
	outgoing:    [dynamic]bool,
	stopping:    bool,
	failed:      bool,
	interrupted: bool,
}

// The selected thread's items, the last `turns` turns of it.
Timeline :: struct {
	thread: i64,
	turns:  int,
	items:  []db.Item,
	queued: []db.Item,
	more:   bool,
	arena:  virtual.Arena,
	dirty:  bool,
}

State :: struct {
	projects:          []db.Project,
	threads:           []db.Thread,
	lists_arena:       virtual.Arena,
	lists_dirty:       bool,
	// 0 is a new thread not created yet, in new_project.
	selected:          i64,
	new_project:       i64,
	timeline:          Timeline,
	lives:             map[i64]^Live,
	keymap:            keys.Keymap,
	keymap_path:       string,
	keymap_checked:    f64,
	follow_up:         Follow_Up,
	default_model:     string,
	default_effort:    string,
	agent_ready:       bool,
	composer:          strings.Builder,
	composer_id:       dui.Id,
	focus_composer:    bool,
	model_picker_open: bool,
	settings_open:     bool,
	sidebar_open:      bool,
	narrow:            bool,
	toast:             string,
	toast_at:          f64,
	sidebar:           Sidebar_State,
	chat:              Chat_State,
	compose:           Composer_State,
	settings:          Settings_State,
}

toast :: proc(ui: ^dui.UI, s: ^State, text: string) {
	delete(s.toast)
	s.toast = strings.clone(text)
	s.toast_at = ui.time
}

find_thread :: proc(s: ^State, id: i64) -> ^db.Thread {
	for &t in s.threads {
		if t.id == id do return &t
	}
	return nil
}

find_project :: proc(s: ^State, id: i64) -> ^db.Project {
	for &p in s.projects {
		if p.id == id do return &p
	}
	return nil
}

// The project of the selected thread, or of the new thread being written.
current_project :: proc(s: ^State) -> ^db.Project {
	if t := find_thread(s, s.selected); t != nil do return find_project(s, t.project)
	if p := find_project(s, s.new_project); p != nil do return p
	if len(s.projects) > 0 do return &s.projects[0]
	return nil
}

thread_status :: proc(t: ^db.Thread) -> Thread_Status {
	if agent.is_running(t.id) do return .Working
	switch t.status {
	case "done":
		return .Done
	case "failed":
		return .Failed
	}
	return .None
}

thread_section :: proc(t: ^db.Thread, now: i64) -> Section {
	if agent.is_running(t.id) do return .Working
	if _, settled := t.settled_at.?; settled do return .Settled
	if until, snoozed := t.snoozed_until.?; snoozed && until > now do return .Snoozed
	return .Active
}

live_get :: proc(s: ^State, thread: i64) -> ^Live {
	return s.lives[thread]
}

// The model and effort the next turn of the thread uses.
thread_model :: proc(s: ^State, t: ^db.Thread) -> (model, effort: string) {
	if t == nil do return s.default_model, s.default_effort
	return t.model, t.effort
}

model_label :: proc(value: string) -> string {
	models, _ := agent.models()
	for m in models {
		if m.value == value do return m.display_name
	}
	if value == "" do return "Default"
	return value
}
