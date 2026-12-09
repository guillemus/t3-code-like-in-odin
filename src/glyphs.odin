package t3

import "core:math"
import "libs:dui"

Glyph :: enum u8 {
	Folder,
	File,
	Terminal,
	Pencil,
	Branch,
	Gear,
	Lock,
	Lock_Open,
	Monitor,
	Sidebar,
	List,
	Send,
	Stop,
	Spinner,
	Ring,
	Dot,
	Pulse,
	Clock,
	Alert,
	Keyboard,
	Corner_Down,
}

Glyph_Draw :: struct {
	glyph: Glyph,
	color: dui.Color,
}

glyph :: proc(ui: ^dui.UI, kind: Glyph, size: f32, color: dui.Color, key: u64 = 0, loc := #caller_location) {
	data := new(Glyph_Draw, ui.temp)
	data^ = {kind, color}
	if kind == .Spinner || kind == .Pulse {
		ui.dirty = true
	}
	dui.custom(ui, {width = dui.fixed(size), height = dui.fixed(size), key = key}, draw_glyph, data, loc)
}

@(private = "file")
line :: proc(ui: ^dui.UI, a, b: dui.Vec2, w: f32, color: dui.Color) {
	dui.draw_line(ui, a, b, w, color)
}

@(private = "file")
poly :: proc(ui: ^dui.UI, points: []dui.Vec2, w: f32, color: dui.Color, closed := false) {
	for i in 0 ..< len(points) - 1 {
		line(ui, points[i], points[i + 1], w, color)
	}
	if closed {
		line(ui, points[len(points) - 1], points[0], w, color)
	}
}

@(private = "file")
ring :: proc(ui: ^dui.UI, c: dui.Vec2, r, w: f32, color: dui.Color) {
	dui.draw_rect(ui, {c.x - r, c.y - r, 2 * r, 2 * r}, {}, r, color, w)
}

@(private = "file")
disc :: proc(ui: ^dui.UI, c: dui.Vec2, r: f32, color: dui.Color) {
	dui.draw_rect(ui, {c.x - r, c.y - r, 2 * r, 2 * r}, color, r)
}

@(private = "file")
arc :: proc(ui: ^dui.UI, c: dui.Vec2, r, a0, a1, w: f32, color: dui.Color) {
	steps :: 12
	prev := c + r * dui.Vec2{math.cos(a0), math.sin(a0)}
	for i in 1 ..= steps {
		a := a0 + (a1 - a0) * f32(i) / steps
		next := c + r * dui.Vec2{math.cos(a), math.sin(a)}
		line(ui, prev, next, w, color)
		prev = next
	}
}

