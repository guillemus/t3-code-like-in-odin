package t3

import "app:agent"
import "core:fmt"
import "core:strings"
import "libs:dui"

MODEL_MENU :: dui.Id(0x6d6f64656c)

draw_model_picker :: proc(ui: ^dui.UI, s: ^State) {
	model, effort := thread_model(s, find_thread(s, s.selected))
	label := model_label(model)
	if effort != "" do label = fmt.tprintf("%s · %s", label, effort)

	if dui.box(ui, toolbar_box(label)) {
		dui.text(ui, label, {size = 13, color = dui.here(ui).hovered ? C_TEXT : C_TEXT_DIM, nowrap = true})
		dui.icon(ui, .Chevron_Down, 11, C_MUTED)
	}
	trigger := dui.interact(ui, ui.last_id)

	if s.model_picker_open {
		s.model_picker_open = false
		dui.open_menu(ui, MODEL_MENU)
	}
	if dui.menu(ui, trigger, {id = MODEL_MENU, side = .Top, width = 240}) {
		draw_model_items(ui, s, model, effort)
	}
}

draw_model_items :: proc(ui: ^dui.UI, s: ^State, model, effort: string) {
	list, models_state := agent.models()
	switch models_state {
	case .Loading:
		dui.menu_label(ui, "Loading models…")
		return
	case .Failed:
		dui.menu_label(ui, "Couldn't start claude to list models")
		return
	case .Ready:
	}
	if len(list) == 0 {
		dui.menu_label(ui, "No models available")
		return
	}

	dui.menu_label(ui, "Model")
	for m, i in list {
		key := u64(i) + 1
		checked := m.value == model
		if len(m.effort_levels) == 0 {
			if dui.menu_item(ui, m.display_name, {checked = checked, key = key}) {
				set_model(ui, s, m.value, "")
			}
			continue
		}
		if dui.submenu(ui, m.display_name, {checked = checked, key = key}) {
			draw_effort_items(ui, s, m, model, effort)
		}
	}
}

draw_effort_items :: proc(ui: ^dui.UI, s: ^State, m: agent.Model, model, effort: string) {
	here := m.value == model
	if dui.menu_item(ui, "Default", {checked = here && effort == ""}) {
		set_model(ui, s, m.value, "")
	}
	for level, i in m.effort_levels {
		checked := here && effort == level
		if dui.menu_item(ui, effort_label(level), {checked = checked, key = u64(i) + 1}) {
			set_model(ui, s, m.value, level)
		}
	}
}

effort_label :: proc(level: string) -> string {
	return fmt.tprintf("%s%s", strings.to_upper(level[:1], context.temp_allocator), level[1:])
}
