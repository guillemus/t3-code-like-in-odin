package agent

import "app:config"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:testing"
import "core:time"

@(private = "file")
FAKE_CLAUDE :: #directory + "testdata/fake_claude.nu"

@(private = "file")
TIMEOUT :: 20 * time.Second

@(private = "file")
noop_wake :: proc(user: rawptr) {}

@(private = "file")
start_fake :: proc() {
	config.env.claude = FAKE_CLAUDE
	config.env.home = #directory
	os.set_env("FAKE_MODE", "live")
	init(noop_wake, nil)
}

@(private = "file")
fake_start :: proc(model := "haiku", effort := "") -> Start {
	return Start{cwd = #directory, model = model, effort = effort}
}

@(private = "file")
describe :: proc(event: Event) -> string {
	switch e in event {
	case Turn_Started:
		return "turn_started"
	case Text_Delta:
		return fmt.tprintf("delta:%s", e.text)
	case Text:
		return fmt.tprintf("text:%s", e.text)
	case Tool_Started:
		return fmt.tprintf("tool:%s", e.name)
	case Tool_Done:
		return "tool_done"
	case User_Echo:
		return fmt.tprintf("echo:%s", e.text)
	case Turn_Done:
		return fmt.tprintf("done:err=%v:interrupted=%v:%s", e.is_error, e.interrupted, e.text)
	case Idle:
		return "idle"
	case Failed:
		return "failed"
	}
	return ""
}

// Drains the thread's events until `done` says so, or until the timeout. Returns them in order.
@(private = "file")
collect :: proc(thread_id: i64, done: proc(seen: []string) -> bool) -> []string {
	seen := make([dynamic]string, context.temp_allocator)
	start := time.tick_now()
	for {
		for envelope in drain() {
			if envelope.thread == thread_id do append(&seen, describe(envelope.event))
		}
		if done(seen[:]) || time.tick_since(start) > TIMEOUT do return seen[:]

		time.sleep(5 * time.Millisecond)
	}
}

@(private = "file")
over :: proc(seen: []string) -> bool {
	if len(seen) == 0 do return false
	last := seen[len(seen) - 1]
	return last == "idle" || last == "failed"
}

@(private = "file")
two_turns_over :: proc(seen: []string) -> bool {
	turns := 0
	for entry in seen do if len(entry) > 5 && entry[:5] == "done:" do turns += 1
	return turns == 2 && over(seen)
}

@(private = "file")
tool_started :: proc(seen: []string) -> bool {
	return slice.contains(seen, "tool:Bash")
}

@(test)
test_models_load_in_background :: proc(t: ^testing.T) {
	start_fake()
	defer shutdown()

	start := time.tick_now()
	list: []Model
	ready: Models_State
	for {
		list, ready = models()
		if ready != .Loading || time.tick_since(start) > TIMEOUT do break
		time.sleep(5 * time.Millisecond)
	}

	if !testing.expect_value(t, ready, Models_State.Ready) do return
	if !testing.expect_value(t, len(list), 2) do return
	testing.expect_value(t, list[0].value, "opus")
	testing.expect_value(t, list[0].display_name, "Opus")
	testing.expect(t, slice.equal(list[0].effort_levels, []string{"low", "max"}))
}

@(test)
test_turn_timeline :: proc(t: ^testing.T) {
	start_fake()
	defer shutdown()

	err := start_turn(1, "tool:300 first", fake_start())
	testing.expect_value(t, err, Error.None)
	testing.expect(t, is_running(1))

	seen := collect(1, over)
	testing.expect(
		t,
		slice.equal(
			seen,
			[]string {
				"turn_started",
				"echo:tool:300 first",
				"tool:Bash",
				"tool_done",
				"delta:answer: tool:300 first",
				"text:answer: tool:300 first",
				"done:err=false:interrupted=false:answer: tool:300 first",
				"idle",
			},
		),
	)
	testing.expect(t, !is_running(1))
}

@(test)
test_steer_is_folded_into_turn :: proc(t: ^testing.T) {
	start_fake()
	defer shutdown()

	testing.expect_value(t, start_turn(1, "tool:500 first", fake_start()), Error.None)
	testing.expect_value(t, steer(1, "steer"), Error.None)

	seen := collect(1, over)
	testing.expect(t, slice.contains(seen, "echo:steer"))
	testing.expect(t, slice.contains(seen, "done:err=false:interrupted=false:answer: tool:500 first + steer"))
	testing.expect_value(t, seen[len(seen) - 1], "idle")

	dones := 0
	for entry in seen do if len(entry) > 5 && entry[:5] == "done:" do dones += 1
	testing.expect_value(t, dones, 1)
}

@(test)
test_late_steer_starts_its_own_turn :: proc(t: ^testing.T) {
	start_fake()
	defer shutdown()

	testing.expect_value(t, start_turn(1, "first", fake_start()), Error.None)
	testing.expect_value(t, steer(1, "second"), Error.None)

	seen := collect(1, two_turns_over)
	testing.expect(t, slice.contains(seen, "echo:second"))
	testing.expect(t, slice.contains(seen, "done:err=false:interrupted=false:answer: second"))
	testing.expect_value(t, seen[len(seen) - 1], "idle")
}

@(test)
test_interrupt_ends_turn_interrupted :: proc(t: ^testing.T) {
	start_fake()
	defer shutdown()

	testing.expect_value(t, start_turn(1, "tool:5000 first", fake_start()), Error.None)
	_ = collect(1, tool_started)
	interrupt(1)

	seen := collect(1, over)
	testing.expect(t, slice.equal(seen, []string{"tool_done", "done:err=true:interrupted=true:", "idle"}))
	testing.expect(t, !is_running(1))
}

@(test)
test_interrupt_with_steer_pending :: proc(t: ^testing.T) {
	start_fake()
	defer shutdown()

	testing.expect_value(t, start_turn(1, "tool:5000 first", fake_start()), Error.None)
	_ = collect(1, tool_started)
	testing.expect_value(t, steer(1, "steer"), Error.None)
	interrupt(1)

	seen := collect(1, two_turns_over)
	testing.expect(
		t,
		slice.equal(
			seen,
			[]string {
				"tool_done",
				"done:err=true:interrupted=true:",
				"turn_started",
				"echo:steer",
				"delta:answer: steer",
				"text:answer: steer",
				"done:err=false:interrupted=false:answer: steer",
				"idle",
			},
		),
	)
}

@(test)
test_crash_fails_and_next_turn_reopens :: proc(t: ^testing.T) {
	start_fake()
	defer shutdown()

	testing.expect_value(t, start_turn(1, "crash", fake_start()), Error.None)
	seen := collect(1, over)
	testing.expect_value(t, seen[len(seen) - 1], "failed")
	testing.expect(t, !is_running(1))

	testing.expect_value(t, start_turn(1, "again", fake_start()), Error.None)
	seen = collect(1, over)
	testing.expect(t, slice.contains(seen, "done:err=false:interrupted=false:answer: again"))
}

@(test)
test_setting_change_reopens_session :: proc(t: ^testing.T) {
	start_fake()
	defer shutdown()

	testing.expect_value(t, start_turn(1, "one", fake_start(effort = "low")), Error.None)
	_ = collect(1, over)
	first_gen := state.workers[1].gen

	testing.expect_value(t, start_turn(1, "two", fake_start(model = "opus", effort = "low")), Error.None)
	_ = collect(1, over)
	testing.expect_value(t, state.workers[1].gen, first_gen)

	testing.expect_value(t, start_turn(1, "three", fake_start(effort = "max")), Error.None)
	_ = collect(1, over)
	testing.expect(t, state.workers[1].gen != first_gen)
}

@(test)
test_reap_closes_idle_sessions :: proc(t: ^testing.T) {
	start_fake()
	defer shutdown()

	testing.expect_value(t, start_turn(1, "one", fake_start()), Error.None)
	_ = collect(1, over)

	reap(time.Hour)
	testing.expect(t, state.workers[1] != nil)

	reap(0)
	testing.expect(t, state.workers[1] == nil)
	testing.expect_value(t, steer(1, "late"), Error.Closed)
}

@(test)
test_shutdown_is_quick :: proc(t: ^testing.T) {
	start_fake()

	testing.expect_value(t, start_turn(1, "tool:5000 first", fake_start()), Error.None)
	_ = collect(1, tool_started)

	start := time.tick_now()
	shutdown()
	testing.expect(t, time.tick_since(start) < 2 * time.Second)
	testing.expect(t, state.workers[1] == nil)
}
