package app

import "core:math"
import "core:unicode/utf8"
import rl "vendor:raylib"

Drag :: enum {
	None,
	Sidebar,
	Text,
}

UI_State :: struct {
	mouse:             rl.Vector2,
	pressed:           bool,
	released:          bool,
	down:              bool,
	double:            bool,
	last_click:        f64,
	wheel:             rl.Vector2,
	cursor:            rl.MouseCursor,
	last_cursor:       rl.MouseCursor,
	overlay_rect:      rl.Rectangle,
	overlay_open:      bool,
	next_overlay_rect: rl.Rectangle,
	next_overlay_open: bool,
	in_overlay:        bool,
	clip:              rl.Rectangle,
	clipping:          bool,
	focus:             ^Text_Field,
	drag:              Drag,
	drag_field:        ^Text_Field,
	dpi:               f32,
	time:              f64,
	wall:              f64,
	dt:                f32,
	cmd, shift, alt:   bool,
	chars:             [dynamic]rune,
	sw, sh:            f32,
	frame:             int,
}

ui: ^UI_State

ui_begin :: proc() {
	ui.frame += 1
	dpi := rl.GetWindowScaleDPI().x
	if dpi <= 0 do dpi = 1
	if ui.dpi != 0 && dpi != ui.dpi do fonts_reset()
	ui.dpi = dpi
	ui.time = rl.GetTime()
	ui.wall = wall_now()
	ui.dt = min(rl.GetFrameTime(), 0.1)
	ui.sw = f32(rl.GetScreenWidth())
	ui.sh = f32(rl.GetScreenHeight())
	ui.mouse = rl.GetMousePosition()
	ui.pressed = rl.IsMouseButtonPressed(.LEFT)
	ui.released = rl.IsMouseButtonReleased(.LEFT)
	ui.down = rl.IsMouseButtonDown(.LEFT)
	ui.double = false
	if ui.pressed {
		ui.double = ui.time - ui.last_click < 0.35
		ui.last_click = ui.double ? 0 : ui.time
	}
	ui.wheel = rl.GetMouseWheelMoveV()
	ui.cmd = rl.IsKeyDown(.LEFT_SUPER) || rl.IsKeyDown(.RIGHT_SUPER)
	ui.shift = rl.IsKeyDown(.LEFT_SHIFT) || rl.IsKeyDown(.RIGHT_SHIFT)
	ui.alt = rl.IsKeyDown(.LEFT_ALT) || rl.IsKeyDown(.RIGHT_ALT)
	ui.chars = make([dynamic]rune, 0, 16, context.temp_allocator)
	for {
		r := rl.GetCharPressed()
		if r == 0 do break
		if !ui.cmd do append(&ui.chars, r)
	}
	ui.cursor = .DEFAULT
	ui.next_overlay_open = false
	ui.in_overlay = false
	ui.clipping = false
}

ui_end :: proc() {
	if ui.drag == .Text do ui.cursor = .IBEAM
	if ui.drag == .Sidebar do ui.cursor = .RESIZE_EW
	if ui.cursor != ui.last_cursor {
		rl.SetMouseCursor(ui.cursor)
		ui.last_cursor = ui.cursor
	}
	ui.overlay_open = ui.next_overlay_open
	ui.overlay_rect = ui.next_overlay_rect
	if !ui.down do ui.drag = .None
}

inside :: proc(r: rl.Rectangle, p: rl.Vector2) -> bool {
	return p.x >= r.x && p.x < r.x + r.width && p.y >= r.y && p.y < r.y + r.height
}

hover :: proc(r: rl.Rectangle) -> bool {
	if ui.drag == .Sidebar do return false
	if !ui.in_overlay && ui.overlay_open && inside(ui.overlay_rect, ui.mouse) do return false
	if ui.clipping && !inside(ui.clip, ui.mouse) do return false
	return inside(r, ui.mouse)
}

clicked :: proc(r: rl.Rectangle) -> bool {
	return ui.pressed && hover(r)
}

clip_begin :: proc(r: rl.Rectangle) {
	ui.clip = r
	ui.clipping = true
	x := math.floor(r.x)
	y := math.floor(r.y)
	rl.BeginScissorMode(
		i32(x),
		i32(y),
		i32(math.ceil(r.x + r.width - x)),
		i32(math.ceil(r.y + r.height - y)),
	)
}

