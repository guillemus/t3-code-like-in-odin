package t3

import "app:agent"
import "app:db"
import "base:runtime"
import "core:c"
import "core:fmt"
import "core:mem/virtual"
import "core:strings"
import "core:sync"
import "libs:dui"
import sdl "libs:dui/libs/sdl3"

db_ok :: proc(err: db.Error, what: string) -> bool {
	if err == .None do return true
	fmt.eprintfln("db %s: %v %s", what, err, db.error_message())
	return false
}

lists_reload :: proc(s: ^State) {
	alloc := virtual.arena_allocator(&s.lists_arena)
	free_all(alloc)
	projects, perr := db.project_list(alloc)
	threads, terr := db.thread_list(alloc)
	db_ok(perr, "project_list")
	db_ok(terr, "thread_list")
	s.projects, s.threads = projects, threads
	s.lists_dirty = false
}

timeline_reload :: proc(s: ^State) {
	tl := &s.timeline
	if tl.thread != s.selected {
		tl.thread = s.selected
		tl.turns = TURNS_PAGE
	}
	alloc := virtual.arena_allocator(&tl.arena)
	free_all(alloc)
	tl.items, tl.queued, tl.more, tl.dirty = nil, nil, false, false
	if s.selected == 0 do return

	items, err := db.items_latest(s.selected, tl.turns, alloc)
	db_ok(err, "items_latest")
	queued, qerr := db.items_queued(s.selected, alloc)
	db_ok(qerr, "items_queued")
	tl.items, tl.queued = items, queued

	turns := 0
	last: i64 = -1
	for item in items {
		if item.turn != last do turns += 1
		last = item.turn
	}
	tl.more = turns >= tl.turns
}

// Loads `TURNS_PAGE` more turns of the selected thread on the next frame.
timeline_load_earlier :: proc(s: ^State) {
	if !s.timeline.more do return
	s.timeline.turns += TURNS_PAGE
	s.timeline.dirty = true
}

// Reloads what actions changed. Runs at the start of a frame, never in the middle: drawn strings point into these lists.
refresh :: proc(s: ^State) {
	if s.lists_dirty do lists_reload(s)
	if s.timeline.dirty || s.timeline.thread != s.selected do timeline_reload(s)
}

changed :: proc(ui: ^dui.UI, s: ^State, thread: i64) {
	s.lists_dirty = true
	if thread == s.selected do s.timeline.dirty = true
	ui.dirty = true
}

thread_load :: proc(id: i64) -> (db.Thread, bool) {
	if id == 0 do return {}, false
	t, err := db.thread_get(id, context.temp_allocator)
	return t, err == .None
}

title_from :: proc(text: string) -> string {
	first := text
	if i := strings.index_byte(first, '\n'); i >= 0 do first = first[:i]
	first = strings.trim_space(first)
	n := 0
	for _, i in first {
		if n == 60 do return strings.concatenate({strings.trim_right_space(first[:i]), "…"}, context.temp_allocator)
		n += 1
	}
	return first
}

composer_text :: proc(s: ^State) -> string {
	return strings.to_string(s.composer)
}

composer_save :: proc(s: ^State) {
	if s.selected == 0 do return
	text := composer_text(s)
	if t := find_thread(s, s.selected); t != nil && t.draft == text do return
	db_ok(db.thread_set_draft(s.selected, text), "thread_set_draft")
	s.lists_dirty = true
}

composer_load :: proc(s: ^State) {
	strings.builder_reset(&s.composer)
	if t, ok := thread_load(s.selected); ok do strings.write_string(&s.composer, t.draft)
}

select_thread :: proc(ui: ^dui.UI, s: ^State, id: i64) {
	s.focus_composer = true
	if s.narrow do s.sidebar_open = false
	if id == s.selected do return

	composer_save(s)
	s.selected = id
	composer_load(s)
	s.chat.stick = true
	if t, ok := thread_load(id); ok && t.status == "done" {
		db_ok(db.thread_set_status(id, ""), "thread_set_status")
	}
	changed(ui, s, id)
}

new_thread_draft :: proc(ui: ^dui.UI, s: ^State, project: i64) {
	composer_save(s)
	s.selected = 0
	s.new_project = project
	strings.builder_reset(&s.composer)
	s.focus_composer = true
	if s.narrow do s.sidebar_open = false
	changed(ui, s, 0)
}

live_ensure :: proc(s: ^State, thread: i64) -> ^Live {
	if live := s.lives[thread]; live != nil do return live
	live := new(Live)
	s.lives[thread] = live
	return live
}

