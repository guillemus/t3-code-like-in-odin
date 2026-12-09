package agent

import "core:mem"
import "core:strings"
import "libs:claude"

// Subagent messages (parent_tool_use_id set) stay out of the timeline.
@(private)
translate :: proc(reader: ^Reader, message: claude.Message) {
	#partial switch m in message {
	case claude.System:
		switch m.subtype {
		case "init":
			push(reader, Turn_Started{})
		case "session_state_changed":
			if m.state == "idle" do push(reader, Idle{})
		}

	case claude.User:
		if m.parent_tool_use_id != "" do return
		if m.is_replay do push(reader, User_Echo{text = claude.text(message)})
		for block in m.content {
			result := block.(claude.Tool_Result) or_continue
			push(reader, Tool_Done{id = result.tool_use_id, text = result.text, is_error = result.is_error})
		}

	case claude.Assistant:
		if m.parent_tool_use_id != "" do return
		for block in m.content {
			#partial switch b in block {
			case claude.Text:
				push(reader, Text{text = b.text})
			case claude.Tool_Use:
				push(reader, Tool_Started{id = b.id, name = b.name, input = b.input})
			case claude.Thinking, claude.Other_Block:
			}
		}

	case claude.Stream_Event:
		if m.parent_tool_use_id == "" && m.text != "" do push(reader, Text_Delta{text = m.text})

	case claude.Result:
		// Claude Code reports an interrupted turn as an error with no text, and nothing else
		// says so: probed with claude 2.1.340.
		interrupted := m.is_error && m.subtype == "error_during_execution" && m.text == ""
		push(
			reader,
			Turn_Done {
				session_id = m.session_id,
				is_error = m.is_error,
				text = m.text,
				interrupted = interrupted,
				duration_ms = m.duration_ms,
			},
		)
	}
}

// Pointers to the string fields of an event, so they can be copied or freed as a group.
@(private)
string_fields :: proc(event: ^Event) -> [dynamic]^string {
	fields := make([dynamic]^string, context.temp_allocator)
	switch &e in event^ {
	case Turn_Started, Idle:
	case Text_Delta:
		append(&fields, &e.text)
	case Text:
		append(&fields, &e.text)
	case Tool_Started:
		append(&fields, &e.id, &e.name, &e.input)
	case Tool_Done:
		append(&fields, &e.id, &e.text)
	case User_Echo:
		append(&fields, &e.text)
	case Turn_Done:
		append(&fields, &e.session_id, &e.text)
	case Failed:
		append(&fields, &e.message)
	}
	return fields
}

@(private)
clone_event :: proc(event: Event, allocator: mem.Allocator) -> Event {
	cloned := event
	for field in string_fields(&cloned) do field^ = strings.clone(field^, allocator)
	return cloned
}

@(private)
delete_event :: proc(event: Event, allocator: mem.Allocator) {
	owned := event
	for field in string_fields(&owned) do delete(field^, allocator)
}