clip_end :: proc() {
	rl.EndScissorMode()
	ui.clipping = false
}

begin_overlay :: proc(r: rl.Rectangle) {
	ui.in_overlay = true
	ui.next_overlay_open = true
	ui.next_overlay_rect = r
}

end_overlay :: proc() {
	ui.in_overlay = false
}

inset :: proc(r: rl.Rectangle, d: f32) -> rl.Rectangle {
	return {r.x + d, r.y + d, r.width - 2 * d, r.height - 2 * d}
}

fill :: proc(r: rl.Rectangle, c: rl.Color) {
	rl.DrawRectangleRec(r, c)
}

rounded :: proc(r: rl.Rectangle, radius: f32, c: rl.Color) {
	m := min(r.width, r.height)
	if m <= 0 do return
	if radius <= 0.5 {
		rl.DrawRectangleRec(r, c)
		return
	}
	rl.DrawRectangleRounded(r, min(1, 2 * radius / m), 16, c)
}

box :: proc(r: rl.Rectangle, radius: f32, bg, border: rl.Color) {
	rounded(r, radius, border)
	rounded(inset(r, 1), radius - 1, bg)
}

hline :: proc(x1, x2, y: f32, c: rl.Color) {
	rl.DrawRectangleRec({x1, y, x2 - x1, 1}, c)
}

vline :: proc(x, y1, y2: f32, c: rl.Color) {
	rl.DrawRectangleRec({x, y1, 1, y2 - y1}, c)
}

shadow :: proc(r: rl.Rectangle, radius: f32) {
	for i in 1 ..= 6 {
		d := f32(i) * 2
		rounded(
			{r.x - d * 0.5, r.y - d * 0.2, r.width + d, r.height + d},
			radius + d * 0.5,
			{0, 0, 0, u8(22 - i * 3)},
		)
	}
}

ghost_button :: proc(
	r: rl.Rectangle,
	active := false,
	radius: f32 = 6,
) -> (
	hovered, pressed: bool,
) {
	h := hover(r)
	if active {
		rounded(r, radius, C_SELECTED)
	} else if h {
		rounded(r, radius, C_HOVER)
	}
	if h do ui.cursor = .POINTING_HAND
	return h, h && ui.pressed
}

ease :: proc(t: f32) -> f32 {
	return t * t * (3 - 2 * t)
}

approach :: proc(v: ^f32, target: f32, speed: f32) {
	v^ += (target - v^) * (1 - math.exp(-ui.dt * speed))
	if abs(target - v^) < 0.002 do v^ = target
}

Dir :: enum {
	Right,
	Down,
	Up,
	Left,
}

poly :: proc(pts: []rl.Vector2, t: f32, c: rl.Color, closed := false) {
	if len(pts) < 2 do return
	for i in 0 ..< len(pts) - 1 do rl.DrawLineEx(pts[i], pts[i + 1], t, c)
	for i in 1 ..< len(pts) - 1 do rl.DrawCircleV(pts[i], t * 0.5, c)
	if closed {
		rl.DrawLineEx(pts[len(pts) - 1], pts[0], t, c)
		rl.DrawCircleV(pts[0], t * 0.5, c)
		rl.DrawCircleV(pts[len(pts) - 1], t * 0.5, c)
	}
}

icon_chevron :: proc(c: rl.Vector2, s: f32, dir: Dir, col: rl.Color, t: f32 = 1.5) {
	a, b := s * 0.25, s * 0.5
	switch dir {
	case .Right:
		poly({{c.x - a, c.y - b}, {c.x + a, c.y}, {c.x - a, c.y + b}}, t, col)
	case .Left:
		poly({{c.x + a, c.y - b}, {c.x - a, c.y}, {c.x + a, c.y + b}}, t, col)
	case .Down:
		poly({{c.x - b, c.y - a}, {c.x, c.y + a}, {c.x + b, c.y - a}}, t, col)
	case .Up:
		poly({{c.x - b, c.y + a}, {c.x, c.y - a}, {c.x + b, c.y + a}}, t, col)
	}
}

icon_plus :: proc(c: rl.Vector2, s: f32, col: rl.Color, t: f32 = 1.5) {
	h := s * 0.5
	rl.DrawLineEx({c.x - h, c.y}, {c.x + h, c.y}, t, col)
	rl.DrawLineEx({c.x, c.y - h}, {c.x, c.y + h}, t, col)
}