// Sends the composer's text: a new turn, or a follow-up to the running one (steer or queue).
send_message :: proc(ui: ^dui.UI, s: ^State, alternate := false) {
	text := strings.trim_space(composer_text(s))
	if text == "" do return
	text = strings.clone(text, context.temp_allocator)

	id := s.selected
	if id == 0 {
		project := current_project(s)
		if project == nil {
			toast(ui, s, "Add a project first")
			return
		}
		err: db.Error
		id, err = db.thread_create(project.id, title_from(text), s.default_model, s.default_effort)
		if !db_ok(err, "thread_create") do return
		s.selected = id
	}
	t, ok := thread_load(id)
	if !ok do return

	strings.builder_reset(&s.composer)
	db_ok(db.thread_set_draft(id, ""), "thread_set_draft")
	db_ok(db.thread_settle(id, nil), "thread_settle")
	db_ok(db.thread_snooze(id, nil), "thread_snooze")
	db_ok(db.thread_touch(id), "thread_touch")
	s.chat.stick = true

	mode := s.follow_up
	if alternate do mode = mode == .Steer ? .Queue : .Steer
	switch {
	case !agent.is_running(id):
		turn_start(ui, s, t, text)
	case mode == .Queue:
		_, err := db.item_add(id, 0, .Queued, text)
		db_ok(err, "item_add")
	case:
		steer_text(ui, s, id, text)
	}
	changed(ui, s, id)
}

@(private = "file")
steer_text :: proc(ui: ^dui.UI, s: ^State, id: i64, text: string) -> bool {
	if err := agent.steer(id, text); err != .None {
		toast(ui, s, fmt.tprintf("Couldn't send: %v", err))
		return false
	}
	append(&live_ensure(s, id).outgoing, false)
	return true
}

// Starts a turn with text in a thread that isn't running.
turn_start :: proc(ui: ^dui.UI, s: ^State, t: db.Thread, text: string) {
	turn, err := db.item_turn_next(t.id)
	if !db_ok(err, "item_turn_next") do return
	_, err = db.item_add(t.id, turn, .User, text)
	db_ok(err, "item_add")
	db_ok(db.thread_set_status(t.id, ""), "thread_set_status")

	live := live_ensure(s, t.id)
	live.turn = turn
	live.started = ui.time
	live.stopping = false
	live.failed = false
	live.interrupted = false
	strings.builder_reset(&live.text)
	clear(&live.outgoing)

	project, perr := db.project_get(t.project, context.temp_allocator)
	if !db_ok(perr, "project_get") do return
	start := agent.Start {
		cwd        = project.path,
		model      = t.model,
		effort     = t.effort,
		session_id = t.session_id,
	}
	if aerr := agent.start_turn(t.id, text, start); aerr != .None {
		_, err = db.item_add(t.id, turn, .Error, fmt.tprintf("Couldn't start Claude Code: %v", aerr))
		db_ok(err, "item_add")
		db_ok(db.thread_set_status(t.id, "failed"), "thread_set_status")
		return
	}
	append(&live.outgoing, true)
	changed(ui, s, t.id)
}

stop_turn :: proc(ui: ^dui.UI, s: ^State) {
	if !agent.is_running(s.selected) do return
	agent.interrupt(s.selected)
	live_ensure(s, s.selected).stopping = true
	ui.dirty = true
}

// Sends the first queued message now: into the running turn, or as a new turn.
steer_queued :: proc(ui: ^dui.UI, s: ^State) {
	if len(s.timeline.queued) == 0 do return
	item := s.timeline.queued[0]
	send_queued(ui, s, item)
}

@(private = "file")
send_queued :: proc(ui: ^dui.UI, s: ^State, item: db.Item) {
	text := strings.clone(item.body, context.temp_allocator)
	if agent.is_running(item.thread) {
		if !steer_text(ui, s, item.thread, text) do return
	} else {
		t, ok := thread_load(item.thread)
		if !ok do return
		turn_start(ui, s, t, text)
	}
	db_ok(db.item_delete(item.id), "item_delete")
	changed(ui, s, item.thread)
}

remove_queued :: proc(ui: ^dui.UI, s: ^State, item_id: i64) {
	db_ok(db.item_delete(item_id), "item_delete")
	changed(ui, s, s.selected)
}

// Threads in sidebar order for one section. Temp memory, pointers into s.threads.
section_threads :: proc(s: ^State, section: Section) -> []^db.Thread {
	now := db.now_unix()
	out := make([dynamic]^db.Thread, context.temp_allocator)
	for &t in s.threads {
		if thread_section(&t, now) == section do append(&out, &t)
	}
	return out[:]
}

// The threads next/previous walk through: working, active, snoozed.
thread_order :: proc(s: ^State) -> []i64 {
	out := make([dynamic]i64, context.temp_allocator)
	for section in ([]Section{.Working, .Active, .Snoozed}) {
		for t in section_threads(s, section) do append(&out, t.id)
	}
	return out[:]
}

