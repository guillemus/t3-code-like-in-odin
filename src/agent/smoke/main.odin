// Drives the real claude with Haiku through a few turns: a steer during a Bash call, a late steer,
// an interrupt, an interrupt with a steer pending, and a resume. Costs a few Haiku turns.
// Usage: odin run src/agent/smoke -collection:... -- <scratch folder>
package main

import "app:agent"
import "app:config"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"

log: [dynamic]agent.Envelope
failures := 0

wake :: proc(user: rawptr) {}

check :: proc(ok: bool, what: string) {
	fmt.printfln("%s %s", ok ? "PASS" : "FAIL", what)
	if !ok do failures += 1
}

short :: proc(text: string) -> string {
	return text[:min(len(text), 160)]
}

print_event :: proc(event: agent.Event) {
	switch e in event {
	case agent.Turn_Started:
		fmt.println("  turn started")
	case agent.Text_Delta:
	case agent.Text:
		fmt.printfln("  text: %s", short(e.text))
	case agent.Tool_Started:
		fmt.printfln("  tool: %s %s", e.name, short(e.input))
	case agent.Tool_Done:
		fmt.printfln("  tool done (error %v): %s", e.is_error, short(e.text))
	case agent.User_Echo:
		fmt.printfln("  echo: %s", short(e.text))
	case agent.Turn_Done:
		fmt.printfln(
			"  done: is_error=%v interrupted=%v session=%s text=%s",
			e.is_error,
			e.interrupted,
			e.session_id,
			short(e.text),
		)
	case agent.Idle:
		fmt.println("  idle")
	case agent.Failed:
		fmt.printfln("  failed: %s", short(e.message))
	}
}

// Drains events into `log` until one at or after `from` matches `want`. Returns its index, or -1 on timeout.
wait_for :: proc(from: int, want: proc(_: agent.Event) -> bool) -> int {
	start := time.tick_now()
	for {
		for envelope in agent.drain() {
			append(&log, envelope)
			print_event(envelope.event)
		}
		for i in from ..< len(log) do if want(log[i].event) do return i

		if time.tick_since(start) > 240 * time.Second do return -1
		time.sleep(10 * time.Millisecond)
	}
}

is_tool :: proc(event: agent.Event) -> bool {
	_, ok := event.(agent.Tool_Started)
	return ok
}

is_done :: proc(event: agent.Event) -> bool {
	_, ok := event.(agent.Turn_Done)
	return ok
}

is_idle :: proc(event: agent.Event) -> bool {
	_, ok := event.(agent.Idle)
	return ok
}

done_at :: proc(index: int) -> agent.Turn_Done {
	done, _ := log[index].event.(agent.Turn_Done)
	return done
}

