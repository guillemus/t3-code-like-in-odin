package t3

import "app:db"
import "core:fmt"
import "core:strings"
import "libs:dui"

Sidebar_State :: struct {
	width:         f32,
	resizing:      bool,
	resize_grab:   f32,
	search:        strings.Builder,
	search_id:     dui.Id,
	focus_search:  bool,
	// Open the snooze menu for this thread (set by the shortcut).
	snooze_thread: i64,
	snoozed_open:  bool,
	settled_open:  bool,
	settled_shown: int,
}

sidebar_width :: proc(ui: ^dui.UI, s: ^State) -> f32 {
	if s.narrow do return min(300, ui.size.x - 48)
	return s.sidebar.width
}

draw_sidebar_overlay :: proc(ui: ^dui.UI, s: ^State) {
	if !s.sidebar_open do return
	if dui.box(
		ui,
		{
			position = .Absolute,
			width = dui.grow(),
			height = dui.grow(),
			fill = {0, 0, 0, 140},
			clickable = true,
			label = "Close sidebar",
		},
	) {
	}
	if dui.interact(ui, ui.last_id).clicked do s.sidebar_open = false
	if dui.box(ui, {position = .Absolute, height = dui.grow()}) {
		draw_sidebar(ui, s)
	}
}

draw_sidebar :: proc(ui: ^dui.UI, s: ^State) {
	if !s.sidebar_open do return
	now := db.now_unix()
	// Relative times and wake labels change once a minute.
	dui.wake(ui, ui.time + f64(60 - now % 60) + 0.5)

	width := sidebar_width(ui, s)
	if dui.column(
		ui,
		{
			width = dui.fixed(width),
			height = dui.grow(),
			padding = {10, 0, 10, 10},
			fill = C_SIDEBAR,
			role = .Group,
			label = "Sidebar",
		},
	) {
		draw_sidebar_header(ui, s)
		draw_new_thread(ui, s)
		dui.gap(ui, 8)
		draw_search(ui, s)
		dui.gap(ui, 6)
		if dui.scroll(ui, {width = dui.grow(), height = dui.grow(), gap = 2, role = .Scroll_Area, label = "Threads"}) {
			draw_threads(ui, s, now)
		}
		dui.divider(ui)
		draw_settings_button(ui, s)
		dui.gap(ui, 9)
		if !s.narrow do draw_resize_edge(ui, s, width)
	}
}

@(private = "file")
draw_sidebar_header :: proc(ui: ^dui.UI, s: ^State) {
	if dui.row(ui, {width = dui.grow(), height = dui.fixed(HEADER_H), align = .Center, padding = {6, 0, 0, 0}}) {
		dui.text(ui, "T3 Code", {size = 15, weight = .Bold})
		dui.spacer(ui)
		if icon_button(ui, .Sidebar, "Hide sidebar") do s.sidebar_open = false
	}
}

@(private = "file")
draw_new_thread :: proc(ui: ^dui.UI, s: ^State) {
	project := current_project(s)
	project_id: i64 = project != nil ? project.id : 0
	if dui.row(ui, {width = dui.grow(), gap = 4}) {
		box := button_box("New thread")
		box.width = dui.grow()
		box.height = dui.fixed(32)
		if dui.box(ui, box) {
			dui.icon(ui, .Plus, 12, C_TEXT_DIM)
			dui.text(ui, "New thread", {size = 13})
			dui.spacer(ui)
			dui.text(ui, shortcut_label(s, .Thread_New), {size = 12, color = C_FAINT})
		}
		if dui.interact(ui, ui.last_id).clicked do new_thread_draft(ui, s, project_id)

		style := ui.styles.button
		style.sizes[.Icon] = {32, 0}
		style.icon_size = 14
		style.radius = 8
		trigger := dui.icon_button(ui, .Chevron_Down, "Choose project", {style = &style})
		if dui.menu(ui, trigger, {side = .Bottom, width = 220}) {
			for p, i in s.projects {
				if dui.menu_item(ui, p.name, {key = u64(i), checked = p.id == project_id}) {
					new_thread_draft(ui, s, p.id)
				}
			}
			dui.menu_separator(ui)
			if dui.menu_item(ui, "Add project...") do pick_folder(ui)
		}
	}
}

@(private = "file")
draw_search :: proc(ui: ^dui.UI, s: ^State) {
	focused := s.sidebar.search_id != 0 && ui.focus == s.sidebar.search_id
	if dui.row(
		ui,
		{
			width = dui.grow(),
			height = dui.fixed(30),
			align = .Center,
			gap = 6,
			padding = {10, 0, 6, 0},
			radius = 8,
			fill = C_BG,
			border = focused ? C_BORDER_HI : C_BORDER,
			border_width = 1,
		},
	) {
		dui.icon(ui, .Search, 13, C_MUTED)
		result := dui.field(
			ui,
			&s.sidebar.search,
			{placeholder = "Search threads", label = "Search threads", width = dui.grow(), borderless = true},
		)
		s.sidebar.search_id = result.id
		if s.sidebar.focus_search {
			dui.focus(ui, result.id)
			s.sidebar.focus_search = false
		}
		if focused && dui.key_pressed(ui, .Escape) {
			if strings.builder_len(s.sidebar.search) > 0 {
				strings.builder_reset(&s.sidebar.search)
			} else {
				dui.blur(ui)
			}
		}
		if strings.builder_len(s.sidebar.search) > 0 {
			if icon_button_builtin(ui, .Close, "Clear search", 20) do strings.builder_reset(&s.sidebar.search)
		}
	}
}

