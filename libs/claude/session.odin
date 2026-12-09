package claude

import "core:encoding/json"
import "core:fmt"
import "core:mem"
import "core:mem/virtual"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:time"

Error :: enum {
	None,
	// The claude binary isn't on PATH or at Options.claude_path.
	Claude_Not_Found,
	Start_Failed,
	// Claude Code exited or closed its output. `stderr` may say why.
	Process_Exited,
	Initialize_Failed,
	Write_Failed,
	Closed,
	Bad_Tool_Schema,
	// `ask` only: the turn finished with is_error set. The returned text says why.
	Turn_Failed,
	// Claude Code wrote a line that looks like JSON but doesn't parse.
	Bad_Output,
	// Nothing arrived within Options.start_timeout or Options.idle_timeout.
	Timed_Out,
	// `cancel` was called.
	Cancelled,
}

// A model Claude Code offers.
Model :: struct {
	// What Options.model and `set_model` take, e.g. "opus" or "default".
	value:          string,
	// The model `value` stands for, e.g. "claude-opus-5-5".
	resolved_model: string `json:"resolvedModel"`,
	display_name:   string `json:"displayName"`,
	description:    string,
	// What Options.effort can be with this model. Empty if it has no effort setting.
	effort_levels:  []string `json:"supportedEffortLevels"`,
}

// A running Claude Code process. Create it with `open` or `query`, free it with `close`.
Session :: struct {
	// Filled from the first message that carries one.
	session_id:     string,
	// The Claude Code version, e.g. "2.1.337". Filled from the first init message.
	cli_version:    string,
	// The models this account can use, filled by `open`. Valid until `close`.
	models:         []Model,
	// Why `next` stopped early. Check it after the loop. Any error here is final: `close` the session.
	err:            Error,
	cancelled:      bool,
	opts:           Options,
	process:        Process,
	allocator:      mem.Allocator,
	turn_arena:     virtual.Arena,
	turn_allocator: mem.Allocator,
	// Turns sent whose Result hasn't been read yet.
	pending_turns:  int,
	request_count:  int,
}

@(private)
CLOSE_GRACE :: 5 * time.Second

@(private)
DEFAULT_START_TIMEOUT :: 60 * time.Second

// Starts Claude Code and waits until it is ready. Nothing is sent yet: call `send`.
// `tools` and `hooks` are copied. Only `user_data` must stay valid until `close`.
open :: proc(opts: Options = {}, allocator := context.allocator) -> (^Session, Error) {
	tools_err := check_tools(opts.tools)
	if tools_err != nil do return nil, tools_err

	session := new(Session, allocator)
	session.opts = opts
	session.allocator = allocator

	if virtual.arena_init_growing(&session.turn_arena) != nil {
		free(session, allocator)
		return nil, .Start_Failed
	}
	session.turn_allocator = virtual.arena_allocator(&session.turn_arena)

	command := build_args(opts)
	env := build_env(opts)
	spawn_err := process_spawn(
		&session.process,
		command,
		opts.cwd,
		env,
		opts.debug_stderr,
		allocator,
	)
	if spawn_err != nil {
		virtual.arena_destroy(&session.turn_arena)
		free(session, allocator)
		return nil, spawn_err
	}

	session.opts.tools = clone_tools(opts.tools, allocator)
	session.opts.hooks = slice.clone(opts.hooks, allocator)

	init_err := initialize(session)
	if init_err != nil {
		close(session)
		return nil, init_err
	}

	return session, nil
}

// `open` plus `send`: starts Claude Code and sends the first prompt.
query :: proc(
	prompt: string,
	opts: Options = {},
	allocator := context.allocator,
) -> (
	^Session,
	Error,
) {
	session, open_err := open(opts, allocator)
	if open_err != nil do return nil, open_err

	send_err := send(session, prompt)
	if send_err != nil {
		close(session)
		return nil, send_err
	}

	return session, nil
}

// Sends a user message and starts a turn. Read its messages with `next`.
// Messages from earlier turns are freed.
send :: proc(session: ^Session, prompt: string) -> Error {
	if sync.atomic_load(&session.cancelled) do return .Cancelled
	if session.err != nil do return session.err

	if session.pending_turns == 0 {
		virtual.arena_free_all(&session.turn_arena)
	}

	line := Wire_User_Line {
		type       = "user",
		session_id = "default",
	}
	line.message.role = "user"
	line.message.content = prompt

	write_line(session, line) or_return
	session.pending_turns += 1

	return nil
}

