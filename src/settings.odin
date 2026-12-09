package t3

import "app:keys"
import "core:fmt"
import "core:strings"
import "libs:dui"

Settings_State :: struct {
	// A chord recorder is listening: keys go to it, not to the shortcuts.
	recording: bool,
	// The command being recorded, or whose recorded chord waits for Replace or Cancel.
	command:   keys.Command,
	chord:     keys.Chord,
	pending:   bool,
	// Why the last key press was refused.
	note:      string,
}

// Only these keys make a shortcut without a modifier: the rest would type into the composer.
@(private = "file")
bare_key_ok :: proc(key: dui.Key) -> bool {
	#partial switch key {
	case .Enter, .Left, .Right, .Up, .Down, .Home, .End, .Page_Up, .Page_Down, .F2, .F6, .F10:
		return true
	}
	return false
}

follow_up_label :: proc(follow_up: Follow_Up) -> string {
	return follow_up == .Steer ? "Steer" : "Queue"
}

settings_save :: proc(ui: ^dui.UI, s: ^State) {
	if s.keymap_path == "" do return
	if err := keys.save(&s.keymap, s.keymap_path); err != nil {
		toast(ui, s, fmt.tprintf("Couldn't save keybindings: %v", err))
	}
}

// Makes chord the only shortcut of command. With replace, the commands it conflicts with lose it.
settings_bind :: proc(ui: ^dui.UI, s: ^State, command: keys.Command, chord: keys.Chord, replace: bool) {
	keys.rebind(&s.keymap, command, chord, replace)
	s.settings.pending = false
	settings_save(ui, s)
}

settings_reset :: proc(ui: ^dui.UI, s: ^State, command: keys.Command) {
	if s.settings.command == command {
		s.settings.recording = false
		s.settings.pending = false
	}
	keys.reset(&s.keymap, command)
	settings_save(ui, s)
}

toggle_recording :: proc(s: ^State, command: keys.Command) {
	if s.settings.recording && s.settings.command == command {
		s.settings.recording = false
		s.settings.note = ""
		return
	}
	s.settings.recording = true
	s.settings.command = command
	s.settings.pending = false
	s.settings.note = ""
}

// Takes this frame's key presses while a chord is being recorded. Runs before dispatch_keys.
settings_record_keys :: proc(ui: ^dui.UI, s: ^State) {
	if !s.settings.recording do return
	for &e in ui.events {
		if e.kind == .Text && !e.handled {
			e.handled = true
			continue
		}
		if e.kind != .Key || e.handled || e.repeat || e.key == .None do continue
		e.handled = true
		chord := event_chord(e)
		if chord == {.Escape, {}} {
			s.settings.recording = false
			s.settings.note = ""
			return
		}
		if chord.mods == {} && !bare_key_ok(chord.key) {
			s.settings.note = "Add a modifier, such as ⌘ or ⌥"
			continue
		}
		command := s.settings.command
		s.settings.recording = false
		s.settings.note = ""
		s.settings.chord = chord
		s.settings.pending = len(keys.conflicts(&s.keymap, command, chord)) > 0
		if !s.settings.pending do settings_bind(ui, s, command, chord, false)
		return
	}
}

draw_settings :: proc(ui: ^dui.UI, s: ^State) {
	if !s.settings_open {
		s.settings = {}
		return
	}
	if dui.dialog(ui, &s.settings_open, {title = "Settings", width = 560}) {
		if dui.column(ui, {width = dui.grow(), gap = 18}) {
			draw_follow_up(ui, s)
			dui.divider(ui)
			draw_shortcuts(ui, s)
			draw_keymap_problems(ui, s)
			draw_keymap_footer(ui, s)
		}
	}
	if !s.settings_open do s.settings = {}
}

draw_follow_up :: proc(ui: ^dui.UI, s: ^State) {
	dui.text(ui, "Follow-ups", {size = 13, weight = .Bold})
	dui.text(ui, "What sending does while Claude is working", {size = 12, color = C_MUTED})
	if dui.row(
		ui,
		{
			width = dui.fixed(200),
			height = dui.fixed(32),
			padding = {3, 3, 3, 3},
			gap = 2,
			radius = 9,
			fill = C_CARD,
			border = C_BORDER,
			border_width = 1,
		},
	) {
		for option in Follow_Up {
			active := s.follow_up == option
			if dui.box(
				ui,
				{
					key = u64(option) + 1,
					width = dui.grow(),
					height = dui.grow(),
					align = .Center,
					justify = .Center,
					radius = 7,
					fill = active ? C_SELECTED : {},
					hover = {fill = active ? C_SELECTED : C_HOVER},
					clickable = true,
					focusable = true,
					cursor = .Pointer,
					role = .Button,
					label = follow_up_label(option),
				},
			) {
				dui.text(ui, follow_up_label(option), {size = 13, color = active ? C_TEXT : C_MUTED})
			}
			if dui.interact(ui, ui.last_id).clicked do set_follow_up(s, option)
		}
	}

	hint := "Written into the running turn. Claude reads it at its next tool call."
	if s.follow_up == .Queue do hint = "Sent after the running turn ends."
	dui.text(ui, hint, {size = 12, color = C_MUTED})

	other := s.follow_up == .Steer ? Follow_Up.Queue : Follow_Up.Steer
	if alt := shortcut_label(s, .Composer_Send_Alternate); alt != "" {
		dui.text(
			ui,
			fmt.tprintf("%s sends with %s instead.", alt, follow_up_label(other)),
			{size = 12, color = C_MUTED},
		)
	} else {
		dui.text(ui, "Send with alternate follow-up has no shortcut.", {size = 12, color = C_MUTED})
	}
}

