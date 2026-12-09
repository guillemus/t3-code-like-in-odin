package t3

import "app:db"
import "libs:dui"

draw_thread_row :: proc(ui: ^dui.UI, s: ^State, t: ^db.Thread, section: Section, now: i64) {
	selected := t.id == s.selected
	project := find_project(s, t.project)
	row_id: dui.Id
	if dui.row(
		ui,
		{
			key = u64(t.id),
			width = dui.grow(),
			align = .Center,
			gap = 8,
			padding = {10, 6, 10, 6},
			radius = 7,
			fill = selected ? C_SELECTED : {},
			hover = {fill = selected ? C_SELECTED : C_HOVER},
			clickable = true,
			focusable = true,
			cursor = .Pointer,
			role = .Button,
			label = t.title,
		},
	) {
		row_id = dui.here(ui).id
		hovered := dui.here(ui).hovered
		row_glyph(ui, t)
		if dui.column(ui, {width = dui.grow(), gap = 1}) {
			title_color := selected || hovered ? C_TEXT : C_TEXT_DIM
			dui.text(ui, t.title, {size = 13, color = title_color, nowrap = true, ellipsis = true, width = dui.grow()})
			if project != nil {
				dui.text(
					ui,
					project.name,
					{size = 11, color = C_FAINT, nowrap = true, ellipsis = true, width = dui.grow()},
				)
			}
		}
		if hovered {
			draw_row_actions(ui, s, t, section)
		} else {
			draw_row_time(ui, t, section, now)
		}
		draw_snooze_popover(ui, s, t, now)
	}
	if dui.interact(ui, row_id).clicked do select_thread(ui, s, t.id)
	draw_row_menu(ui, s, t, section, now)
}

@(private = "file")
row_glyph :: proc(ui: ^dui.UI, t: ^db.Thread) {
	switch thread_status(t) {
	case .Working:
		glyph(ui, .Pulse, 12, C_ACCENT)
	case .Done:
		glyph(ui, .Dot, 12, C_GREEN)
	case .Failed:
		glyph(ui, .Alert, 12, C_RED)
	case .None:
		glyph(ui, .Ring, 12, C_FAINT)
	}
}

@(private = "file")
draw_row_time :: proc(ui: ^dui.UI, t: ^db.Thread, section: Section, now: i64) {
	if section == .Snoozed {
		until, _ := t.snoozed_until.?
		glyph(ui, .Clock, 11, C_MUTED)
		dui.text(ui, wake_label(until, now), {size = 11.5, color = C_MUTED, nowrap = true})
		return
	}
	dui.text(ui, rel_time(t.updated_at, now), {size = 11.5, color = C_FAINT, nowrap = true})
}

@(private = "file")
draw_row_actions :: proc(ui: ^dui.UI, s: ^State, t: ^db.Thread, section: Section) {
	switch section {
	case .Working:
	case .Active:
		if icon_button_builtin(ui, .Check, "Settle", 22) do toggle_settle(ui, s, t.id)
		if icon_button(ui, .Clock, "Snooze", 22) do s.sidebar.snooze_thread = t.id
	case .Snoozed:
		if icon_button(ui, .Corner_Down, "Wake", 22) do snooze(ui, s, t.id, nil)
		if icon_button_builtin(ui, .Check, "Settle", 22) do toggle_settle(ui, s, t.id)
	case .Settled:
		if icon_button(ui, .Corner_Down, "Unsettle", 22) do toggle_settle(ui, s, t.id)
	}
}

// Anchored to the row of the thread the shortcut or a row button asked about.
@(private = "file")
draw_snooze_popover :: proc(ui: ^dui.UI, s: ^State, t: ^db.Thread, now: i64) {
	if s.sidebar.snooze_thread != t.id do return
	open := true
	if dui.popover(
		ui,
		&open,
		{side = .Bottom, align = .Start, width = dui.fixed(200), anchor = dui.here(ui).id, label = "Snooze until"},
	) {
		for p, i in snooze_presets(now) {
			box := button_box(p.label, false, true, u64(i + 1))
			box.width = dui.grow()
			if dui.box(ui, box) {
				dui.text(ui, p.label, {size = 13})
			}
			if dui.interact(ui, ui.last_id).clicked {
				snooze(ui, s, t.id, p.until)
				s.sidebar.snooze_thread = 0
			}
		}
	}
	if !open && s.sidebar.snooze_thread == t.id do s.sidebar.snooze_thread = 0
}

@(private = "file")
draw_row_menu :: proc(ui: ^dui.UI, s: ^State, t: ^db.Thread, section: Section, now: i64) {
	if dui.context_menu(ui, {key = u64(t.id)}) {
		_, settled := t.settled_at.?
		if dui.menu_item(ui, settled ? "Unsettle" : "Settle") do toggle_settle(ui, s, t.id)
		if section == .Snoozed {
			if dui.menu_item(ui, "Wake") do snooze(ui, s, t.id, nil)
		} else if dui.submenu(ui, "Snooze") {
			for p, i in snooze_presets(now) {
				if dui.menu_item(ui, p.label, {key = u64(i + 1)}) do snooze(ui, s, t.id, p.until)
			}
		}
	}
}