@(private = "file")
draw_threads :: proc(ui: ^dui.UI, s: ^State, now: i64) {
	query := strings.to_lower(strings.trim_space(strings.to_string(s.sidebar.search)), context.temp_allocator)
	working := matching(section_threads(s, .Working), query)
	active := matching(section_threads(s, .Active), query)
	snoozed := matching(section_threads(s, .Snoozed), query)
	settled := matching(section_threads(s, .Settled), query)

	if len(working) > 0 {
		draw_heading(ui, "WORKING")
		for t in working do draw_thread_row(ui, s, t, .Working, now)
	}
	if len(active) > 0 {
		draw_heading(ui, "ACTIVE")
		for t in active do draw_thread_row(ui, s, t, .Active, now)
	}
	if len(snoozed) > 0 {
		expanded := s.sidebar.snoozed_open || query != ""
		if draw_shelf_header(ui, 1, "Snoozed", len(snoozed), expanded) do s.sidebar.snoozed_open = !s.sidebar.snoozed_open
		if expanded {
			for t in snoozed do draw_thread_row(ui, s, t, .Snoozed, now)
		}
	}
	if len(settled) > 0 {
		expanded := s.sidebar.settled_open || query != ""
		if draw_shelf_header(ui, 2, "Settled", len(settled), expanded) do s.sidebar.settled_open = !s.sidebar.settled_open
		if expanded {
			shown := len(settled)
			if query == "" do shown = min(len(settled), max(s.sidebar.settled_shown, SETTLED_PAGE))
			for t in settled[:shown] do draw_thread_row(ui, s, t, .Settled, now)
			if shown < len(settled) && draw_show_more(ui) do s.sidebar.settled_shown = shown + SETTLED_PAGE
		}
	}
	if len(working) + len(active) + len(snoozed) + len(settled) == 0 {
		text := query == "" ? "No threads yet" : "No matching threads"
		if dui.box(ui, {padding = {10, 6, 10, 6}}) {
			dui.text(ui, text, {size = 12.5, color = C_FAINT, nowrap = true})
		}
	}
}

// Threads whose title contains the lowercased query. An empty query keeps all.
@(private = "file")
matching :: proc(threads: []^db.Thread, query: string) -> []^db.Thread {
	if query == "" do return threads
	out := make([dynamic]^db.Thread, context.temp_allocator)
	for t in threads {
		if strings.contains(strings.to_lower(t.title, context.temp_allocator), query) do append(&out, t)
	}
	return out[:]
}

@(private = "file")
draw_heading :: proc(ui: ^dui.UI, label: string) {
	if dui.box(ui, {padding = {6, 6, 6, 4}}) {
		dui.text(ui, label, {size = 10.5, weight = .Bold, color = C_FAINT, nowrap = true})
	}
}

@(private = "file")
draw_shelf_header :: proc(ui: ^dui.UI, key: u64, label: string, count: int, expanded: bool) -> bool {
	text := fmt.tprintf("%s (%d)", label, count)
	if dui.row(
		ui,
		{
			key = key,
			width = dui.grow(),
			height = dui.fixed(26),
			align = .Center,
			gap = 6,
			padding = {6, 0, 4, 0},
			radius = 7,
			hover = {fill = C_HOVER},
			clickable = true,
			focusable = true,
			cursor = .Pointer,
			role = .Button,
			label = text,
		},
	) {
		dui.icon(ui, expanded ? .Chevron_Down : .Chevron_Right, 11, C_FAINT)
		dui.text(ui, text, {size = 11.5, weight = .Bold, color = C_FAINT, nowrap = true})
	}
	return dui.interact(ui, ui.last_id).clicked
}

@(private = "file")
draw_show_more :: proc(ui: ^dui.UI) -> bool {
	box := button_box("Show more", false, true)
	box.width = dui.grow()
	box.height = dui.fixed(26)
	box.key = 1
	if dui.box(ui, box) {
		dui.text(ui, "Show more", {size = 12, color = C_MUTED})
	}
	return dui.interact(ui, ui.last_id).clicked
}

@(private = "file")
draw_settings_button :: proc(ui: ^dui.UI, s: ^State) {
	settings := button_box("Settings", false, true)
	settings.width = dui.grow()
	settings.height = dui.fixed(32)
	if dui.box(ui, settings) {
		hovered := dui.here(ui).hovered
		glyph(ui, .Gear, 14, hovered ? C_TEXT : C_MUTED)
		dui.text(ui, "Settings", {size = 13, color = hovered ? C_TEXT : C_TEXT_DIM})
	}
	if dui.interact(ui, ui.last_id).clicked do s.settings_open = !s.settings_open
}

@(private = "file")
draw_resize_edge :: proc(ui: ^dui.UI, s: ^State, width: f32) {
	edge_color: dui.Color = C_BORDER
	if dui.box(
		ui,
		{
			position = .Absolute,
			offset = {width - 6, 0},
			width = dui.fixed(6),
			height = dui.grow(),
			clickable = true,
			cursor = .Resize_EW,
			dir = .Row,
			justify = .End,
		},
	) {
		edge := dui.here(ui)
		if edge.pressed {
			edge_color = C_ACCENT
			x := dui.pointer_pos(ui).x
			if !s.sidebar.resizing {
				s.sidebar.resizing = true
				s.sidebar.resize_grab = x - s.sidebar.width
			}
			s.sidebar.width = clamp(x - s.sidebar.resize_grab, SIDEBAR_MIN, SIDEBAR_MAX)
		} else {
			s.sidebar.resizing = false
		}
		dui.leaf(ui, {width = dui.fixed(1), height = dui.grow(), fill = edge_color})
	}
}
