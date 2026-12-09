package agent

import "app:config"
import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import "libs:claude"

// Claude Code sessions, one reader thread per live thread. Writes (say, interrupt,
// set_model) are made by the caller's thread. Readers only queue events for `drain`.

Error :: claude.Error

Models_State :: enum u8 {
	Loading,
	Ready,
	// claude didn't start: no models until the app restarts.
	Failed,
}

Model :: struct {
	value, display_name, description: string,
	effort_levels:                    []string,
}

Start :: struct {
	cwd, model, effort, session_id: string,
}

Turn_Started :: struct {}

Text_Delta :: struct {
	text: string,
}

// A finished assistant text block. It replaces the text streamed before it.
Text :: struct {
	text: string,
}

Tool_Started :: struct {
	id, name, input: string,
}

Tool_Done :: struct {
	id, text: string,
	is_error: bool,
}

// A message entered the conversation. This is when it joins the timeline.
User_Echo :: struct {
	text: string,
}

// One per `result`. A turn can end interrupted, or with an error.
Turn_Done :: struct {
	session_id:  string,
	is_error:    bool,
	text:        string,
	interrupted: bool,
	duration_ms: int,
}

// Claude Code is done with all work for the thread.
Idle :: struct {}

// The process died. The session is gone: the next start_turn resumes it.
Failed :: struct {
	message: string,
}

Event :: union {
	Turn_Started,
	Text_Delta,
	Text,
	Tool_Started,
	Tool_Done,
	User_Echo,
	Turn_Done,
	Idle,
	Failed,
}

Envelope :: struct {
	thread: i64,
	event:  Event,
}

// Reader threads and the package state use the heap, not the temp allocator.
@(private)
heap :: proc() -> mem.Allocator {
	return runtime.heap_allocator()
}

@(private)
Queued :: struct {
	gen:      u64,
	envelope: Envelope,
}

@(private)
Reader :: struct {
	thread_id: i64,
	gen:       u64,
	session:   ^claude.Session,
}

@(private)
Worker :: struct {
	gen:           u64,
	session:       ^claude.Session,
	reader:        ^Reader,
	reader_thread: ^thread.Thread,
	cwd, model:    string,
	effort:        string,
	running:       bool,
	last_used:     time.Tick,
}

// `mu` guards the fields under it. The caller's thread owns `workers` and `next_gen`.
@(private)
State :: struct {
	wake:         proc(user: rawptr),
	user:         rawptr,
	wake_pending: bool,
	mu:           sync.Mutex,
	queue:        [dynamic]Queued,
	models:       []Model,
	models_state: Models_State,
	epoch:        u64,
	next_gen:     u64,
	workers:      map[i64]^Worker,
}

@(private)
state: State

// `wake` is called from any thread, often and in bursts: drain everything each time.
init :: proc(wake: proc(user: rawptr), user: rawptr) {
	state.wake = wake
	state.user = user
	state.queue = make([dynamic]Queued, heap())
	state.workers = make(map[i64]^Worker, heap())

	sync.lock(&state.mu)
	state.epoch += 1
	epoch := state.epoch
	sync.unlock(&state.mu)

	thread.create_and_start_with_poly_data(epoch, probe_models, self_cleanup = true)
}

// Cancels and closes every session, waiting for their readers. A probe still running ends on its own.
shutdown :: proc() {
	ids := make([dynamic]i64, context.temp_allocator)
	for thread_id in state.workers do append(&ids, thread_id)
	for thread_id in ids do stop_worker(thread_id)
	delete(state.workers)
	state.workers = {}

	sync.lock(&state.mu)
	defer sync.unlock(&state.mu)
	state.epoch += 1
	for queued in state.queue do delete_event(queued.envelope.event, heap())
	delete(state.queue)
	state.queue = {}
	free_models(state.models)
	state.models = nil
	state.models_state = .Loading
}

// The models this account can use. A background probe started by `init` fills them.
models :: proc() -> ([]Model, Models_State) {
	sync.lock(&state.mu)
	defer sync.unlock(&state.mu)

	return state.models, state.models_state
}