@(private = "file")
draw_glyph :: proc(ui: ^dui.UI, rect: dui.Rect, g: ^Glyph_Draw) {
	col := g.color
	s := min(rect.w, rect.h)
	c := dui.rect_center(rect)
	t: f32 = 1.3

	switch g.glyph {
	case .Folder:
		w, h := s, s * 0.8
		x0, y0 := c.x - w / 2, c.y - h / 2
		poly(
			ui,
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
	case .File:
		w, h := s * 0.74, s
		x0, y0 := c.x - w / 2, c.y - h / 2
		poly(ui, {{x0, y0}, {x0 + w * 0.6, y0}, {x0 + w, y0 + h * 0.32}, {x0 + w, y0 + h}, {x0, y0 + h}}, t, col, true)
	case .Terminal:
		poly(ui, {{c.x - s * 0.42, c.y - s * 0.3}, {c.x - s * 0.12, c.y}, {c.x - s * 0.42, c.y + s * 0.3}}, t, col)
		line(ui, {c.x + s * 0.02, c.y + s * 0.32}, {c.x + s * 0.45, c.y + s * 0.32}, t, col)
	case .Pencil:
		a := dui.Vec2{c.x - s * 0.4, c.y + s * 0.4}
		b := dui.Vec2{c.x + s * 0.3, c.y - s * 0.3}
		poly(
			ui,
			{
				a,
				{a.x, a.y - s * 0.2},
				{b.x - s * 0.07, b.y - s * 0.07},
				{b.x + s * 0.13, b.y + s * 0.13},
				{a.x + s * 0.2, a.y},
			},
			t,
			col,
			true,
		)
	case .Branch:
		r := s * 0.14
		a := dui.Vec2{c.x - s * 0.24, c.y - s * 0.34}
		b := dui.Vec2{c.x - s * 0.24, c.y + s * 0.34}
		d := dui.Vec2{c.x + s * 0.28, c.y - s * 0.2}
		ring(ui, a, r, t, col)
		ring(ui, b, r, t, col)
		ring(ui, d, r, t, col)
		line(ui, {a.x, a.y + r}, {b.x, b.y - r}, t, col)
		poly(ui, {{d.x, d.y + r}, {d.x, c.y + s * 0.02}, {a.x + s * 0.02, b.y - r - s * 0.08}}, t, col)
	case .Gear:
		ring(ui, c, s * 0.24, 1.4, col)
		for i in 0 ..< 8 {
			a := f32(i) * math.PI / 4
			d := dui.Vec2{math.cos(a), math.sin(a)}
			line(ui, c + d * (s * 0.3), c + d * (s * 0.47), 2.2, col)
		}
		ring(ui, c, s * 0.37, 1.4, col)
	case .Lock, .Lock_Open:
		open := g.glyph == .Lock_Open
		body := dui.Rect{c.x - s * 0.36, c.y - s * 0.04, s * 0.72, s * 0.5}
		dui.draw_rect(ui, body, {}, 2, col, t)
		sc := dui.Vec2{c.x, c.y - s * 0.16}
		r := s * 0.2
		if open {
			sc.x += s * 0.3
		}
		arc(ui, sc, r, math.PI, 2 * math.PI, t, col)
		bottom := body.y
		if open {
			bottom = sc.y + s * 0.05
		}
		line(ui, {sc.x - r, sc.y}, {sc.x - r, bottom}, t, col)
		line(ui, {sc.x + r, sc.y}, {sc.x + r, body.y}, t, col)
	case .Monitor:
		dui.draw_rect(ui, {c.x - s / 2, c.y - s * 0.42, s, s * 0.64}, {}, 2, col, t)
		line(ui, {c.x - s * 0.22, c.y + s * 0.42}, {c.x + s * 0.22, c.y + s * 0.42}, t, col)
	case .Sidebar:
		r := dui.Rect{c.x - s / 2, c.y - s * 0.4, s, s * 0.8}
		dui.draw_rect(ui, r, {}, 3, col, t)
		line(ui, {r.x + s * 0.36, r.y}, {r.x + s * 0.36, r.y + r.h}, t, col)
	case .List:
		for i in 0 ..< 3 {
			y := c.y - s * 0.32 + f32(i) * s * 0.32
			disc(ui, {c.x - s * 0.4, y}, 1.1, col)
			line(ui, {c.x - s * 0.18, y}, {c.x + s * 0.45, y}, t, col)
		}
	case .Send:
		line(ui, {c.x, c.y + s * 0.45}, {c.x, c.y - s * 0.4}, 2, col)
		poly(ui, {{c.x - s * 0.38, c.y - s * 0.02}, {c.x, c.y - s * 0.42}, {c.x + s * 0.38, c.y - s * 0.02}}, 2, col)
	case .Stop:
		dui.draw_rect(ui, {c.x - s * 0.35, c.y - s * 0.35, s * 0.7, s * 0.7}, col, 2)
	case .Spinner:
		r := s * 0.4
		ring(ui, c, r, 1.6, dui.with_alpha(col, col.a / 5))
		a := f32(math.mod(ui.time * 2 * math.PI, 2 * math.PI))
		arc(ui, c, r, a, a + 1.75, 1.6, col)
	case .Ring:
		ring(ui, c, s * 0.24, 1.2, col)
	case .Dot:
		disc(ui, c, s * 0.25, col)
	case .Pulse:
		a := 0.4 + 0.6 * (0.5 + 0.5 * math.sin(f32(ui.time) * 5))
		disc(ui, c, s * 0.5, dui.with_alpha(col, u8(f32(col.a) * 0.18 * a)))
		disc(ui, c, s * 0.25, dui.with_alpha(col, u8(f32(col.a) * a)))
	case .Clock:
		ring(ui, c, s * 0.42, t, col)
		poly(ui, {{c.x, c.y - s * 0.24}, {c.x, c.y}, {c.x + s * 0.18, c.y + s * 0.12}}, t, col)
	case .Alert:
		poly(
			ui,
			{{c.x, c.y - s * 0.42}, {c.x + s * 0.46, c.y + s * 0.36}, {c.x - s * 0.46, c.y + s * 0.36}},
			t,
			col,
			true,
		)
		line(ui, {c.x, c.y - s * 0.1}, {c.x, c.y + s * 0.12}, t, col)
		disc(ui, {c.x, c.y + s * 0.25}, 0.9, col)
	case .Keyboard:
		dui.draw_rect(ui, {c.x - s * 0.5, c.y - s * 0.32, s, s * 0.64}, {}, 2.5, col, t)
		for i in 0 ..< 3 {
			disc(ui, {c.x - s * 0.26 + f32(i) * s * 0.26, c.y - s * 0.1}, 0.9, col)
		}
		line(ui, {c.x - s * 0.22, c.y + s * 0.14}, {c.x + s * 0.22, c.y + s * 0.14}, t, col)
	case .Corner_Down:
		poly(
			ui,
			{{c.x + s * 0.4, c.y - s * 0.38}, {c.x + s * 0.4, c.y + s * 0.1}, {c.x - s * 0.4, c.y + s * 0.1}},
			t,
			col,
		)
		poly(
			ui,
			{{c.x - s * 0.14, c.y - s * 0.16}, {c.x - s * 0.4, c.y + s * 0.1}, {c.x - s * 0.14, c.y + s * 0.36}},
			t,
			col,
		)
	}
}