select_adjacent :: proc(ui: ^dui.UI, s: ^State, step: int) {
	order := thread_order(s)
	if len(order) == 0 do return
	at := -1
	for id, i in order {
		if id == s.selected do at = i
	}
	next := at < 0 ? 0 : (at + step + len(order)) % len(order)
	select_thread(ui, s, order[next])
}

// Settles the thread, or unsettles a settled one. Settling the selected thread moves to the next unsettled one.
toggle_settle :: proc(ui: ^dui.UI, s: ^State, id: i64) {
	t, ok := thread_load(id)
	if !ok do return
	if _, settled := t.settled_at.?; settled {
		db_ok(db.thread_settle(id, nil), "thread_settle")
		changed(ui, s, id)
		return
	}
	if agent.is_running(id) {
		toast(ui, s, "Can't settle a thread while it's working")
		return
	}

	next: i64
	if id == s.selected {
		order := thread_order(s)
		for other, i in order {
			if other != id do continue
			if i + 1 < len(order) {
				next = order[i + 1]
			} else if i > 0 {
				next = order[i - 1]
			}
		}
	}
	db_ok(db.thread_settle(id, db.now_unix()), "thread_settle")
	db_ok(db.thread_snooze(id, nil), "thread_snooze")
	db_ok(db.thread_set_status(id, ""), "thread_set_status")
	changed(ui, s, id)
	if id != s.selected do return
	if next != 0 {
		select_thread(ui, s, next)
	} else {
		new_thread_draft(ui, s, t.project)
	}
}

// Snoozes the thread until the unix time, or wakes it with nil.
snooze :: proc(ui: ^dui.UI, s: ^State, id: i64, until: Maybe(i64)) {
	db_ok(db.thread_snooze(id, until), "thread_snooze")
	if until != nil do db_ok(db.thread_settle(id, nil), "thread_settle")
	changed(ui, s, id)
}

add_project :: proc(ui: ^dui.UI, s: ^State, path: string) {
	id, err := db.project_add(path)
	if !db_ok(err, "project_add") {
		toast(ui, s, "Couldn't add the project")
		return
	}
	new_thread_draft(ui, s, id)
}

set_model :: proc(ui: ^dui.UI, s: ^State, model, effort: string) {
	if s.selected != 0 {
		db_ok(db.thread_set_model(s.selected, model, effort), "thread_set_model")
	}
	delete(s.default_model)
	delete(s.default_effort)
	s.default_model = strings.clone(model)
	s.default_effort = strings.clone(effort)
	db_ok(db.pref_set("model", model), "pref_set")
	db_ok(db.pref_set("effort", effort), "pref_set")
	changed(ui, s, s.selected)
}

set_follow_up :: proc(s: ^State, follow_up: Follow_Up) {
	s.follow_up = follow_up
	db_ok(db.pref_set("follow_up", follow_up == .Queue ? "queue" : "steer"), "pref_set")
}

prefs_load :: proc(s: ^State) {
	model, _ := db.pref_get("model")
	effort, _ := db.pref_get("effort")
	follow_up, _ := db.pref_get("follow_up", context.temp_allocator)
	s.default_model, s.default_effort = model, effort
	s.follow_up = follow_up == "queue" ? .Queue : .Steer
}

// The folder dialog answers on the main thread during SDL's event pump, outside app().
@(private = "file")
picked: struct {
	mu:   sync.Mutex,
	path: string,
	wake: proc(user: rawptr),
	user: rawptr,
}

pick_folder :: proc(ui: ^dui.UI) {
	picked.wake, picked.user = ui.host.wake, ui.host.user
	count: c.int
	windows := sdl.GetWindows(&count)
	window: ^sdl.Window = count > 0 ? windows[0] : nil
	sdl.ShowOpenFolderDialog(on_folder, nil, window, nil, false)
}

@(private = "file")
on_folder :: proc "c" (userdata: rawptr, list: [^]cstring, filter: c.int) {
	context = runtime.default_context()
	if list == nil || list[0] == nil do return
	sync.lock(&picked.mu)
	delete(picked.path, runtime.heap_allocator())
	picked.path = strings.clone(string(list[0]), runtime.heap_allocator())
	sync.unlock(&picked.mu)
	if picked.wake != nil do picked.wake(picked.user)
}

// Adds the folder the dialog returned, if any.
take_picked_folder :: proc(ui: ^dui.UI, s: ^State) {
	sync.lock(&picked.mu)
	path := picked.path
	picked.path = ""
	sync.unlock(&picked.mu)
	if path == "" do return
	add_project(ui, s, path)
	delete(path, runtime.heap_allocator())
}
