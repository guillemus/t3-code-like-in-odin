package t3

import "app:agent"
import "app:db"
import "core:fmt"
import "core:strings"
import "libs:dui"

BODY :: 14
BODY_LH :: 22

// Within EARLIER_NEAR px of the top older turns are asked for, once; past EARLIER_FAR px that is re-armed.
EARLIER_NEAR :: 200
EARLIER_FAR :: 400
// Frames to wait for the older turns to lay out before giving up on keeping the view in place.
EARLIER_WAIT :: 4

Chat_State :: struct {
	// Follow new output at the bottom.
	stick:         bool,
	// The thread the fields below belong to.
	thread:        i64,
	scroll_id:     dui.Id,
	earlier_asked: bool,
	// Content height when older turns were asked for, and frames left to see them arrive.
	earlier_from:  f32,
	earlier_wait:  int,
	// Open tool groups and tool calls, by the id of their first item.
	groups:        map[i64]bool,
	tools:         map[i64]bool,
}

fmt_dur :: proc(d: f64) -> string {
	secs := int(max(d, 0))
	if secs < 60 {
		return fmt.tprintf("%ds", secs)
	}
	return fmt.tprintf("%dm %ds", secs / 60, secs % 60)
}

draw_item :: proc(ui: ^dui.UI, item: db.Item) {
	dui.scope(ui, dui.Id(item.id))
	switch item.kind {
	case .User:
		if dui.row(ui, {width = dui.grow(), justify = .End}) {
			if dui.box(
				ui,
				{
					width = dui.fit(max = COL_MAX * 0.78),
					padding = {16, 10, 16, 10},
					radius = 16,
					fill = C_HOVER,
					border = C_BORDER,
					border_width = 1,
				},
			) {
				dui.text(ui, item.body, {size = BODY, line_height = BODY_LH})
			}
		}
	case .Assistant:
		if dui.column(ui, {width = dui.grow(), gap = 10}) {
			markdown(ui, item.body)
		}
	case .Error:
		if dui.row(ui, {width = dui.grow(), gap = 8}) {
			glyph(ui, .Alert, 14, C_RED)
			dui.text(ui, item.body, {size = 13, color = C_RED, line_height = 20, width = dui.grow()})
		}
	case .Stopped:
		if dui.row(ui, {width = dui.grow(), align = .Center, gap = 12}) {
			dui.leaf(ui, {width = dui.grow(), height = dui.fixed(1), fill = C_BORDER})
			dui.text(ui, "You stopped", {size = 12, color = C_FAINT, nowrap = true})
			dui.leaf(ui, {width = dui.grow(), height = dui.fixed(1), fill = C_BORDER})
		}
	case .Tool, .Queued:
	}
}

draw_live :: proc(ui: ^dui.UI, text: string) {
	dui.scope(ui, "live")
	if dui.column(ui, {width = dui.grow(), gap = 10}) {
		markdown(ui, text)
	}
}

// What the bottom of the conversation says while a turn runs and nothing is streaming yet.
draw_working :: proc(ui: ^dui.UI, live: ^Live) {
	if dui.row(ui, {height = dui.fixed(28), align = .Center, gap = 8, padding = {4, 0, 0, 0}}) {
		glyph(ui, .Spinner, 12, C_ACCENT)
		label := "Working…"
		if live != nil {
			label = live.stopping ? "Stopping…" : fmt.tprintf("Working… %s", fmt_dur(ui.time - live.started))
		}
		dui.text(ui, label, {size = 13, color = C_MUTED, nowrap = true})
	}
	dui.wake(ui, ui.time + 1)
}

draw_items :: proc(ui: ^dui.UI, s: ^State, running: bool) {
	items := s.timeline.items
	for i := 0; i < len(items); {
		if items[i].kind != .Tool {
			draw_item(ui, items[i])
			i += 1
			continue
		}
		j := i
		for j < len(items) && items[j].kind == .Tool do j += 1
		from := i > 0 ? items[i - 1].created_at : items[i].created_at
		to := j < len(items) ? items[j].created_at : items[j - 1].created_at
		live := live_get(s, s.selected)
		started := live != nil ? live.started : ui.time
		draw_tools(ui, s, items[i:j], to - from, running && j == len(items), started)
		i = j
	}
}

// Asks for older turns once when the view nears the top, and keeps the view on the same content when they arrive.
earlier_update :: proc(ui: ^dui.UI, s: ^State) {
	chat := &s.chat
	if chat.scroll_id == 0 do return
	st := dui.scroll_state(ui, chat.scroll_id)
	if st == nil do return

	if chat.earlier_wait > 0 {
		if st.content.y != chat.earlier_from {
			st.offset.y += st.content.y - chat.earlier_from
			chat.earlier_wait = 0
		} else {
			chat.earlier_wait -= 1
			if chat.earlier_wait > 0 do ui.dirty = true
		}
	}
	if st.offset.y > EARLIER_FAR do chat.earlier_asked = false
	if !chat.earlier_asked && st.offset.y < EARLIER_NEAR && s.timeline.more {
		chat.earlier_asked = true
		chat.earlier_from = st.content.y
		chat.earlier_wait = EARLIER_WAIT
		timeline_load_earlier(s)
		ui.dirty = true
	}
}

