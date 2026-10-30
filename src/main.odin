package app

import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import rl "vendor:raylib"
import "vendor:raylib/rlgl"

HEADER_H :: 52.0
COL_MAX :: 768.0
DIFF_W :: 460.0

Composer :: struct {
	field:       Text_Field,
	model:       int,
	plan:        bool,
	full_access: bool,
	worktree:    bool,
	model_open:  bool,
	model_btn:   rl.Rectangle,
}

App :: struct {
	projects:     [dynamic]^Project,
	selected:     ^Thread,
	sidebar_w:    f32,
	sidebar_open: bool,
	sidebar_anim: f32,
	diff_open:    bool,
	diff_anim:    f32,
	search:       Text_Field,
	composer:     Composer,
	sb_scroll:    f32,
	toast_text:   string,
	toast_t:      f64,
	script_next:  int,
}

State :: struct {
	app:         App,
	ui:          UI_State,
	fonts:       Fonts,
	opts:        Opts,
	busy_frames: int,
}

state: ^State
app: ^App

MODELS := [4]string{"Claude Opus 5.5", "Claude Sonnet 5.5", "Claude Haiku 5.5", "GPT-5.5 Codex"}

Opts :: struct {
	shot:       string,
	frames:     int,
	send:       string,
	typed:      string,
	select_idx: int,
	diff:       bool,
	nosidebar:  bool,
	model:      bool,
	new_thread: bool,
	search:     string,
}

parse_opts :: proc(args: []string) -> Opts {
	o := Opts {
		frames     = 20,
		select_idx = -1,
	}
	for i := 1; i < len(args); i += 1 {
		a := args[i]
		next := i + 1 < len(args) ? args[i + 1] : ""
		switch a {
		case "--shot":
			o.shot = next; i += 1
		case "--frames":
			o.frames, _ = strconv.parse_int(next); i += 1
		case "--send":
			o.send = next; i += 1
		case "--type":
			o.typed = next; i += 1
		case "--select":
			o.select_idx, _ = strconv.parse_int(next); i += 1
		case "--search":
			o.search = next; i += 1
		case "--diff":
			o.diff = true
		case "--nosidebar":
			o.nosidebar = true
		case "--model":
			o.model = true
		case "--new":
			o.new_thread = true
		}
	}
	return o
}

toast :: proc(s: string) {
	delete(app.toast_text)
	app.toast_text = strings.clone(s)
	app.toast_t = ui.time
}

draw_toast :: proc(main: rl.Rectangle) {
	age := ui.time - app.toast_t
	if len(app.toast_text) == 0 || age > 2.6 do return
	a := f32(clamp(min(age / 0.15, (2.6 - age) / 0.3), 0, 1))
	w := measure(app.toast_text, 13) + 36
	r := rl.Rectangle {
		math.round(main.x + (main.width - w) / 2),
		HEADER_H + 14 - (1 - a) * 8,
		w,
		36,
	}
	rounded(inset(r, -1), 10, rl.ColorAlpha(C_BORDER_HI, a))
	rounded(r, 10, rl.ColorAlpha(C_CARD, a))
	rl.DrawCircleV({r.x + 16, r.y + 18}, 3, rl.ColorAlpha(C_GREEN, a))
	draw_text(app.toast_text, r.x + 26, r.y + 18, 13, rl.ColorAlpha(C_TEXT, a))
}

handle_shortcuts :: proc() {
	if ui.cmd && rl.IsKeyPressed(.N) do new_thread(app.selected.project)
	if ui.cmd && rl.IsKeyPressed(.B) do app.sidebar_open = !app.sidebar_open
	if ui.cmd && rl.IsKeyPressed(.D) do app.diff_open = !app.diff_open
	if ui.cmd && rl.IsKeyPressed(.K) {
		app.sidebar_open = true
		ui.focus = &app.search
		app.search.anchor = 0
		app.search.cursor = len(app.search.buf)
	}
	if rl.IsKeyPressed(.ESCAPE) {
		if app.composer.model_open do app.composer.model_open = false
		else if ui.focus == &app.search && len(app.search.buf) > 0 do tf_set(&app.search, "")
		else do ui.focus = nil
	}
	if ui.focus == nil && len(ui.chars) > 0 do ui.focus = &app.composer.field
}