main :: proc() {
	if len(os.args) < 2 {
		fmt.eprintln("usage: smoke <scratch folder>")
		os.exit(2)
	}
	scratch := os.args[1]
	start := agent.Start {
		cwd   = scratch,
		model = "haiku",
	}

	config.init()
	agent.init(wake, nil)
	defer agent.shutdown()

	models_start := time.tick_now()
	for {
		list, ready := agent.models()
		if ready == .Ready {
			check(len(list) > 0, fmt.tprintf("models probe lists %d models", len(list)))
			break
		}
		if time.tick_since(models_start) > 60 * time.Second {
			check(false, "models probe ready")
			break
		}
		time.sleep(50 * time.Millisecond)
	}

	// Steer during a Bash call: one result answers both messages.
	err := agent.start_turn(
		1,
		"Use the Bash tool to run `sleep 6`, then use Write to create ok.txt in this folder with the content hi, then reply with exactly: first done.",
		start,
	)
	check(err == .None, "start_turn opens a session")
	tool := wait_for(0, is_tool)
	check(tool >= 0, "Bash tool started")
	check(agent.steer(1, "Also, after that, reply with exactly: steered.") == .None, "steer during Bash")
	first := wait_for(tool + 1, is_done)
	check(first >= 0, "turn finished")
	if first >= 0 {
		text := done_at(first).text
		check(
			strings.contains(text, "steered") && strings.contains(text, "first done"),
			"steer folded into one result",
		)
	}
	check(
		os.exists(strings.concatenate({scratch, "/ok.txt"}, context.temp_allocator)),
		"Write ran without asking (bypass)",
	)
	session_id := done_at(first).session_id
	check(session_id != "", "result carries the session id")
	idle := wait_for(first + 1, is_idle)
	check(idle >= 0, "idle after the turn")
	check(!agent.is_running(1), "not running after idle")

	// Late steer: no tool call, so no boundary to fold into: it becomes a turn of its own.
	check(agent.start_turn(1, "Reply with exactly: plain.", start) == .None, "start plain turn")
	check(agent.steer(1, "Reply with exactly: late.") == .None, "steer right after start")
	late_first := wait_for(idle + 1, is_done)
	late_second := wait_for(late_first + 1, is_done)
	check(late_first >= 0 && late_second >= 0, "late steer answered in its own turn")
	if late_second >= 0 {
		check(strings.contains(done_at(late_second).text, "late"), "second result answers the late steer")
	}
	late_idle := wait_for(late_second + 1, is_idle)
	check(late_idle >= 0, "idle after late steer")

	// Interrupt during a long Bash call.
	check(
		agent.start_turn(
			1,
			"Use the Bash tool to run `timeout 60 tail -f /dev/null`, then reply with exactly: never.",
			start,
		) ==
		.None,
		"start interrupt turn",
	)
	interrupt_tool := wait_for(late_idle + 1, is_tool)
	time.sleep(2 * time.Second)
	agent.interrupt(1)
	interrupted := wait_for(interrupt_tool + 1, is_done)
	check(interrupted >= 0, "interrupted turn ends with a result")
	if interrupted >= 0 {
		check(done_at(interrupted).interrupted && done_at(interrupted).is_error, "result is marked interrupted")
	}
	interrupt_idle := wait_for(interrupted + 1, is_idle)
	check(interrupt_idle >= 0, "idle after interrupt")

	// Interrupt with a steer still pending: where does the steer end up?
	check(
		agent.start_turn(
			1,
			"Use the Bash tool to run `timeout 60 tail -f /dev/null`, then reply with exactly: never.",
			start,
		) ==
		.None,
		"start turn for interrupt with steer",
	)
	pending_tool := wait_for(interrupt_idle + 1, is_tool)
	time.sleep(2 * time.Second)
	check(agent.steer(1, "Reply with exactly: after interrupt.") == .None, "steer before interrupt")
	agent.interrupt(1)
	pending_first := wait_for(pending_tool + 1, is_done)
	pending_second := wait_for(pending_first + 1, is_done)
	check(pending_first >= 0 && done_at(pending_first).interrupted, "first result is the interrupted turn")
	check(
		pending_second >= 0 && strings.contains(done_at(pending_second).text, "after"),
		"steer answered after the interrupt",
	)
	pending_idle := wait_for(pending_second + 1, is_idle)
	check(pending_idle >= 0, "idle after the steer's turn")

	// Resume: close the session, then resume it by id.
	agent.reap(0)
	check(!agent.is_running(1), "reap closes the idle session")
	resume := start
	resume.session_id = session_id
	check(
		agent.start_turn(1, "What word did you write into ok.txt? Reply with only that word.", resume) == .None,
		"resume opens the session",
	)
	resumed := wait_for(pending_idle + 1, is_done)
	check(resumed >= 0, "resumed turn finishes")
	if resumed >= 0 {
		check(done_at(resumed).session_id == session_id, "resumed under the same session id")
		check(strings.contains(done_at(resumed).text, "hi"), "resumed session remembers the file content")
	}
	check(wait_for(resumed + 1, is_idle) >= 0, "idle after resume")

	fmt.printfln("%d failed", failures)
	if failures > 0 do os.exit(1)
}