draw_timeline :: proc(ui: ^dui.UI, s: ^State) {
	chat := &s.chat
	if chat.thread != s.selected {
		chat.thread = s.selected
		chat.scroll_id = 0
		chat.earlier_asked = false
		chat.earlier_wait = 0
		chat.stick = true
	}
	if s.selected == 0 {
		draw_new_thread(ui, s)
		return
	}

	live := live_get(s, s.selected)
	running := agent.is_running(s.selected)
	earlier_update(ui, s)
	if dui.scroll(
		ui,
		{
			key = u64(s.selected),
			width = dui.grow(),
			height = dui.grow(),
			align = .Center,
			padding = {side_pad(s), 28, side_pad(s), 16},
		},
		keys = .Page,
	) {
		chat.scroll_id = dui.current_id(ui)
		if dui.column(ui, {width = dui.grow(max = COL_MAX), gap = 16, select_text = true}) {
			draw_items(ui, s, running)
			if live != nil && strings.builder_len(live.text) > 0 {
				draw_live(ui, strings.to_string(live.text))
			}
			last_is_tool := len(s.timeline.items) > 0 && s.timeline.items[len(s.timeline.items) - 1].kind == .Tool
			streaming := live != nil && strings.builder_len(live.text) > 0
			if running && !streaming && !last_is_tool {
				draw_working(ui, live)
			}
		}
		end := dui.leaf(ui, {width = dui.fixed(1), height = dui.fixed(1)})

		if st := dui.scroll_state(ui, chat.scroll_id); st != nil {
			max_y := st.content.y - st.view.y
			if st.pending.y < 0 || st.drag do chat.stick = false
			if st.offset.y >= max_y - 2 && st.pending.y >= 0 do chat.stick = true
		}
		if chat.stick do ui.reveal = end.id
	}
}

// The view of a new thread: asks for what to build in the project, or for a project first.
draw_new_thread :: proc(ui: ^dui.UI, s: ^State) {
	project := current_project(s)
	if dui.column(ui, {width = dui.grow(), height = dui.grow(), align = .Center, justify = .Center, gap = 12}) {
		if project == nil {
			dui.text(ui, "Add a project to start a thread", {size = 22})
			dui.text(ui, "Use the + in the sidebar to pick a folder.", {size = 13, color = C_MUTED})
		} else {
			dui.text(ui, fmt.tprintf("What should we build in %s?", project.name), {size = 22})
			dui.text(ui, "Describe a task below.", {size = 13, color = C_MUTED})
		}
	}
}

draw_header :: proc(ui: ^dui.UI, s: ^State) {
	title := "New thread"
	t := find_thread(s, s.selected)
	project: ^db.Project
	if t != nil {
		title = t.title
		project = find_project(s, t.project)
	} else {
		project = current_project(s)
	}
	running := agent.is_running(s.selected)

	if dui.row(
		ui,
		{
			width = dui.grow(),
			height = dui.fixed(HEADER_H),
			align = .Center,
			gap = 10,
			padding = {s.narrow ? 10 : 18, 0, s.narrow ? 10 : 14, 0},
		},
	) {
		if !s.sidebar_open && icon_button(ui, .Sidebar, "Show sidebar") {
			s.sidebar_open = true
		}
		dui.text(
			ui,
			title,
			{size = 14, weight = .Bold, nowrap = true, ellipsis = true, role = .Heading, width = dui.grow()},
		)

		if project != nil && !s.narrow {
			if dui.row(
				ui,
				{
					align = .Center,
					gap = 6,
					height = dui.fixed(22),
					padding = {8, 0, 9, 0},
					radius = 6,
					border = C_BORDER,
					border_width = 1,
				},
			) {
				glyph(ui, .Folder, 11, C_MUTED)
				dui.text(ui, project.name, {size = 12, color = C_MUTED, nowrap = true})
			}
		}

		if running && !s.narrow {
			if dui.row(
				ui,
				{
					align = .Center,
					gap = 6,
					height = dui.fixed(22),
					padding = {8, 0, 10, 0},
					radius = 11,
					fill = dui.with_alpha(C_ACCENT, 30),
				},
			) {
				glyph(ui, .Pulse, 10, C_ACCENT)
				dui.text(ui, "Working", {size = 12, color = C_ACCENT, nowrap = true})
			}
		}

		if t != nil {
			_, settled := t.settled_at.?
			label := settled ? "Unsettle" : "Settle"
			clicked := false
			if dui.box(ui, button_box(label)) {
				dui.text(ui, label, {size = 13, color = C_TEXT_DIM, nowrap = true})
				clicked = dui.here(ui).clicked
			}
			if clicked do toggle_settle(ui, s, s.selected)
		}
	}
	dui.divider(ui)
}
