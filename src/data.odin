package t3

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
	title:    string,
	status:   Status,
	updated:  f64,
	project:  ^Project,
	messages: [dynamic]^Message,
	diffs:    [dynamic]^Diff_File,
	sim:      Sim,
	diff_sel: int,
	stick:    bool,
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

wall_now :: proc() -> f64 {
	return f64(time.time_to_unix_nano(time.now())) / 1e9
}

make_thread :: proc(p: ^Project, title: string, status: Status, ago: f64) -> ^Thread {
	t := new(Thread)
	t.title = strings.clone(title)
	t.status = status
	t.updated = wall_now() - ago
	t.project = p
	t.stick = true
	return t
}

add_msg :: proc(t: ^Thread, kind: Msg_Kind, text: string) -> ^Message {
	m := new(Message)
	m.kind = kind
	append(&m.text, text)
	append(&t.messages, m)
	return m
}

add_diff :: proc(t: ^Thread, path, body: string) {
	for d in t.diffs {
		if d.path == path do return
	}
	append(&t.diffs, parse_diff(path, body))
}

data_init :: proc(s: ^State) {
	if err := json.unmarshal(SCRIPTS_JSON, &s.scripts); err != nil {
		panic("invalid scripts.json")
	}

	seed: []Seed_Project
	if err := json.unmarshal(THREADS_JSON, &seed, allocator = context.temp_allocator); err != nil {
		panic("invalid threads.json")
	}
	for sp in seed {
		p := new(Project)
		p.name = strings.clone(sp.name)
		p.path = strings.clone(sp.path)
		p.expanded = sp.expanded
		append(&s.projects, p)
		for st in sp.threads {
			t := make_thread(p, st.title, st.status, st.ago)
			append(&p.threads, t)
			for sm in st.messages {
				m := add_msg(t, sm.kind, sm.text)
				m.duration = sm.duration
				for e in sm.work {
					append(&m.work, Work_Entry{e.kind, strings.clone(e.detail)})
				}
			}
			for d in st.diffs {
				add_diff(t, strings.clone(d.path), strings.clone(d.body))
			}
		}
	}

	s.selected = s.projects[0].threads[0]
	start_sim(s.projects[0].threads[1], 0, 0)
	s.projects[0].threads[1].sim.next = 1.2
	s.script_next = 1
}

new_thread :: proc(s: ^State, p: ^Project) {
	t := make_thread(p, "New thread", .Idle, 0)
	inject_at(&p.threads, 0, t)
	p.expanded = true
	s.selected = t
	s.focus_composer = true
}

title_from :: proc(text: string) -> string {
	first := text
	if i := strings.index_byte(first, '\n'); i >= 0 {
		first = first[:i]
	}
	first = strings.trim_space(first)
	n := 0
	for _, i in first {
		if n == 48 {
			return strings.concatenate({strings.trim_right_space(first[:i]), "…"})
		}
		n += 1
	}
	return strings.clone(first)
}

send_message :: proc(s: ^State, t: ^Thread, text: string, now: f64) -> bool {
	trimmed := strings.trim_space(text)
	if len(trimmed) == 0 || t.status == .Running {
		return false
	}
	if len(t.messages) == 0 {
		t.title = title_from(trimmed)
	}
	add_msg(t, .User, trimmed)
	start_sim(t, s.script_next % len(s.scripts), now)
	s.script_next += 1
	t.stick = true
	return true
}

start_sim :: proc(t: ^Thread, script: int, now: f64) {
	t.status = .Running
	t.updated = wall_now()
	t.sim = Sim {
		active  = true,
		script  = script,
		started = now,
		next    = now + 0.8,
	}
}

stop_sim :: proc(t: ^Thread, now: f64) {
	if !t.sim.active do return

	if t.sim.work != nil && t.sim.work.live {
		t.sim.work.live = false
		t.sim.work.duration = now - t.sim.work.started
	}
	if t.sim.reply == nil {
		add_msg(t, .Assistant, "Stopped. Let me know how you want to continue.")
	} else {
		append(&t.sim.reply.text, "\n\n_Interrupted._")
	}
	t.sim.active = false
	t.status = .Idle
}

update_sim :: proc(s: ^State, t: ^Thread, now: f64) -> (wake_at: f64) {
	sim := &t.sim
	if !sim.active {
		return 0
	}
	if now < sim.next {
		return sim.next
	}
	sc := &s.scripts[sim.script]
	if sim.step < len(sc.work) {
		if sim.work == nil {
			sim.work = add_msg(t, .Work, "")
			sim.work.live = true
			sim.work.expanded = true
			sim.work.started = now
		}
		append(&sim.work.work, sc.work[sim.step])
		sim.step += 1
		sim.next = now + rand.float64_range(0.45, 1.25)
		t.updated = wall_now()
		return sim.next
	}
	if sim.reply == nil {
		if sim.work != nil {
			sim.work.live = false
			sim.work.duration = now - sim.work.started
			sim.work.expanded = false
		}
		sim.reply = add_msg(t, .Assistant, "")
		sim.stream_start = now
		sim.pos = 0
		return now
	}
	reply := sc.reply
	target := min(len(reply), int((now - sim.stream_start) * 420))
	for target < len(reply) && !utf8.rune_start(reply[target]) {
		target += 1
	}
	if target > sim.pos {
		append(&sim.reply.text, reply[sim.pos:target])
		sim.pos = target
	}
	if sim.pos >= len(reply) {
		for d in sc.diffs {
			add_diff(t, d.path, d.body)
		}
		sim.active = false
		t.status = .Done
		t.updated = wall_now()
		return 0
	}
	return now
}

hunk_num :: proc(ln: string, sign: u8) -> int {
	i := strings.index_byte(ln, sign)
	if i < 0 {
		return 1
	}
	i += 1
	n := 0
	for i < len(ln) && ln[i] >= '0' && ln[i] <= '9' {
		n = n * 10 + int(ln[i] - '0')
		i += 1
	}
	return n
}

parse_diff :: proc(path, body: string) -> ^Diff_File {
	f := new(Diff_File)
	f.path = path
	old_no, new_no := 0, 0
	rest := strings.trim(body, "\n")
	for ln in strings.split_lines_iterator(&rest) {
		if strings.has_prefix(ln, "@@") {
			old_no = hunk_num(ln, '-')
			new_no = hunk_num(ln, '+')
			append(&f.lines, Diff_Line{.Hunk, 0, 0, ln})
			continue
		}
		c: u8 = len(ln) > 0 ? ln[0] : ' '
		txt := len(ln) > 0 ? ln[1:] : ""
		switch c {
		case '+':
			append(&f.lines, Diff_Line{.Add, 0, new_no, txt})
			new_no += 1
			f.adds += 1
		case '-':
			append(&f.lines, Diff_Line{.Del, old_no, 0, txt})
			old_no += 1
			f.dels += 1
		case:
			append(&f.lines, Diff_Line{.Ctx, old_no, new_no, txt})
			old_no += 1
			new_no += 1
		}
	}
	return f
}

diff_totals :: proc(t: ^Thread) -> (adds, dels: int) {
	for d in t.diffs {
		adds += d.adds
		dels += d.dels
	}
	return
}
