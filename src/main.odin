package t3

import "core:fmt"
import "core:os"
import "core:strings"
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
C_ADD_BG :: dui.Color{0x3F, 0xB9, 0x50, 30}
C_DEL_BG :: dui.Color{0xF8, 0x51, 0x49, 30}
C_HUNK_BG :: dui.Color{0x7C, 0x8C, 0xFF, 22}

HEADER_H :: 52
COL_MAX :: 768
DIFF_W :: 460
SIDEBAR_MIN :: 200
SIDEBAR_MAX :: 420
NARROW_W :: 720

MODELS := [?]string{"Claude Opus 5.5", "Claude Sonnet 5.5", "Claude Haiku 5.5", "GPT-5.5 Codex"}

State :: struct {
	projects:       [dynamic]^Project,
	selected:       ^Thread,
	scripts:        []Script,
	script_next:    int,
	sidebar_w:      f32,
	sidebar_open:   bool,
	narrow:         bool,
	resizing:       bool,
	resize_grab:    f32,
	diff_open:      bool,
	search:         strings.Builder,
	search_id:      dui.Id,
	composer:       strings.Builder,
	composer_id:    dui.Id,
	focus_composer: bool,
	model:          int,
	plan:           bool,
	full_access:    bool,
	worktree:       bool,
	toast:          string,
	toast_at:       f64,
}

toast :: proc(ui: ^dui.Context, s: ^State, text: string) {
	delete(s.toast)
	s.toast = strings.clone(text)
	s.toast_at = ui.time
}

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
	ui: ^dui.Context,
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

side_pad :: proc(s: ^State) -> f32 {
	return s.narrow ? 12 : 24
}

plural :: proc(n: int, word: string) -> string {
	return fmt.tprintf("%d %s%s", n, word, n == 1 ? "" : "s")
}

handle_shortcuts :: proc(ui: ^dui.Context, s: ^State) {
	cmd := dui.primary_mod(ui)
	if dui.shortcut(ui, {cmd}, .N) {
		new_thread(s, s.selected.project)
	}
	if dui.shortcut(ui, {cmd}, .B) {
		s.sidebar_open = !s.sidebar_open
	}
	if dui.shortcut(ui, {cmd}, .D) {
		s.diff_open = !s.diff_open
	}
	if dui.shortcut(ui, {cmd}, .K) {
		s.sidebar_open = true
		if s.search_id != 0 {
			dui.focus(ui, s.search_id)
		}
	}
	if s.focus_composer && s.composer_id != 0 {
		dui.focus(ui, s.composer_id)
		s.focus_composer = false
	}
	if ui.focus == 0 && s.composer_id != 0 {
		for event in ui.events {
			if event.kind == .Text && !event.handled {
				dui.focus(ui, s.composer_id)
				break
			}
		}
	}
}

update_sims :: proc(ui: ^dui.Context, s: ^State) {
	for p in s.projects {
		for t in p.threads {
			at := update_sim(s, t, ui.time)
			if at > 0 && at <= ui.time {
				ui.dirty = true
			} else if at > 0 {
				dui.wake(ui, at)
			}
		}
	}
}

draw_toast :: proc(ui: ^dui.Context, s: ^State) {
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
			glyph(ui, .Dot, 12, C_GREEN)
			dui.text(ui, s.toast, {size = 13, nowrap = true})
		}
	}
}

app :: proc(ui: ^dui.Context, s: ^State) {
	narrow := ui.size.x < NARROW_W
	if narrow != s.narrow {
		s.narrow = narrow
		s.sidebar_open = !narrow
		s.diff_open = false
	}
	update_sims(ui, s)
	handle_shortcuts(ui, s)

	if dui.row(ui, {width = dui.grow(), height = dui.grow(), fill = C_BG}) {
		if !narrow {
			draw_sidebar(ui, s)
		}
		if !narrow || !s.diff_open {
			if dui.column(ui, {width = dui.grow(), height = dui.grow(), clip = true}) {
				draw_header(ui, s, s.selected)
				draw_timeline(ui, s, s.selected)
				draw_composer(ui, s, s.selected)
				draw_toast(ui, s)
			}
		}
		draw_diff_panel(ui, s, s.selected)
		if narrow {
			draw_sidebar_overlay(ui, s)
		}
	}
}

state_init :: proc(state: ^State) {
	state.sidebar_w = 268
	state.sidebar_open = true
	state.full_access = true
	data_init(state)
	state.focus_composer = true
}

main :: proc() {
	state: State
	state_init(&state)

	config := dui.Config {
		title     = "T3 Code",
		size      = {1400, 900},
		styles    = t3_styles(),
		font      = "assets/fonts/ui.ttf",
		font_mono = "assets/fonts/mono.ttf",
	}

	if code := dui.run(config, app, &state); code != 0 {
		os.exit(code)
	}
}
