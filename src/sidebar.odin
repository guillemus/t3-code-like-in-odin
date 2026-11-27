package t3

import "core:fmt"
import "core:strings"
import "libs:dui"

status_color :: proc(status: Status) -> dui.Color {
	switch status {
	case .Running:
		return C_ACCENT
	case .Done:
		return C_GREEN
	case .Error:
		return C_RED
	case .Idle:
		return C_FAINT
	}
	return C_FAINT
}

rel_time :: proc(t: f64) -> string {
	d := wall_now() - t
	if d < 60 {
		return "now"
	}
	if d < 3600 {
		return fmt.tprintf("%dm", int(d / 60))
	}
	if d < 86400 {
		return fmt.tprintf("%dh", int(d / 3600))
	}
	return fmt.tprintf("%dd", int(d / 86400))
}

thread_matches :: proc(t: ^Thread, query: string) -> bool {
	if len(query) == 0 {
		return true
	}
	return strings.contains(strings.to_lower(t.title, context.temp_allocator), query)
}

draw_search :: proc(ui: ^dui.Context, s: ^State) {
	focused := s.search_id != 0 && ui.focus == s.search_id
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
			&s.search,
			{placeholder = "Search threads", label = "Search threads", width = dui.grow(), borderless = true},
		)
		s.search_id = result.id
		if focused && dui.key_pressed(ui, .Escape) {
			if strings.builder_len(s.search) > 0 {
				strings.builder_reset(&s.search)
			} else {
				dui.blur(ui)
			}
		}
		if strings.builder_len(s.search) > 0 {
			if icon_button_builtin(ui, .Close, "Clear search", 20) {
				strings.builder_reset(&s.search)
			}
		}
	}
}

icon_button_builtin :: proc(
	ui: ^dui.Context,
	icon: dui.Icon,
	label: string,
	size: f32,
	key: u64 = 0,
	loc := #caller_location,
) -> bool {
	style := ui.styles.button
	style.sizes[.Icon] = {size, 0}
	style.icon_size = size * 0.5
	style.radius = 5
	return dui.icon_button(ui, icon, label, {key = key, style = &style}, loc).clicked
}

draw_thread_row :: proc(ui: ^dui.Context, s: ^State, t: ^Thread) {
	selected := t == s.selected
	fill: dui.Color
	if selected {
		fill = C_SELECTED
	}
	if dui.row(
		ui,
		{
			key = u64(uintptr(t)),
			width = dui.grow(),
			height = dui.fixed(28),
			align = .Center,
			gap = 8,
			padding = {18, 0, 10, 0},
			radius = 7,
			fill = fill,
			hover = {fill = selected ? C_SELECTED : C_HOVER},
			clickable = true,
			focusable = true,
			cursor = .Pointer,
			role = .Button,
			label = t.title,
		},
	) {
		hovered := dui.here(ui).hovered
		col := status_color(t.status)
		switch t.status {
		case .Running:
			glyph(ui, .Pulse, 12, col)
		case .Idle:
			glyph(ui, .Ring, 12, col)
		case .Done, .Error:
			glyph(ui, .Dot, 12, col)
		}
		text_color := C_TEXT_DIM
		if selected || hovered {
			text_color = C_TEXT
		}
		dui.text(ui, t.title, {size = 13, color = text_color, nowrap = true, ellipsis = true, width = dui.grow()})
		if t.status != .Running {
			dui.text(ui, rel_time(t.updated), {size = 11.5, color = C_FAINT, nowrap = true})
		}
	}
	if dui.interact(ui, ui.last_id).clicked {
		s.selected = t
		t.stick = true
		s.focus_composer = true
		if s.narrow {
			s.sidebar_open = false
		}
	}
}

draw_project :: proc(ui: ^dui.Context, s: ^State, p: ^Project, query: string) {
	count := 0
	for t in p.threads {
		if thread_matches(t, query) {
			count += 1
		}
	}
	if len(query) > 0 && count == 0 do return

	open := p.expanded || len(query) > 0

	dui.scope(ui, p.name)
	if dui.row(
		ui,
		{
			width = dui.grow(),
			height = dui.fixed(28),
			align = .Center,
			gap = 8,
			padding = {6, 0, 4, 0},
			radius = 7,
			hover = {fill = C_HOVER},
			clickable = true,
			focusable = true,
			cursor = .Pointer,
			role = .Button,
			label = p.name,
		},
	) {
		hovered := dui.here(ui).hovered
		dui.icon(ui, open ? .Chevron_Down : .Chevron_Right, 11, C_FAINT)
		glyph(ui, .Folder, 12, C_MUTED)
		dui.text(ui, p.name, {size = 13, color = C_TEXT_DIM, nowrap = true, ellipsis = true, width = dui.grow()})
		if hovered {
			if icon_button_builtin(ui, .Plus, fmt.tprintf("New thread in %s", p.name), 20) {
				new_thread(s, p)
			}
		}
	}
	if dui.interact(ui, ui.last_id).clicked {
		p.expanded = !p.expanded
	}

	if open {
		for t in p.threads {
			if thread_matches(t, query) {
				draw_thread_row(ui, s, t)
			}
		}
	}
}