// Yields the messages of the current turn, ending with its Result:
//
//	for msg in claude.next(session) { ... }
//	if session.err != nil { ... }
//
// Messages stay valid until the next `send` or `close`.
next :: proc(session: ^Session) -> (Message, bool) {
	context.allocator = session.turn_allocator

	if session.pending_turns == 0 || session.err != nil do return nil, false

	message, message_type, read_ok := read_message(session)
	if !read_ok do return nil, false
	if message_type == "result" do session.pending_turns -= 1

	return message, true
}

// Yields the next message whatever the turn count: use it with `say`. Messages stay valid
// until the next `receive` or `close`. Returns false when the session ends, and then
// `session.err` says why.
//
//	for {
//		message, ok := claude.receive(session)
//		if !ok do break
//	}
receive :: proc(session: ^Session) -> (Message, bool) {
	if session.err != nil do return nil, false

	virtual.arena_free_all(&session.turn_arena)
	context.allocator = session.turn_allocator

	message, _, read_ok := read_message(session)
	return message, read_ok
}

// Writes a user message without touching the turn count or the message arena. Claude Code
// folds it into the running turn at the next tool boundary, or starts a turn of its own.
// Safe from any thread, also while another thread is in `receive`.
say :: proc(session: ^Session, text: string) -> Error {
	if sync.atomic_load(&session.cancelled) do return .Cancelled

	line := Wire_User_Line {
		type       = "user",
		session_id = "default",
	}
	line.message.role = "user"
	line.message.content = text

	return write_line(session, line)
}

// The next message, answering control requests on the way. Returns its line type too.
@(private)
read_message :: proc(session: ^Session) -> (message: Message, message_type: string, ok: bool) {
	for {
		line, head, read_ok := read_line(session, session.opts.idle_timeout)
		if !read_ok do return nil, "", false

		switch head.type {
		case "control_request":
			handle_control_request(session, line)
			continue
		case "control_response", "control_cancel_request", "keep_alive":
			continue
		}

		message = decode(line, head.type)
		if session.session_id == "" && head.session_id != "" {
			session.session_id = strings.clone(head.session_id, session.allocator)
		}
		if session.cli_version == "" && head.claude_code_version != "" {
			session.cli_version = strings.clone(head.claude_code_version, session.allocator)
		}

		return message, head.type, true
	}
}

// Gives up on the session: `next`, wherever it is waiting, returns within about
// 0.1 seconds with err = .Cancelled. Then `close` it. Use it when Claude Code is stuck.
// Safe to call from another thread, but not after `close`.
cancel :: proc(session: ^Session) {
	sync.atomic_store(&session.cancelled, true)
}

// Stops the current turn. Keep calling `next`: the turn still ends with a Result.
// Safe to call from another thread.
interrupt :: proc(session: ^Session) -> Error {
	return send_control_request(session, Wire_Subtype{subtype = "interrupt"})
}

// Safe to call from another thread.
set_model :: proc(session: ^Session, model: string) -> Error {
	return send_control_request(session, Wire_Set_Model{subtype = "set_model", model = model})
}

// Safe to call from another thread.
set_permission_mode :: proc(session: ^Session, mode: Permission_Mode) -> Error {
	request := Wire_Set_Permission_Mode {
		subtype = "set_permission_mode",
		mode    = permission_mode_names[mode],
	}

	return send_control_request(session, request)
}

// The last part of what Claude Code wrote to stderr, for error reports.
stderr :: proc(session: ^Session, allocator := context.temp_allocator) -> string {
	sync.guard(&session.process.stderr_mu)
	return strings.clone(string(session.process.stderr_tail[:]), allocator)
}

// Stops Claude Code and frees the session. A turn still running is cut short.
close :: proc(session: ^Session) {
	if session == nil do return

	grace := CLOSE_GRACE
	if session.pending_turns > 0 || session.err != nil do grace = 0
	process_close(&session.process, grace)

	virtual.arena_destroy(&session.turn_arena)
	delete_tools(session.opts.tools, session.allocator)
	delete(session.opts.hooks, session.allocator)
	delete(session.session_id, session.allocator)
	delete(session.cli_version, session.allocator)
	delete_models(session.models, session.allocator)
	free(session, session.allocator)
}

