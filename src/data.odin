package app

import "core:encoding/json"
import "core:math/rand"
import "core:strings"
import "core:time"
import "core:unicode/utf8"

Status :: enum u8 {
	Idle,
	Running,
	Done,
	Error,
}

Msg_Kind :: enum u8 {
	User,
	Assistant,
	Work,
}

Work_Kind :: enum u8 {
	Command,
	Edit,
	Read,
}

Work_Entry :: struct {
	kind:   Work_Kind,
	detail: string,
}

Message :: struct {
	kind:     Msg_Kind,
	text:     [dynamic]u8,
	work:     [dynamic]Work_Entry,
	expanded: bool,
	live:     bool,
	started:  f64,
	duration: f64,
	layout:   Layout,
}

Diff_Line_Kind :: enum u8 {
	Ctx,
	Add,
	Del,
	Hunk,
}

Diff_Line :: struct {
	kind:   Diff_Line_Kind,
	old_no: int,
	new_no: int,
	text:   string,
}

Diff_File :: struct {
	path:  string,
	lines: [dynamic]Diff_Line,
	adds:  int,
	dels:  int,
}

Sim :: struct {
	active:       bool,
	started:      f64,
	script:       int,
	next:         f64,
	step:         int,
	work:         ^Message,
	reply:        ^Message,
	stream_start: f64,
	pos:          int,
}

Thread :: struct {
	title:         string,
	status:        Status,
	updated:       f64,
	project:       ^Project,
	messages:      [dynamic]^Message,
	diffs:         [dynamic]^Diff_File,
	scroll:        f32,
	scroll_target: f32,
	stick:         bool,
	snap:          bool,
	sim:           Sim,
	diff_sel:      int,
	diff_scroll:   f32,
}

Project :: struct {
	name:     string,
	path:     string,
	expanded: bool,
	threads:  [dynamic]^Thread,
}

Script_Diff :: struct {
	path: string,
	body: string,
}

Script :: struct {
	work:  []Work_Entry,
	reply: string,
	diffs: []Script_Diff,
}

wall_now :: proc() -> f64 {
	return f64(time.time_to_unix_nano(time.now())) / 1e9
}

add_project :: proc(name, path: string, expanded: bool) -> ^Project {
	p := new(Project)
	p.name = name
	p.path = path
	p.expanded = expanded
	append(&app.projects, p)
	return p
}

make_thread :: proc(p: ^Project, title: string, status: Status, ago: f64) -> ^Thread {
	t := new(Thread)
	t.title = strings.clone(title)
	t.status = status
	t.updated = wall_now() - ago
	t.project = p
	t.stick = true
	t.snap = true
	return t
}

add_thread :: proc(p: ^Project, title: string, status: Status, ago: f64) -> ^Thread {
	t := make_thread(p, title, status, ago)
	append(&p.threads, t)
	return t
}

add_msg :: proc(t: ^Thread, kind: Msg_Kind, text: string) -> ^Message {
	m := new(Message)
	m.kind = kind
	append(&m.text, text)
	append(&t.messages, m)
	return m
}

add_work :: proc(t: ^Thread, duration: f64, entries: ..Work_Entry) -> ^Message {
	m := add_msg(t, .Work, "")
	m.duration = duration
	for e in entries do append(&m.work, e)
	return m
}

add_diff :: proc(t: ^Thread, path, body: string) {
	for d in t.diffs do if d.path == path do return
	append(&t.diffs, parse_diff(path, body))
}

new_thread :: proc(p: ^Project) {
	t := make_thread(p, "New thread", .Idle, 0)
	inject_at(&p.threads, 0, t)
	p.expanded = true
	select_thread(t)
	ui.focus = &app.composer.field
}

select_thread :: proc(t: ^Thread) {
	app.selected = t
	t.snap = true
	t.stick = true
	app.composer.model_open = false
}

title_from :: proc(text: string) -> string {
	first := text
	if i := strings.index_byte(first, '\n'); i >= 0 do first = first[:i]
	first = strings.trim_space(first)
	n := 0
	for _, i in first {
		if n == 48 do return strings.concatenate({strings.trim_right_space(first[:i]), "…"})
		n += 1
	}
	return strings.clone(first)
}

