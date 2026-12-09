package t3

import "app:agent"
import "app:config"
import "app:db"
import "app:keys"
import "core:fmt"
import "core:os"
import "core:time"
import "libs:dui"

C_BG :: dui.Color{0x0B, 0x0B, 0x0C, 255}
C_SIDEBAR :: dui.Color{0x11, 0x11, 0x13, 255}
C_CARD :: dui.Color{0x18, 0x18, 0x1B, 255}
C_BORDER :: dui.Color{0x27, 0x27, 0x2A, 255}
C_BORDER_HI :: dui.Color{0x3A, 0x3A, 0x41, 255}
C_HOVER :: dui.Color{0x1C, 0x1C, 0x20, 255}
C_SELECTED :: dui.Color{0x23, 0x23, 0x28, 255}
C_CODE_BG :: dui.Color{0x10, 0x10, 0x12, 255}
C_INLINE_CODE :: dui.Color{0x24, 0x24, 0x2A, 255}
C_CODE_TEXT :: dui.Color{0xD8, 0xD8, 0xE0, 255}
C_TEXT :: dui.Color{0xED, 0xED, 0xEF, 255}
C_TEXT_DIM :: dui.Color{0xB4, 0xB4, 0xBC, 255}
C_MUTED :: dui.Color{0x8B, 0x8B, 0x93, 255}
C_FAINT :: dui.Color{0x5C, 0x5C, 0x66, 255}
C_ACCENT :: dui.Color{0x7C, 0x8C, 0xFF, 255}
C_GREEN :: dui.Color{0x3F, 0xB9, 0x50, 255}
C_RED :: dui.Color{0xF8, 0x51, 0x49, 255}
C_AMBER :: dui.Color{0xD2, 0x99, 0x22, 255}

HEADER_H :: 52
COL_MAX :: 768
SIDEBAR_MIN :: 200
SIDEBAR_MAX :: 420
NARROW_W :: 720

KEYMAP_CHECK :: 2.0
REAP_AFTER :: 15 * time.Minute

button_box :: proc(label: string, active := false, ghost := false, key: u64 = 0) -> dui.Box {
	fill := C_CARD
	border := C_BORDER
	if active {
		fill = C_SELECTED
		border = C_BORDER_HI
	}
	if ghost {
		border = {}
		if !active {
			fill = {}
		}
	}
	return {
		dir = .Row,
		align = .Center,
		gap = 6,
		height = dui.fixed(30),
		padding = {10, 0, 10, 0},
		radius = 8,
		fill = fill,
		border = border,
		border_width = 1,
		hover = {fill = active ? C_SELECTED : C_HOVER},
		clickable = true,
		focusable = true,
		cursor = .Pointer,
		role = .Button,
		label = label,
		key = key,
	}
}

icon_button :: proc(
	ui: ^dui.UI,
	g: Glyph,
	label: string,
	size: f32 = 28,
	key: u64 = 0,
	loc := #caller_location,
) -> bool {
	style := ui.styles.button
	style.sizes[.Icon] = {size, 0}
	if dui.button_box_begin(ui, {variant = .Ghost, size = .Icon, label = label, key = key, style = &style}, loc) {
		glyph(ui, g, 14, dui.here(ui).hovered ? C_TEXT : C_MUTED)
	}
	return dui.interact(ui, ui.last_id).clicked
}