icon_x :: proc(c: rl.Vector2, s: f32, col: rl.Color, t: f32 = 1.5) {
	h := s * 0.5
	rl.DrawLineEx({c.x - h, c.y - h}, {c.x + h, c.y + h}, t, col)
	rl.DrawLineEx({c.x - h, c.y + h}, {c.x + h, c.y - h}, t, col)
}

icon_check :: proc(c: rl.Vector2, s: f32, col: rl.Color, t: f32 = 1.6) {
	poly(
		{{c.x - s * 0.4, c.y}, {c.x - s * 0.12, c.y + s * 0.3}, {c.x + s * 0.42, c.y - s * 0.32}},
		t,
		col,
	)
}

icon_folder :: proc(c: rl.Vector2, s: f32, col: rl.Color, t: f32 = 1.3) {
	w, h := s, s * 0.8
	x0, y0 := c.x - w / 2, c.y - h / 2
	poly(
		{
			{x0, y0 + h},
			{x0, y0},
			{x0 + w * 0.38, y0},
			{x0 + w * 0.5, y0 + h * 0.18},
			{x0 + w, y0 + h * 0.18},
			{x0 + w, y0 + h},
		},
		t,
		col,
		true,
	)
}

icon_file :: proc(c: rl.Vector2, s: f32, col: rl.Color, t: f32 = 1.3) {
	w, h := s * 0.74, s
	x0, y0 := c.x - w / 2, c.y - h / 2
	poly(
		{{x0, y0}, {x0 + w * 0.6, y0}, {x0 + w, y0 + h * 0.32}, {x0 + w, y0 + h}, {x0, y0 + h}},
		t,
		col,
		true,
	)
}

icon_send :: proc(c: rl.Vector2, s: f32, col: rl.Color, t: f32 = 2) {
	rl.DrawLineEx({c.x, c.y + s * 0.45}, {c.x, c.y - s * 0.4}, t, col)
	poly(
		{
			{c.x - s * 0.38, c.y - s * 0.02},
			{c.x, c.y - s * 0.42},
			{c.x + s * 0.38, c.y - s * 0.02},
		},
		t,
		col,
	)
}

ring :: proc(c: rl.Vector2, r, t: f32, col: rl.Color, a0: f32 = 0, a1: f32 = 360) {
	rl.DrawRing(c, r - t * 0.5, r + t * 0.5, a0, a1, 32, col)
}

icon_branch :: proc(c: rl.Vector2, s: f32, col: rl.Color, t: f32 = 1.3) {
	r := s * 0.14
	a := rl.Vector2{c.x - s * 0.24, c.y - s * 0.34}
	b := rl.Vector2{c.x - s * 0.24, c.y + s * 0.34}
	d := rl.Vector2{c.x + s * 0.28, c.y - s * 0.2}
	ring(a, r, t, col)
	ring(b, r, t, col)
	ring(d, r, t, col)
	rl.DrawLineEx({a.x, a.y + r}, {b.x, b.y - r}, t, col)
	poly({{d.x, d.y + r}, {d.x, c.y + s * 0.02}, {a.x + s * 0.02, b.y - r - s * 0.08}}, t, col)
}

icon_gear :: proc(c: rl.Vector2, s: f32, col: rl.Color) {
	ring(c, s * 0.24, 1.4, col)
	for i in 0 ..< 8 {
		a := f32(i) * math.PI / 4
		d := rl.Vector2{math.cos(a), math.sin(a)}
		rl.DrawLineEx(c + d * (s * 0.3), c + d * (s * 0.47), 2.2, col)
	}
	ring(c, s * 0.37, 1.4, col)
}

icon_search :: proc(c: rl.Vector2, s: f32, col: rl.Color) {
	o := rl.Vector2{c.x - s * 0.08, c.y - s * 0.08}
	ring(o, s * 0.32, 1.4, col)
	rl.DrawLineEx({o.x + s * 0.24, o.y + s * 0.24}, {c.x + s * 0.45, c.y + s * 0.45}, 1.5, col)
}

icon_terminal :: proc(c: rl.Vector2, s: f32, col: rl.Color) {
	poly(
		{{c.x - s * 0.42, c.y - s * 0.3}, {c.x - s * 0.12, c.y}, {c.x - s * 0.42, c.y + s * 0.3}},
		1.4,
		col,
	)
	rl.DrawLineEx({c.x + s * 0.02, c.y + s * 0.32}, {c.x + s * 0.45, c.y + s * 0.32}, 1.4, col)
}