send_message :: proc(t: ^Thread, text: string) -> bool {
	s := strings.trim_space(text)
	if len(s) == 0 || t.status == .Running do return false
	if len(t.messages) == 0 do t.title = title_from(s)
	add_msg(t, .User, s)
	start_sim(t, app.script_next % len(load_scripts()))
	app.script_next += 1
	t.stick = true
	return true
}

start_sim :: proc(t: ^Thread, script: int) {
	t.status = .Running
	t.updated = wall_now()
	t.sim = Sim {
		active  = true,
		script  = script,
		started = ui.time,
		next    = ui.time + 0.8,
	}
}

stop_sim :: proc(t: ^Thread) {
	if !t.sim.active do return
	if t.sim.work != nil && t.sim.work.live {
		t.sim.work.live = false
		t.sim.work.duration = ui.time - t.sim.work.started
	}
	if t.sim.reply == nil {
		add_msg(t, .Assistant, "Stopped. Let me know how you want to continue.")
	} else {
		append(&t.sim.reply.text, "\n\n_Interrupted._")
	}
	t.sim.active = false
	t.status = .Idle
}

update_sims :: proc() {
	for p in app.projects do for t in p.threads do update_sim(t)
}

update_sim :: proc(t: ^Thread) {
	s := &t.sim
	if !s.active || ui.time < s.next do return
	sc := &load_scripts()[s.script]
	if s.step < len(sc.work) {
		if s.work == nil {
			s.work = add_msg(t, .Work, "")
			s.work.live = true
			s.work.expanded = true
			s.work.started = ui.time
		}
		append(&s.work.work, sc.work[s.step])
		s.step += 1
		s.next = ui.time + rand.float64_range(0.45, 1.25)
		t.updated = ui.wall
		return
	}
	if s.reply == nil {
		if s.work != nil {
			s.work.live = false
			s.work.duration = ui.time - s.work.started
			s.work.expanded = false
		}
		s.reply = add_msg(t, .Assistant, "")
		s.stream_start = ui.time
		s.pos = 0
		return
	}
	reply := sc.reply
	target := min(len(reply), int((ui.time - s.stream_start) * 420))
	for target < len(reply) && !utf8.rune_start(reply[target]) do target += 1
	if target > s.pos {
		append(&s.reply.text, reply[s.pos:target])
		s.pos = target
	}
	if s.pos >= len(reply) {
		for d in sc.diffs do add_diff(t, d.path, d.body)
		s.active = false
		t.status = .Done
		t.updated = ui.wall
	}
}

flat_threads :: proc() -> []^Thread {
	out := make([dynamic]^Thread, 0, 16, context.temp_allocator)
	for p in app.projects do for t in p.threads do append(&out, t)
	return out[:]
}

Seed_Message :: struct {
	kind:     Msg_Kind,
	text:     string,
	duration: f64,
	work:     []Work_Entry,
}

Seed_Thread :: struct {
	title:    string,
	status:   Status,
	ago:      f64,
	messages: []Seed_Message,
	diffs:    []Script_Diff,
}

Seed_Project :: struct {
	name:     string,
	path:     string,
	expanded: bool,
	threads:  []Seed_Thread,
}

THREADS_JSON :: #load("../assets/data/threads.json")
SCRIPTS_JSON :: #load("../assets/data/scripts.json")

scripts: []Script

load_scripts :: proc() -> []Script {
	if scripts == nil {
		if err := json.unmarshal(SCRIPTS_JSON, &scripts); err != nil do panic("invalid scripts.json")
	}
	return scripts
}

data_init :: proc() {
	seed: []Seed_Project
	if err := json.unmarshal(THREADS_JSON, &seed, allocator = context.temp_allocator); err != nil do panic("invalid threads.json")
	for sp in seed {
		p := add_project(strings.clone(sp.name), strings.clone(sp.path), sp.expanded)
		for st in sp.threads {
			t := add_thread(p, st.title, st.status, st.ago)
			for sm in st.messages {
				m := add_msg(t, sm.kind, sm.text)
				m.duration = sm.duration
				for e in sm.work do append(&m.work, Work_Entry{e.kind, strings.clone(e.detail)})
			}
			for d in st.diffs do add_diff(t, strings.clone(d.path), strings.clone(d.body))
		}
	}

	app.selected = app.projects[0].threads[0]
	ui.time = 0
	start_sim(app.projects[0].threads[1], 0)
	app.projects[0].threads[1].sim.next = 1.2
	app.script_next = 1
}