sidebar_width :: proc(ui: ^dui.Context, s: ^State) -> f32 {
	if s.narrow {
		return min(300, ui.size.x - 48)
	}
	return s.sidebar_w
}

draw_sidebar_overlay :: proc(ui: ^dui.Context, s: ^State) {
	open := dui.tween(ui, s.sidebar_open ? f32(1) : 0, {duration = 0.22, ease = dui.EASE_OUT})
	if open < 0.005 do return

	if dui.box(
		ui,
		{
			position = .Absolute,
			width = dui.grow(),
			height = dui.grow(),
			fill = {0, 0, 0, u8(140 * open)},
			clickable = true,
			label = "Close sidebar",
		},
	) {
	}
	if dui.interact(ui, ui.last_id).clicked {
		s.sidebar_open = false
	}
	if dui.box(ui, {position = .Absolute, height = dui.grow()}) {
		draw_sidebar(ui, s)
	}
}

draw_sidebar :: proc(ui: ^dui.Context, s: ^State) {
	open := dui.tween(ui, s.sidebar_open ? f32(1) : 0, {duration = 0.22, ease = dui.EASE_OUT})
	if open < 0.005 do return

	sidebar_w := sidebar_width(ui, s)
	shown_w := f32(int(sidebar_w * open + 0.5))

	if dui.box(ui, {width = dui.fixed(shown_w), height = dui.grow(), clip = true}) {
		if dui.column(
			ui,
			{
				width = dui.fixed(sidebar_w),
				height = dui.grow(),
				padding = {10, 0, 10, 0},
				fill = C_SIDEBAR,
				role = .Group,
				label = "Sidebar",
			},
		) {
			if dui.row(
				ui,
				{width = dui.grow(), height = dui.fixed(HEADER_H), align = .Center, gap = 8, padding = {6, 0, 0, 0}},
			) {
				dui.text(ui, "T3 Code", {size = 15, weight = .Bold})
				if dui.box(
					ui,
					{padding = {5, 1, 5, 1}, radius = 4, fill = C_CARD, border = C_BORDER, border_width = 1},
				) {
					dui.text(ui, "ALPHA", {size = 9.5, weight = .Bold, color = C_MUTED})
				}
				dui.spacer(ui)
				if icon_button(ui, .Sidebar, "Hide sidebar") {
					s.sidebar_open = false
				}
			}

			new_box := button_box("New thread")
			new_box.width = dui.grow()
			new_box.height = dui.fixed(32)
			if dui.box(ui, new_box) {
				dui.icon(ui, .Plus, 12, C_TEXT_DIM)
				dui.text(ui, "New thread", {size = 13})
				dui.spacer(ui)
				dui.text(ui, ui.host.platform == .Mac ? "⌘N" : "Ctrl+N", {size = 12, color = C_FAINT})
			}
			if dui.interact(ui, ui.last_id).clicked {
				new_thread(s, s.selected.project)
			}
			dui.gap(ui, 8)
			draw_search(ui, s)
			dui.gap(ui, 14)

			if dui.row(ui, {width = dui.grow(), align = .Center, padding = {6, 0, 4, 0}}) {
				dui.text(ui, "PROJECTS", {size = 10.5, weight = .Bold, color = C_FAINT})
				dui.spacer(ui)
				if icon_button_builtin(ui, .Plus, "Add project", 20) {
					toast(ui, s, "Add project: pick a folder (not implemented)")
				}
			}
			dui.gap(ui, 4)

			query := strings.to_lower(strings.trim_space(strings.to_string(s.search)), context.temp_allocator)
			if dui.scroll(
				ui,
				{width = dui.grow(), height = dui.grow(), gap = 2, role = .Scroll_Area, label = "Threads"},
			) {
				for p in s.projects {
					draw_project(ui, s, p, query)
				}
			}

			dui.divider(ui)
			settings := button_box("Settings", false, true)
			settings.width = dui.grow()
			settings.height = dui.fixed(32)
			if dui.box(ui, settings) {
				hovered := dui.here(ui).hovered
				glyph(ui, .Gear, 14, hovered ? C_TEXT : C_MUTED)
				dui.text(ui, "Settings", {size = 13, color = hovered ? C_TEXT : C_TEXT_DIM})
			}
			if dui.interact(ui, ui.last_id).clicked {
				toast(ui, s, "Settings panel coming soon")
			}
			dui.gap(ui, 9)
		}

		if s.narrow do return

		edge_color: dui.Color = C_BORDER
		if dui.box(
			ui,
			{
				position = .Absolute,
				offset = {shown_w - 6, 0},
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
				x := ui.pointer.pos.x
				if !s.resizing {
					s.resizing = true
					s.resize_grab = x - s.sidebar_w
				}
				s.sidebar_w = clamp(x - s.resize_grab, SIDEBAR_MIN, SIDEBAR_MAX)
			} else {
				s.resizing = false
			}
			dui.leaf(ui, {width = dui.fixed(1), height = dui.grow(), fill = edge_color})
		}
	}
}