// Writes the message to the thread's session, opening the session if there is none. The thread must not be running.
start_turn :: proc(thread_id: i64, text: string, start: Start) -> Error {
	worker := state.workers[thread_id]
	resume := start.session_id
	if worker != nil && (worker.cwd != start.cwd || worker.effort != start.effort) {
		if session_id := stop_worker(thread_id); session_id != "" do resume = session_id
		worker = nil
	}

	if worker == nil {
		new_worker, err := open_worker(thread_id, start, resume)
		if err != .None do return err
		worker = new_worker
	} else if worker.model != start.model {
		model := start.model
		if model == "" do model = "default"
		if err := claude.set_model(worker.session, model); err != .None do return err

		delete(worker.model, heap())
		worker.model = dup(start.model)
	}

	if err := claude.say(worker.session, text); err != .None {
		stop_worker(thread_id)
		return err
	}
	worker.running = true
	worker.last_used = time.tick_now()

	return .None
}

// Writes the message into the running turn. It is folded in at the turn's next tool call.
steer :: proc(thread_id: i64, text: string) -> Error {
	worker := state.workers[thread_id]
	if worker == nil do return .Closed

	worker.last_used = time.tick_now()
	return claude.say(worker.session, text)
}

// Stops the thread's current turn. Its Turn_Done comes with interrupted set.
interrupt :: proc(thread_id: i64) {
	worker := state.workers[thread_id]
	if worker == nil do return

	_ = claude.interrupt(worker.session)
}

// True from start_turn until the Idle of the turn was drained.
is_running :: proc(thread_id: i64) -> bool {
	worker := state.workers[thread_id]
	return worker != nil && worker.running
}

// The queued events. Strings are copied into `allocator`. Call it from the caller's thread, once per frame.
drain :: proc(allocator := context.temp_allocator) -> []Envelope {
	sync.atomic_store(&state.wake_pending, false)

	sync.lock(&state.mu)
	taken := make([]Queued, len(state.queue), context.temp_allocator)
	copy(taken, state.queue[:])
	clear(&state.queue)
	sync.unlock(&state.mu)

	out := make([dynamic]Envelope, 0, len(taken), allocator)
	for queued in taken {
		envelope := queued.envelope
		defer delete_event(envelope.event, heap())

		worker := state.workers[envelope.thread]
		if worker == nil || worker.gen != queued.gen do continue

		if _, idle := envelope.event.(Idle); idle {
			worker.running = false
			worker.last_used = time.tick_now()
		}
		append(&out, Envelope{thread = envelope.thread, event = clone_event(envelope.event, allocator)})

		if _, failed := envelope.event.(Failed); failed {
			worker.running = false
			stop_worker(envelope.thread)
		}
	}

	return out[:]
}

// Closes the sessions idle for longer than `idle_for`. They resume with the next start_turn.
reap :: proc(idle_for: time.Duration) {
	stale := make([dynamic]i64, context.temp_allocator)
	for thread_id, worker in state.workers {
		if !worker.running && time.tick_since(worker.last_used) > idle_for do append(&stale, thread_id)
	}
	for thread_id in stale do stop_worker(thread_id)
}

@(private)
open_worker :: proc(thread_id: i64, start: Start, resume: string) -> (^Worker, Error) {
	session, err := claude.open(
		{
			model = start.model,
			effort = start.effort,
			cwd = start.cwd,
			resume = resume,
			claude_path = config.claude_path(),
			setting_sources = {.User, .Project},
			permission_mode = .Bypass_Permissions,
			partial_messages = true,
			extra_args = {"--replay-user-messages"},
			env = {"CLAUDE_CODE_EMIT_SESSION_STATE_EVENTS=1"},
		},
		heap(),
	)
	if err != .None do return nil, err

	state.next_gen += 1
	reader := new(Reader, heap())
	reader^ = Reader {
		thread_id = thread_id,
		gen       = state.next_gen,
		session   = session,
	}

	worker := new(Worker, heap())
	worker^ = Worker {
		gen       = state.next_gen,
		session   = session,
		reader    = reader,
		cwd       = dup(start.cwd),
		model     = dup(start.model),
		effort    = dup(start.effort),
		last_used = time.tick_now(),
	}
	worker.reader_thread = thread.create_and_start_with_poly_data(reader, read_loop)
	state.workers[thread_id] = worker

	return worker, .None
}