icon_button_builtin :: proc(
	ui: ^dui.UI,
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

side_pad :: proc(s: ^State) -> f32 {
	return s.narrow ? 12 : 24
}

plural :: proc(n: int, word: string) -> string {
	return fmt.tprintf("%d %s%s", n, word, n == 1 ? "" : "s")
}

// The shortcut of a command for display, "" when it has none.
shortcut_label :: proc(s: ^State, command: keys.Command) -> string {
	chords := keys.effective(&s.keymap, command)
	if len(chords) == 0 do return ""
	return keys.chord_display(chords[0])
}

draw_toast :: proc(ui: ^dui.UI, s: ^State) {
	age := ui.time - s.toast_at
	visible := len(s.toast) > 0 && age < 2.6
	if visible {
		dui.wake(ui, s.toast_at + 2.6)
	}
	if dui.box(
		ui,
		{position = .Absolute, offset = {0, HEADER_H + 14}, width = dui.grow(), dir = .Row, justify = .Center},
	) {
		if dui.presence(
			ui,
			visible,
			{
				from = {translate = {0, -8}},
				timing = {duration = 0.18},
				dir = .Row,
				align = .Center,
				gap = 8,
				height = dui.fixed(36),
				padding = {14, 0, 16, 0},
				radius = 10,
				fill = C_CARD,
				border = C_BORDER_HI,
				border_width = 1,
				shadow = {color = {0, 0, 0, 90}, offset = {0, 6}, blur = 18},
				role = .Group,
			},
		) {
			glyph(ui, .Dot, 12, C_ACCENT)
			dui.text(ui, s.toast, {size = 13, nowrap = true})
		}
	}
}

// Timers: keybindings.json changes, idle sessions, snoozed threads waking up.
housekeeping :: proc(ui: ^dui.UI, s: ^State) {
	if ui.time - s.keymap_checked >= KEYMAP_CHECK || s.keymap_checked == 0 {
		s.keymap_checked = ui.time
		if s.keymap_path != "" && keys.reload(&s.keymap, s.keymap_path) {
			for problem in s.keymap.problems do fmt.eprintln("keybindings:", problem)
			if len(s.keymap.problems) > 0 do toast(ui, s, s.keymap.problems[0])
		}
		agent.reap(REAP_AFTER)
	}
	dui.wake(ui, s.keymap_checked + KEYMAP_CHECK)

	now := db.now_unix()
	for t in s.threads {
		until := t.snoozed_until.? or_continue
		if until > now do dui.wake(ui, ui.time + f64(until - now) + 0.5)
	}
}

focus_composer :: proc(ui: ^dui.UI, s: ^State) {
	if s.composer_id == 0 do return
	if s.focus_composer {
		dui.focus(ui, s.composer_id)
		s.focus_composer = false
	}
	if ui.focus == 0 && !s.settings_open {
		for event in ui.events {
			if event.kind == .Text && !event.handled {
				dui.focus(ui, s.composer_id)
				break
			}
		}
	}
}

app :: proc(ui: ^dui.UI, s: ^State) {
	if !s.agent_ready {
		agent.init(ui.host.wake, ui.host.user)
		s.agent_ready = true
	}
	take_picked_folder(ui, s)
	apply_agent_events(ui, s)
	refresh(s)
	housekeeping(ui, s)

	narrow := ui.size.x < NARROW_W
	if narrow != s.narrow {
		s.narrow = narrow
		s.sidebar_open = !narrow
	}
	settings_record_keys(ui, s)
	dispatch_keys(ui, s)
	focus_composer(ui, s)

	if dui.row(ui, {width = dui.grow(), height = dui.grow(), fill = C_BG}) {
		if !narrow {
			draw_sidebar(ui, s)
		}
		if dui.column(ui, {width = dui.grow(), height = dui.grow(), clip = true}) {
			draw_header(ui, s)
			draw_timeline(ui, s)
			draw_composer(ui, s)
			draw_toast(ui, s)
		}
		if narrow {
			draw_sidebar_overlay(ui, s)
		}
	}
	draw_settings(ui, s)
}

state_init :: proc(s: ^State) {
	s.sidebar_open = true
	s.sidebar.width = 268
	s.focus_composer = true
	prefs_load(s)

	s.keymap_path = config.keybindings_path()
	problems: []string
	s.keymap, problems = keys.load(s.keymap_path)
	for problem in problems do fmt.eprintln("keybindings:", problem)

	lists_reload(s)
	order := thread_order(s)
	if len(order) > 0 {
		s.selected = order[0]
		composer_load(s)
	} else if len(s.projects) > 0 {
		s.new_project = s.projects[0].id
	}
}

main :: proc() {
	config.init()
	if err := db.open(); err != nil {
		fmt.eprintfln("Can't open the database %s: %v %s", config.db_path(), err, db.error_message())
		os.exit(1)
	}

	state: State
	state_init(&state)

	dui_config := dui.Config {
		title     = "T3 Code",
		size      = {1400, 900},
		styles    = t3_styles(),
		font      = "assets/fonts/ui.ttf",
		font_mono = "assets/fonts/mono.ttf",
	}
	code := dui.run(dui_config, app, &state)

	composer_save(&state)
	agent.shutdown()
	db_ok(db.close(), "close")
	if code != 0 do os.exit(code)
}