draw_shortcuts :: proc(ui: ^dui.UI, s: ^State) {
	dui.text(ui, "Keyboard shortcuts", {size = 13, weight = .Bold})
	hint := "Click a shortcut to change it."
	color := C_MUTED
	if s.settings.recording do hint = "Press the new shortcut. Esc cancels."
	if s.settings.note != "" {
		hint = s.settings.note
		color = C_AMBER
	}
	dui.text(ui, hint, {size = 12, color = color})

	height := max(120, min(360, ui.size.y - 520))
	if dui.scroll(ui, {width = dui.grow(), height = dui.fixed(height)}) {
		for command in keys.commands do draw_shortcut_row(ui, s, command)
	}
}

draw_shortcut_row :: proc(ui: ^dui.UI, s: ^State, command: keys.Command) {
	recording := s.settings.recording && s.settings.command == command
	chords := keys.effective(&s.keymap, command)
	if dui.row(
		ui,
		{
			key = u64(command) + 1,
			width = dui.grow(),
			height = dui.fixed(36),
			align = .Center,
			gap = 6,
			padding = {0, 0, 10, 0},
		},
	) {
		dui.text(
			ui,
			keys.command_title(command),
			{size = 13, color = C_TEXT_DIM, nowrap = true, ellipsis = true, width = dui.grow()},
		)
		if recording {
			dui.text(ui, "Press keys", {size = 12, color = C_ACCENT, nowrap = true})
		} else {
			for chord, i in chords do draw_chord(ui, s, command, chord, i)
			if len(chords) == 0 do dui.text(ui, "None", {size = 12, color = C_FAINT, nowrap = true})
		}
		if icon_button(ui, .Pencil, "Edit shortcut", 26, u64(command) + 1) do toggle_recording(s, command)
		if !keys.is_default(&s.keymap, command) {
			if dui.button(ui, "Reset", {variant = .Ghost, size = .Small, key = u64(command) + 1}).clicked {
				settings_reset(ui, s, command)
			}
		}
	}
	if s.settings.pending && s.settings.command == command do draw_conflict(ui, s, command)
}

draw_chord :: proc(ui: ^dui.UI, s: ^State, command: keys.Command, chord: keys.Chord, i: int) {
	if dui.row(
		ui,
		{
			key = u64(command) * 8 + u64(i) + 100,
			clickable = true,
			focusable = true,
			cursor = .Pointer,
			role = .Button,
			label = keys.chord_display(chord),
		},
	) {
		dui.kbd(ui, keys.chord_display(chord))
	}
	if dui.interact(ui, ui.last_id).clicked do toggle_recording(s, command)
}

draw_conflict :: proc(ui: ^dui.UI, s: ^State, command: keys.Command) {
	conflicts := keys.conflicts(&s.keymap, command, s.settings.chord)
	if len(conflicts) == 0 {
		s.settings.pending = false
		return
	}
	names := make([]string, len(conflicts), context.temp_allocator)
	for other, i in conflicts do names[i] = keys.command_title(other)
	message := fmt.tprintf(
		"%s is used by %s",
		keys.chord_display(s.settings.chord),
		strings.join(names, ", ", context.temp_allocator),
	)

	if dui.row(
		ui,
		{
			key = u64(command) + 1,
			width = dui.grow(),
			height = dui.fixed(36),
			align = .Center,
			gap = 8,
			padding = {10, 0, 6, 0},
			radius = 7,
			fill = C_CARD,
			border = C_AMBER,
			border_width = 1,
		},
	) {
		dui.text(ui, message, {size = 13, color = C_AMBER, nowrap = true, ellipsis = true, width = dui.grow()})
		if dui.box(ui, button_box("Replace", true, false, u64(command) + 1)) {
			dui.text(ui, "Replace", {size = 13})
		}
		if dui.interact(ui, ui.last_id).clicked do settings_bind(ui, s, command, s.settings.chord, true)
		if dui.box(ui, button_box("Cancel", false, true, u64(command) + 2)) {
			dui.text(ui, "Cancel", {size = 13, color = C_MUTED})
		}
		if dui.interact(ui, ui.last_id).clicked do s.settings.pending = false
	}
}

draw_keymap_problems :: proc(ui: ^dui.UI, s: ^State) {
	if len(s.keymap.problems) == 0 do return
	if dui.column(
		ui,
		{
			width = dui.grow(),
			gap = 4,
			padding = {12, 10, 12, 10},
			radius = 8,
			fill = C_CARD,
			border = C_AMBER,
			border_width = 1,
		},
	) {
		dui.text(ui, "keybindings.json has lines that are ignored:", {size = 12, color = C_AMBER})
		for problem in s.keymap.problems do dui.text(ui, problem, {size = 12, color = C_TEXT_DIM})
	}
}

draw_keymap_footer :: proc(ui: ^dui.UI, s: ^State) {
	path := "Not saved: the database is in memory."
	if s.keymap_path != "" do path = fmt.tprintf("Saved in %s. Edits to that file apply live.", s.keymap_path)
	dui.text(ui, path, {size = 12, color = C_MUTED})
	dui.text(
		ui,
		"Function keys other than F2, F6 and F10, quotes, semicolon and backslash can't be recorded.",
		{size = 12, color = C_FAINT},
	)
}
