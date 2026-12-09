package t3

import "app:agent"
import "app:db"
import "core:strings"
import "libs:dui"

// Applies what Claude Code said since the last frame: finished blocks go to the database,
// streamed text stays in Live.text.
apply_agent_events :: proc(ui: ^dui.UI, s: ^State) {
	for envelope in agent.drain() {
		id := envelope.thread
		live := live_ensure(s, id)
		switch e in envelope.event {
		case agent.Turn_Started:
			// A message steered in after a stop starts a turn of its own: it decides the outcome.
			live.failed = false
			live.interrupted = false
		case agent.Text_Delta:
			strings.write_string(&live.text, e.text)
			ui.dirty = true

		case agent.Text:
			strings.builder_reset(&live.text)
			if strings.trim_space(e.text) != "" {
				_, err := db.item_add(id, live.turn, .Assistant, e.text)
				db_ok(err, "item_add")
			}
			changed(ui, s, id)

		case agent.Tool_Started:
			strings.builder_reset(&live.text)
			_, err := db.item_add(id, live.turn, .Tool, e.input, tool_name = e.name, tool_use_id = e.id)
			db_ok(err, "item_add")
			changed(ui, s, id)

		case agent.Tool_Done:
			db_ok(db.item_set_result(id, e.id, e.text, e.is_error), "item_set_result")
			changed(ui, s, id)

		case agent.User_Echo:
			if len(live.outgoing) == 0 do break
			shown := live.outgoing[0]
			ordered_remove(&live.outgoing, 0)
			if shown do break
			flush_streamed(live, id)
			turn, err := db.item_turn_next(id)
			if !db_ok(err, "item_turn_next") do break
			_, err = db.item_add(id, turn, .User, e.text)
			db_ok(err, "item_add")
			live.turn = turn
			changed(ui, s, id)

		case agent.Turn_Done:
			if e.session_id != "" do db_ok(db.thread_set_session(id, e.session_id), "thread_set_session")
			flush_streamed(live, id)
			if e.interrupted {
				live.interrupted = true
				_, err := db.item_add(id, live.turn, .Stopped, "")
				db_ok(err, "item_add")
			} else if e.is_error {
				live.failed = true
				text := e.text != "" ? e.text : "Claude Code reported an error"
				_, err := db.item_add(id, live.turn, .Error, text)
				db_ok(err, "item_add")
			}
			changed(ui, s, id)

		case agent.Idle:
			turn_finished(ui, s, id, live)

		case agent.Failed:
			flush_streamed(live, id)
			live.failed = true
			_, err := db.item_add(id, live.turn, .Error, e.message)
			db_ok(err, "item_add")
			turn_finished(ui, s, id, live)
		}
	}
}

// Text streamed without its finished block, as when a turn is stopped, is kept as it is.
@(private = "file")
flush_streamed :: proc(live: ^Live, id: i64) {
	text := strings.to_string(live.text)
	if strings.trim_space(text) != "" {
		_, err := db.item_add(id, live.turn, .Assistant, text)
		db_ok(err, "item_add")
	}
	strings.builder_reset(&live.text)
}

@(private = "file")
turn_finished :: proc(ui: ^dui.UI, s: ^State, id: i64, live: ^Live) {
	clear(&live.outgoing)
	live.stopping = false

	status := "done"
	if live.failed {
		status = "failed"
	} else if live.interrupted || id == s.selected {
		status = ""
	}
	db_ok(db.thread_set_status(id, status), "thread_set_status")
	db_ok(db.thread_touch(id), "thread_touch")
	if live.failed do db_ok(db.thread_snooze(id, nil), "thread_snooze")
	changed(ui, s, id)

	if live.failed || live.interrupted do return
	queued, err := db.items_queued(id, context.temp_allocator)
	if !db_ok(err, "items_queued") || len(queued) == 0 do return
	t, ok := thread_load(id)
	if !ok do return
	db_ok(db.item_delete(queued[0].id), "item_delete")
	turn_start(ui, s, t, queued[0].body)
}
