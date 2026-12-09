package t3

import "app:agent"
import "app:db"
import "core:fmt"
import "core:strings"
import "libs:dui"

Composer_State :: struct {}

PLACEHOLDER :: "Ask anything"

draw_composer :: proc(ui: ^dui.UI, s: ^State) {
	if dui.column(ui, {width = dui.grow(), align = .Center, padding = {side_pad(s), 4, side_pad(s), 12}}) {
		if dui.column(ui, {width = dui.grow(max = COL_MAX), gap = 6}) {
			draw_queued(ui, s)
			draw_card(ui, s)
		}
	}
}

draw_card :: proc(ui: ^dui.UI, s: ^State) {
	focused := s.composer_id != 0 && ui.focus == s.composer_id
	if dui.column(
		ui,
		{
			width = dui.grow(),
			padding = {16, 14, 8, 6},
			gap = 4,
			radius = 16,
			fill = C_CARD,
			border = focused ? C_BORDER_HI : C_BORDER,
			border_width = 1,
			shadow = {color = {0, 0, 0, 110}, offset = {0, 8}, blur = 24},
		},
	) {
		result := dui.text_area(
			ui,
			&s.composer,
			{placeholder = PLACEHOLDER, label = "Message", rows = 2, max_rows = 10, borderless = true},
		)
		s.composer_id = result.id
		draw_toolbar(ui, s)
	}
}

toolbar_box :: proc(label: string) -> dui.Box {
	box := button_box(label, false, true)
	box.height = dui.fixed(28)
	box.gap = 7
	return box
}

draw_toolbar :: proc(ui: ^dui.UI, s: ^State) {
	if dui.row(ui, {width = dui.grow(), align = .Center, gap = 4}) {
		draw_model_picker(ui, s)
		dui.leaf(ui, {width = dui.fixed(1), height = dui.fixed(16), fill = C_BORDER})
		draw_access_chip(ui)
		dui.spacer(ui)
		draw_send(ui, s)
	}
}

draw_access_chip :: proc(ui: ^dui.UI) {
	if dui.row(ui, {height = dui.fixed(28), align = .Center, gap = 7, padding = {10, 0, 10, 0}}) {
		glyph(ui, .Lock_Open, 11, C_AMBER)
		dui.text(ui, "Full access", {size = 13, color = C_TEXT_DIM, nowrap = true})
	}
}

draw_send :: proc(ui: ^dui.UI, s: ^State) {
	running := agent.is_running(s.selected)
	can_send := strings.trim_space(composer_text(s)) != ""
	stop := running && !can_send
	active := stop || can_send

	if running && can_send {
		dui.text(ui, follow_up_hint(s), {size = 12, color = C_FAINT, nowrap = true})
	}
	if dui.box(
		ui,
		{
			width = dui.fixed(30),
			height = dui.fixed(30),
			dir = .Row,
			align = .Center,
			justify = .Center,
			radius = 15,
			fill = active ? C_TEXT : C_SELECTED,
			hover = {fill = active ? C_TEXT_DIM : C_SELECTED},
			clickable = true,
			focusable = true,
			disabled = !active,
			cursor = active ? .Pointer : .Default,
			role = .Button,
			label = stop ? "Stop" : "Send",
		},
	) {
		glyph(ui, stop ? .Stop : .Send, 13, active ? C_BG : C_FAINT)
	}
	if dui.interact(ui, ui.last_id).clicked {
		if stop {
			stop_turn(ui, s)
		} else {
			send_message(ui, s)
		}
	}
}

// What Enter and the alternate shortcut do while a turn runs.
follow_up_hint :: proc(s: ^State) -> string {
	enter, other := "steers", "queues"
	if s.follow_up == .Queue do enter, other = "queues", "steers"
	alt := shortcut_label(s, .Composer_Send_Alternate)
	if alt == "" do return fmt.tprintf("Enter %s", enter)
	return fmt.tprintf("Enter %s · %s %s", enter, alt, other)
}

draw_queued :: proc(ui: ^dui.UI, s: ^State) {
	if len(s.timeline.queued) == 0 do return
	if dui.column(ui, {width = dui.grow(), gap = 4, padding = {14, 0, 14, 0}}) {
		for item, i in s.timeline.queued {
			draw_queued_row(ui, s, item, i == 0)
		}
	}
}

draw_queued_row :: proc(ui: ^dui.UI, s: ^State, item: db.Item, first: bool) {
	if dui.row(
		ui,
		{
			key = u64(item.id),
			width = dui.grow(),
			height = dui.fixed(32),
			align = .Center,
			gap = 8,
			padding = {12, 0, 6, 0},
			radius = 10,
			fill = C_SIDEBAR,
			border = C_BORDER,
			border_width = 1,
		},
	) {
		glyph(ui, .Corner_Down, 12, C_FAINT)
		body, _ := strings.replace_all(strings.trim_space(item.body), "\n", " ", context.temp_allocator)
		dui.text(ui, body, {size = 13, color = C_TEXT_DIM, nowrap = true, ellipsis = true, width = dui.grow()})
		if first {
			steer := shortcut_label(s, .Thread_Steer_Queued)
			if dui.box(ui, button_box("Steer now", false, true, u64(item.id))) {
				dui.text(ui, "Steer now", {size = 12, color = C_TEXT, nowrap = true})
				if steer != "" do dui.text(ui, steer, {size = 12, color = C_FAINT, nowrap = true})
			}
			if dui.interact(ui, ui.last_id).clicked do steer_queued(ui, s)
		}
		if icon_button_builtin(ui, .Close, "Remove queued message", 24, u64(item.id)) {
			remove_queued(ui, s, item.id)
		}
	}
}
