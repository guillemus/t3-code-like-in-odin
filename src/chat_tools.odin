package t3

import "app:db"
import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "libs:dui"

RESULT_LINES :: 6
RESULT_BYTES :: 600

Tool_Kind :: enum u8 {
	Command,
	Edit,
	Read,
	Other,
}

tool_kind :: proc(name: string) -> Tool_Kind {
	switch name {
	case "Bash":
		return .Command
	case "Edit", "Write", "MultiEdit", "NotebookEdit":
		return .Edit
	case "Read", "Grep", "Glob", "LS":
		return .Read
	}
	return .Other
}

tool_glyph :: proc(kind: Tool_Kind) -> Glyph {
	switch kind {
	case .Command:
		return .Terminal
	case .Edit:
		return .Pencil
	case .Read:
		return .File
	case .Other:
	}
	return .Gear
}

tool_summary :: proc(group: []db.Item) -> string {
	counts: [Tool_Kind]int
	for item in group {
		counts[tool_kind(item.tool_name)] += 1
	}
	parts := make([dynamic]string, 0, 4, context.temp_allocator)
	if counts[.Command] > 0 do append(&parts, plural(counts[.Command], "command"))
	if counts[.Edit] > 0 do append(&parts, plural(counts[.Edit], "edit"))
	if counts[.Read] > 0 do append(&parts, plural(counts[.Read], "read"))
	if counts[.Other] > 0 do append(&parts, plural(counts[.Other], "tool call"))
	return strings.join(parts[:], ", ", context.temp_allocator)
}

Tool_Input :: struct {
	command, description, file_path, pattern, path, url: string,
}

// One line on what a tool call was about, from its input JSON.
tool_detail :: proc(item: db.Item) -> string {
	input: Tool_Input
	if json.unmarshal_string(item.body, &input, allocator = context.temp_allocator) != nil do return ""
	detail := input.command
	if detail == "" do detail = input.file_path
	if detail == "" do detail = input.pattern
	if detail == "" do detail = input.url
	if detail == "" do detail = input.description
	if detail == "" do detail = input.path
	if i := strings.index_byte(detail, '\n'); i >= 0 do detail = detail[:i]
	return detail
}

// The start of a result, cut at a few lines or bytes on a character boundary.
result_preview :: proc(text: string) -> string {
	end := min(len(text), RESULT_BYTES)
	lines := 0
	for k in 0 ..< end {
		if text[k] != '\n' do continue
		lines += 1
		if lines == RESULT_LINES {
			end = k
			break
		}
	}
	if end == len(text) do return text
	cut := end
	for cut > 0 && (text[cut] & 0xC0) == 0x80 do cut -= 1
	return strings.concatenate({strings.trim_right_space(text[:cut]), "\n…"}, context.temp_allocator)
}

// Toggles one of the open sets of the timeline, allocating the map on first use.
chat_toggle :: proc(open: ^map[i64]bool, id: i64) {
	if open^ == nil do open^ = make(map[i64]bool)
	open^[id] = !open^[id]
}

// A run of tool calls in one turn: one row with the time and a summary, expanding to one row per call.
draw_tools :: proc(ui: ^dui.UI, s: ^State, group: []db.Item, secs: i64, running: bool, started: f64) {
	first := group[0].id
	dui.scope(ui, dui.Id(first))

	clicked := false
	if dui.row(
		ui,
		{
			width = dui.grow(),
			height = dui.fixed(28),
			align = .Center,
			gap = 8,
			padding = {4, 0, 8, 0},
			radius = 6,
			clickable = true,
			focusable = true,
			cursor = .Pointer,
			role = .Button,
			label = "Tool calls",
			hover = {fill = C_HOVER},
		},
	) {
		hit := dui.here(ui)
		open := s.chat.groups[first]
		if running {
			dui.wake(ui, ui.time + 1)
			glyph(ui, .Spinner, 12, C_ACCENT)
			dui.text(
				ui,
				fmt.tprintf("Working for %s", fmt_dur(ui.time - started)),
				{size = 13, color = C_TEXT_DIM, nowrap = true},
			)
		} else {
			dui.icon(ui, open ? .Chevron_Down : .Chevron_Right, 12, hit.hovered ? C_TEXT_DIM : C_MUTED)
			dui.text(
				ui,
				fmt.tprintf("Worked for %s", fmt_dur(f64(max(secs, 0)))),
				{size = 13, color = hit.hovered ? C_TEXT : C_TEXT_DIM, nowrap = true},
			)
		}
		dui.text(ui, "·", {size = 13, color = C_FAINT})
		dui.text(
			ui,
			tool_summary(group),
			{size = 13, color = C_MUTED, nowrap = true, ellipsis = true, width = dui.grow()},
		)
		clicked = hit.clicked
	}
	if clicked {
		chat_toggle(&s.chat.groups, first)
		ui.dirty = true
	}
	if !s.chat.groups[first] do return

	if dui.column(
		ui,
		{
			width = dui.grow(),
			padding = {14, 5, 14, 5},
			radius = 10,
			fill = C_SIDEBAR,
			border = C_BORDER,
			border_width = 1,
		},
	) {
		for item in group do draw_tool_row(ui, s, item)
	}
}

// One call of an expanded group. Clicking it shows the start of its result.
draw_tool_row :: proc(ui: ^dui.UI, s: ^State, item: db.Item) {
	dui.scope(ui, dui.Id(item.id))
	color := item.failed ? C_RED : C_MUTED
	clicked := false
	if dui.row(
		ui,
		{width = dui.grow(), height = dui.fixed(28), align = .Center, gap = 10, clickable = true, cursor = .Pointer},
	) {
		hit := dui.here(ui)
		glyph(ui, tool_glyph(tool_kind(item.tool_name)), 12, color)
		dui.text(ui, item.tool_name, {size = 13, color = item.failed ? C_RED : C_TEXT_DIM, nowrap = true})
		dui.text(
			ui,
			tool_detail(item),
			{size = 12, mono = true, color = C_MUTED, nowrap = true, ellipsis = true, width = dui.grow()},
		)
		clicked = hit.clicked
	}
	if clicked {
		chat_toggle(&s.chat.tools, item.id)
		ui.dirty = true
	}
	if !s.chat.tools[item.id] || item.result == "" do return

	if dui.column(ui, {width = dui.grow(), padding = {24, 2, 0, 8}}) {
		dui.text(
			ui,
			result_preview(item.result),
			{size = 12, mono = true, line_height = 17, color = item.failed ? C_RED : C_MUTED, selectable = true},
		)
	}
}