app_frame :: proc() {
	handle_shortcuts()
	update_sims()
	approach(&app.sidebar_anim, app.sidebar_open ? 1 : 0, 16)
	approach(&app.diff_anim, app.diff_open ? 1 : 0, 16)

	t := app.selected
	sb_w := math.round(app.sidebar_w * ease(app.sidebar_anim))
	df_w := math.round(DIFF_W * ease(app.diff_anim))
	main := rl.Rectangle{sb_w, 0, ui.sw - sb_w - df_w, ui.sh}
	cw := math.round(min(COL_MAX, main.width - 48))

	if ui.focus == &app.composer.field {
		if tf_keys(&app.composer.field, composer_lines(cw), BODY, .UI) do composer_send(t)
	} else if ui.focus == &app.search {
		lines := make([]Line, 1, context.temp_allocator)
		lines[0] = {0, len(app.search.buf)}
		tf_keys(&app.search, lines, 13, .UI)
	}

	cl := composer_layout(cw)
	zone_h := cl.card_h + 44
	tl := rl.Rectangle{main.x, HEADER_H, main.width, main.height - HEADER_H - zone_h}
	draw_timeline(t, tl)
	card := rl.Rectangle {
		math.round(main.x + (main.width - cw) / 2),
		tl.y + tl.height + 4,
		cw,
		cl.card_h,
	}
	draw_composer(t, cl, card)
	draw_header(t, {main.x, 0, main.width, HEADER_H})
	if sb_w > 0.5 do draw_sidebar({sb_w - app.sidebar_w, 0, app.sidebar_w, ui.sh})
	if df_w > 0.5 do draw_diff_panel(t, {main.x + main.width, 0, DIFF_W, ui.sh})
	draw_model_popup()
	draw_toast(main)
	if ui.pressed && ui.focus != nil && ui.drag != .Text && !ui.overlay_open {
		if !(ui.focus == &app.composer.field && inside(card, ui.mouse)) do ui.focus = nil
	}
}

bind_state :: proc(s: ^State) {
	state = s
	app = &s.app
	ui = &s.ui
	fonts = &s.fonts
}

@(export)
app_init_window :: proc() {
	rl.SetConfigFlags({.WINDOW_RESIZABLE, .WINDOW_HIGHDPI, .MSAA_4X_HINT, .VSYNC_HINT})
	rl.SetTraceLogLevel(.WARNING)
	rl.InitWindow(1400, 900, "T3 Code")
	rl.SetWindowMinSize(900, 600)
	rl.SetExitKey(.KEY_NULL)
}

@(export)
app_init :: proc(args: []string) {
	bind_state(new(State))
	state.opts = parse_opts(args)
	opts := &state.opts
	ui.dpi = rl.GetWindowScaleDPI().x
	fonts_init()
	app.sidebar_w = 268
	app.sidebar_open = !opts.nosidebar
	app.sidebar_anim = app.sidebar_open ? 1 : 0
	app.composer.field.multiline = true
	app.composer.field.pref_x = -1
	app.composer.full_access = true
	app.search.pref_x = -1
	data_init()
	ui.focus = &app.composer.field
	flat := flat_threads()
	if opts.select_idx >= 0 && opts.select_idx < len(flat) do select_thread(flat[opts.select_idx])
	if opts.new_thread do new_thread(app.selected.project)
	if opts.diff {
		app.diff_open = true
		app.diff_anim = 1
	}
	if len(opts.search) > 0 do tf_set(&app.search, opts.search)
	if len(opts.typed) > 0 do tf_set(&app.composer.field, opts.typed)
	if opts.model do app.composer.model_open = true
}

@(export)
app_update :: proc() -> bool {
	opts := &state.opts
	free_all(context.temp_allocator)
	ui_begin()
	if ui.frame == 3 && len(opts.send) > 0 {
		tf_set(&app.composer.field, opts.send)
		composer_send(app.selected)
	}
	rl.BeginDrawing()
	rl.ClearBackground(C_BG)
	app_frame()
	if len(opts.shot) > 0 && ui.frame >= opts.frames {
		rlgl.DrawRenderBatchActive()
		img := rl.LoadImageFromScreen()
		rl.ExportImage(img, fmt.ctprintf("%s", opts.shot))
		rl.EndDrawing()
		return false
	}
	rl.EndDrawing()
	ui_end()
	idle_wait()
	return !rl.WindowShouldClose()
}

@(export)
app_shutdown :: proc() {
	fonts_reset()
	free(state)
}

@(export)
app_shutdown_window :: proc() {
	rl.CloseWindow()
}

@(export)
app_memory :: proc() -> rawptr {
	return state
}

@(export)
app_memory_size :: proc() -> int {
	return size_of(State)
}

@(export)
app_force_restart :: proc() -> bool {
	return (rl.IsKeyDown(.LEFT_SUPER) || rl.IsKeyDown(.RIGHT_SUPER)) && rl.IsKeyPressed(.R)
}

@(export)
app_hot_reloaded :: proc(mem: rawptr) {
	bind_state((^State)(mem))
}