// Runs one prompt to the end and returns the final answer.
// The text is allocated with `allocator`. On .Turn_Failed it holds the error.
ask :: proc(
	prompt: string,
	opts: Options = {},
	allocator := context.allocator,
) -> (
	string,
	Error,
) {
	session, query_err := query(prompt, opts)
	if query_err != nil do return "", query_err
	defer close(session)

	answer := ""
	failed := false
	for message in next(session) {
		result := message.(Result) or_continue
		answer = strings.clone(result.text, allocator)
		failed = result.is_error
	}

	if session.err != nil do return answer, session.err
	if failed do return answer, .Turn_Failed

	return answer, nil
}

// Reads the next JSON line into the turn arena, skipping lines that aren't JSON
// (some CLI builds print debug text to stdout). Sets session.err when it can't.
@(private)
read_line :: proc(
	session: ^Session,
	timeout: time.Duration,
) -> (
	line: string,
	head: Wire_Head,
	ok: bool,
) {
	for {
		if sync.atomic_load(&session.cancelled) {
			session.err = .Cancelled
			return "", {}, false
		}

		bytes, status := process_read_line(&session.process, timeout, &session.cancelled)
		switch status {
		case .Ok:
		case .Closed:
			session.err = .Process_Exited
			return "", {}, false
		case .Timed_Out:
			session.err = .Timed_Out
			return "", {}, false
		case .Cancelled:
			session.err = .Cancelled
			return "", {}, false
		}

		trimmed := strings.trim_space(string(bytes))
		if len(trimmed) == 0 || trimmed[0] != '{' do continue

		line = strings.clone(trimmed, session.turn_allocator)

		// Skipping it could drop a Result or a control request and hang the session.
		if json.unmarshal_string(line, &head, allocator = session.turn_allocator) != nil {
			session.err = .Bad_Output
			return "", {}, false
		}

		return line, head, true
	}
}

@(private)
send_control_request :: proc(session: ^Session, request: $Request) -> Error {
	request_number := sync.atomic_add(&session.request_count, 1) + 1

	line := Wire_Control_Request_Line(Request) {
		type       = "control_request",
		request_id = fmt.tprintf("req_%d", request_number),
		request    = request,
	}

	return write_line(session, line)
}

// Sends the initialize request (with hook registrations) and waits for its answer.
@(private)
initialize :: proc(session: ^Session) -> Error {
	context.allocator = session.turn_allocator

	request := Wire_Initialize {
		subtype = "initialize",
		hooks   = hooks_config(session.opts.hooks),
	}
	send_control_request(session, request) or_return

	timeout := session.opts.start_timeout
	if timeout == 0 do timeout = DEFAULT_START_TIMEOUT

	for {
		line, head, read_ok := read_line(session, timeout)
		if !read_ok do return session.err

		if head.type == "control_request" {
			handle_control_request(session, line)
			continue
		}
		if head.type != "control_response" do continue

		response: Wire_Control_Response_Line
		unmarshal_err := json.unmarshal_string(line, &response)
		if unmarshal_err != nil || response.response.subtype != "success" {
			return .Initialize_Failed
		}

		// Read apart, so a list of an unexpected shape only loses the list.
		listed: Wire_Models_Line
		if json.unmarshal_string(line, &listed) == nil {
			session.models = clone_models(listed.response.response.models, session.allocator)
		}

		return nil
	}
}

@(private)
clone_models :: proc(models: []Model, allocator: mem.Allocator) -> []Model {
	cloned := slice.clone(models, allocator)
	for &model in cloned {
		model.value = strings.clone(model.value, allocator)
		model.resolved_model = strings.clone(model.resolved_model, allocator)
		model.display_name = strings.clone(model.display_name, allocator)
		model.description = strings.clone(model.description, allocator)
		model.effort_levels = slice.clone(model.effort_levels, allocator)
		for &level in model.effort_levels do level = strings.clone(level, allocator)
	}
	return cloned
}

@(private)
delete_models :: proc(models: []Model, allocator: mem.Allocator) {
	for model in models {
		delete(model.value, allocator)
		delete(model.resolved_model, allocator)
		delete(model.display_name, allocator)
		delete(model.description, allocator)
		for level in model.effort_levels do delete(level, allocator)
		delete(model.effort_levels, allocator)
	}
	delete(models, allocator)
}