icon_pencil :: proc(c: rl.Vector2, s: f32, col: rl.Color) {
	a := rl.Vector2{c.x - s * 0.4, c.y + s * 0.4}
	b := rl.Vector2{c.x + s * 0.3, c.y - s * 0.3}
	poly(
		{
			a,
			{a.x, a.y - s * 0.2},
			{b.x - s * 0.07, b.y - s * 0.07},
			{b.x + s * 0.13, b.y + s * 0.13},
			{a.x + s * 0.2, a.y},
		},
		1.3,
		col,
		true,
	)
}

icon_sidebar :: proc(c: rl.Vector2, s: f32, col: rl.Color) {
	r := rl.Rectangle{c.x - s / 2, c.y - s * 0.4, s, s * 0.8}
	rl.DrawRectangleRoundedLinesEx(r, 0.3, 8, 1.3, col)
	rl.DrawLineEx({r.x + s * 0.36, r.y}, {r.x + s * 0.36, r.y + r.height}, 1.3, col)
}

icon_lock :: proc(c: rl.Vector2, s: f32, col: rl.Color, open := false) {
	body := rl.Rectangle{c.x - s * 0.36, c.y - s * 0.04, s * 0.72, s * 0.5}
	rl.DrawRectangleRoundedLinesEx(body, 0.3, 6, 1.3, col)
	sc := rl.Vector2{c.x, c.y - s * 0.16}
	r := s * 0.2
	if open do sc.x += s * 0.3
	ring(sc, r, 1.3, col, 180, 360)
	rl.DrawLineEx({sc.x - r, sc.y}, {sc.x - r, open ? sc.y + s * 0.05 : body.y}, 1.3, col)
	rl.DrawLineEx({sc.x + r, sc.y}, {sc.x + r, body.y}, 1.3, col)
}

icon_monitor :: proc(c: rl.Vector2, s: f32, col: rl.Color) {
	r := rl.Rectangle{c.x - s / 2, c.y - s * 0.42, s, s * 0.64}
	rl.DrawRectangleRoundedLinesEx(r, 0.25, 6, 1.3, col)
	rl.DrawLineEx({c.x - s * 0.22, c.y + s * 0.42}, {c.x + s * 0.22, c.y + s * 0.42}, 1.3, col)
}

icon_list :: proc(c: rl.Vector2, s: f32, col: rl.Color) {
	for i in 0 ..< 3 {
		y := c.y - s * 0.32 + f32(i) * s * 0.32
		rl.DrawCircleV({c.x - s * 0.4, y}, 1.1, col)
		rl.DrawLineEx({c.x - s * 0.18, y}, {c.x + s * 0.45, y}, 1.3, col)
	}
}

icon_spinner :: proc(c: rl.Vector2, r: f32, col: rl.Color) {
	ring(c, r, 1.6, rl.ColorAlpha(col, 0.2))
	a := f32(math.mod(ui.time * 360, 360))
	ring(c, r, 1.6, col, a, a + 100)
}

Line :: struct {
	s, e: int,
}

wrap_lines :: proc(text: string, size, max_w: f32, kind := Font_Kind.UI) -> []Line {
	e := get_font(kind, size)
	inv := 1 / ui.dpi
	lines := make([dynamic]Line, 0, 8, context.temp_allocator)
	ls := 0
	x: f32 = 0
	brk := -1
	brk_x: f32 = 0
	i := 0
	for i < len(text) {
		r, n := utf8.decode_rune_in_string(text[i:])
		if r == '\n' {
			append(&lines, Line{ls, i})
			ls = i + 1
			i += 1
			x = 0
			brk = -1
			continue
		}
		w := glyph_adv(e, glyph_idx(e, r)) * inv
		if r != ' ' && x + w > max_w && i > ls {
			if brk > ls {
				append(&lines, Line{ls, brk})
				x -= brk_x
				ls = brk
			} else {
				append(&lines, Line{ls, i})
				ls = i
				x = 0
			}
			brk = -1
		}
		x += w
		i += n
		if r == ' ' {
			brk = i
			brk_x = x
		}
	}
	append(&lines, Line{ls, len(text)})
	return lines[:]
}