// Stops the thread's reader and closes its session. Returns the session id in temp memory.
@(private)
stop_worker :: proc(thread_id: i64) -> string {
	worker, found := state.workers[thread_id]
	if !found do return ""
	delete_key(&state.workers, thread_id)

	claude.cancel(worker.session)
	thread.join(worker.reader_thread)
	thread.destroy(worker.reader_thread)

	session_id := strings.clone(worker.session.session_id, context.temp_allocator)
	claude.close(worker.session)

	free(worker.reader, heap())
	delete(worker.cwd, heap())
	delete(worker.model, heap())
	delete(worker.effort, heap())
	free(worker, heap())

	return session_id
}

@(private)
read_loop :: proc(reader: ^Reader) {
	for {
		message, ok := claude.receive(reader.session)
		if !ok {
			if reader.session.err != .Cancelled {
				push(reader, Failed{message = failure_text(reader.session)})
			}
			return
		}

		translate(reader, message)
		free_all(context.temp_allocator)
	}
}

@(private)
failure_text :: proc(session: ^claude.Session) -> string {
	stderr := strings.trim_space(claude.stderr(session))
	if stderr == "" do return fmt.tprintf("Claude Code stopped (%v)", session.err)
	return fmt.tprintf("Claude Code stopped (%v): %s", session.err, stderr)
}

@(private)
push :: proc(reader: ^Reader, event: Event) {
	queued := Queued {
		gen = reader.gen,
		envelope = Envelope{thread = reader.thread_id, event = clone_event(event, heap())},
	}

	sync.lock(&state.mu)
	append(&state.queue, queued)
	sync.unlock(&state.mu)

	notify()
}

// Calls wake unless a call is already pending and not yet drained.
@(private)
notify :: proc() {
	if sync.atomic_exchange(&state.wake_pending, true) do return

	state.wake(state.user)
}

@(private)
probe_models :: proc(epoch: u64) {
	session, err := claude.open(
		{claude_path = config.claude_path(), cwd = config.env.home, start_timeout = 30 * time.Second},
		heap(),
	)
	if err != .None {
		sync.lock(&state.mu)
		current := epoch == state.epoch
		if current do state.models_state = .Failed
		sync.unlock(&state.mu)
		if current do notify()
		return
	}
	defer claude.close(session)

	cloned := clone_models(session.models)

	sync.lock(&state.mu)
	stored := epoch == state.epoch
	if stored {
		state.models = cloned
		state.models_state = .Ready
	}
	sync.unlock(&state.mu)

	if !stored {
		free_models(cloned)
		return
	}
	notify()
}

@(private)
clone_models :: proc(models: []claude.Model) -> []Model {
	cloned := make([]Model, len(models), heap())
	for model, i in models {
		cloned[i] = Model {
			value         = dup(model.value),
			display_name  = dup(model.display_name),
			description   = dup(model.description),
			effort_levels = clone_strings(model.effort_levels),
		}
	}
	return cloned
}

@(private)
free_models :: proc(models: []Model) {
	for model in models {
		delete(model.value, heap())
		delete(model.display_name, heap())
		delete(model.description, heap())
		for level in model.effort_levels do delete(level, heap())
		delete(model.effort_levels, heap())
	}
	delete(models, heap())
}

@(private)
clone_strings :: proc(items: []string) -> []string {
	cloned := make([]string, len(items), heap())
	for item, i in items do cloned[i] = dup(item)
	return cloned
}

@(private)
dup :: proc(text: string) -> string {
	return strings.clone(text, heap())
}
