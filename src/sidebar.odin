package app

import "core:math"
import "core:strings"
import rl "vendor:raylib"

SIDEBAR_MIN :: 200.0
SIDEBAR_MAX :: 420.0

thread_matches :: proc(t: ^Thread, q: string) -> bool {
	if len(q) == 0 do return true
	return strings.contains(strings.to_lower(t.title, context.temp_allocator), q)
}

status_color :: proc(s: Status) -> rl.Color {
	switch s {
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

draw_search :: proc(r: rl.Rectangle) {
	f := &app.search
	focused := ui.focus == f
	box(r, 8, C_BG, focused ? C_BORDER_HI : C_BORDER)
	cy := r.y + r.height / 2
	icon_search({r.x + 15, cy}, 11, C_MUTED)
	if len(f.buf) > 0 {
		xr := rl.Rectangle{r.x + r.width - 26, cy - 9, 18, 18}
		xh, xp := ghost_button(xr, false, 9)
		icon_x({xr.x + 9, cy}, 7, xh ? C_TEXT : C_MUTED)
		if xp {
			tf_set(f, "")
			ui.pressed = false
		}
	}
	text := tf_text(f)
	tr := rl.Rectangle{r.x + 28, r.y, r.width - 36 - (len(text) > 0 ? 18 : 0), r.height}
	lines := make([]Line, 1, context.temp_allocator)
	lines[0] = {0, len(text)}
	cx := measure(text[:f.cursor], 13)
	if cx - f.scroll_x > tr.width - 2 do f.scroll_x = cx - tr.width + 2
	if cx - f.scroll_x < 0 do f.scroll_x = cx
	origin := rl.Vector2{tr.x - f.scroll_x, r.y + (r.height - 20) / 2}
	tf_mouse(f, {r.x, r.y, tr.x + tr.width - r.x, r.height}, lines, origin, 20, 13, .UI)
	if len(text) == 0 do draw_text("Search threads", tr.x, cy, 13, C_FAINT)
	clip_begin({tr.x - 1, r.y, tr.width + 3, r.height})
	tf_draw(f, lines, origin, 20, 13, .UI, tr, focused)
	clip_end()
}

draw_sidebar :: proc(r: rl.Rectangle) {
	fill(r, C_SIDEBAR)
	vline(r.x + r.width - 1, r.y, r.y + r.height, C_BORDER)
	px := r.x + 10
	pw := r.width - 20

	hy := r.y + HEADER_H / 2
	draw_text("T3 Code", px + 6, hy, 15, C_TEXT, .UI_Bold)
	bx := px + 6 + measure("T3 Code", 15, .UI_Bold) + 8
	bw := measure("ALPHA", 9.5, .UI_Bold) + 10
	box({bx, hy - 8, bw, 16}, 4, C_CARD, C_BORDER)
	draw_text("ALPHA", bx + 5, hy, 9.5, C_MUTED, .UI_Bold)
	tb := rl.Rectangle{px + pw - 28, hy - 14, 28, 28}
	th, tp := ghost_button(tb)
	icon_sidebar({tb.x + 14, hy}, 14, th ? C_TEXT : C_MUTED)
	if tp do app.sidebar_open = false

	y := r.y + HEADER_H + 2
	nb := rl.Rectangle{px, y, pw, 32}
	nh := hover(nb)
	box(nb, 8, nh ? C_HOVER : C_CARD, C_BORDER)
	icon_plus({nb.x + 16, nb.y + 16}, 10, C_TEXT_DIM)
	draw_text("New thread", nb.x + 30, nb.y + 16, 13, C_TEXT)
	draw_text_right("⌘N", nb.x + nb.width - 12, nb.y + 16, 12, C_FAINT)
	if nh do ui.cursor = .POINTING_HAND
	if nh && ui.pressed do new_thread(app.selected.project)
	y += 40

	draw_search({px, y, pw, 30})
	y += 44

	draw_text("PROJECTS", px + 6, y, 10.5, C_FAINT, .UI_Bold)
	ab := rl.Rectangle{px + pw - 24, y - 10, 20, 20}
	ah, ap := ghost_button(ab, false, 5)
	icon_plus({ab.x + 10, y}, 9, ah ? C_TEXT : C_FAINT)
	if ap do toast("Add project: pick a folder (not implemented)")
	y += 14

	foot_h: f32 = 50
	list := rl.Rectangle{r.x, y, r.width, r.y + r.height - foot_h - y}
	q := strings.to_lower(strings.trim_space(tf_text(&app.search)), context.temp_allocator)

	content: f32 = 0
	for p in app.projects {
		n := 0
		for t in p.threads do if thread_matches(t, q) do n += 1
		if len(q) > 0 && n == 0 do continue
		content += 30
		if p.expanded || len(q) > 0 do content += f32(n) * 30
		content += 4
	}
	max_s := max(0, content + 8 - list.height)
	if hover(list) && ui.wheel.y != 0 do app.sb_scroll -= ui.wheel.y * SCROLL_SPEED
	app.sb_scroll = clamp(app.sb_scroll, 0, max_s)

	clip_begin(list)
	cy := list.y + 4 - app.sb_scroll
	for p in app.projects {
		n := 0
		for t in p.threads do if thread_matches(t, q) do n += 1
		if len(q) > 0 && n == 0 do continue
		open := p.expanded || len(q) > 0
		row := rl.Rectangle{px, cy, pw, 28}
		h := hover(row)
		if h do rounded(row, 7, C_HOVER)
		mid := row.y + 14
		icon_chevron({row.x + 11, mid}, 7, open ? .Down : .Right, C_FAINT, 1.3)
		icon_folder({row.x + 27, mid}, 12, C_MUTED)
		name_w := pw - 40 - (h ? 28 : 0)
		draw_text(truncate(p.name, 13, name_w), row.x + 39, mid, 13, C_TEXT_DIM)
		plus_hit := false
		if h {
			pb := rl.Rectangle{row.x + row.width - 26, row.y + 4, 20, 20}
			ph, pp := ghost_button(pb, false, 5)
			if ph do rounded(pb, 5, C_SELECTED)
			icon_plus({pb.x + 10, pb.y + 10}, 9, ph ? C_TEXT : C_MUTED)
			if pp {
				new_thread(p)
				plus_hit = true
			}
			ui.cursor = .POINTING_HAND
		}
		if h && ui.pressed && !plus_hit do p.expanded = !p.expanded
		cy += 30
		if open {
			for t in p.threads {
				if !thread_matches(t, q) do continue
				tr := rl.Rectangle{px, cy, pw, 28}
				sel := t == app.selected
				thv := hover(tr)
				if sel do rounded(tr, 7, C_SELECTED)
				else if thv do rounded(tr, 7, C_HOVER)
				tm := tr.y + 14
				col := status_color(t.status)
				if t.status == .Running {
					a := 0.4 + 0.6 * (0.5 + 0.5 * math.sin(f32(ui.time) * 5))
					rl.DrawCircleV({tr.x + 27, tm}, 6, rl.ColorAlpha(col, 0.18 * a))
					rl.DrawCircleV({tr.x + 27, tm}, 3, rl.ColorAlpha(col, a))
				} else if t.status == .Idle {
					ring({tr.x + 27, tm}, 2.6, 1.2, col)
				} else {
					rl.DrawCircleV({tr.x + 27, tm}, 3, col)
				}
				time_s := t.status == .Running ? "" : rel_time(t.updated)
				tw := measure(time_s, 11.5)
				draw_text_right(time_s, tr.x + tr.width - 10, tm, 11.5, C_FAINT)
				avail := tr.width - 40 - tw - 16
				draw_text(
					truncate(t.title, 13, avail),
					tr.x + 39,
					tm,
					13,
					sel ? C_TEXT : thv ? C_TEXT : C_TEXT_DIM,
				)
				if thv do ui.cursor = .POINTING_HAND
				if thv && ui.pressed do select_thread(t)
				cy += 30
			}
		}
		cy += 4
	}
	clip_end()
	if app.sb_scroll > 0 {
		top := rl.Color{C_SIDEBAR.r, C_SIDEBAR.g, C_SIDEBAR.b, 0}
		rl.DrawRectangleGradientV(
			i32(list.x),
			i32(list.y),
			i32(list.width - 1),
			14,
			C_SIDEBAR,
			top,
		)
	}

	fy := r.y + r.height - foot_h
	hline(r.x, r.x + r.width - 1, fy, C_BORDER)
	sr := rl.Rectangle{px, fy + 9, pw, 32}
	sh, sp := ghost_button(sr, false, 7)
	icon_gear({sr.x + 16, sr.y + 16}, 14, sh ? C_TEXT : C_MUTED)
	draw_text("Settings", sr.x + 30, sr.y + 16, 13, sh ? C_TEXT : C_TEXT_DIM)
	if sp do toast("Settings panel coming soon")

	edge := rl.Rectangle{r.x + r.width - 3, r.y, 6, r.height}
	if hover(edge) {
		ui.cursor = .RESIZE_EW
		if ui.pressed do ui.drag = .Sidebar
	}
	if ui.drag == .Sidebar {
		app.sidebar_w = clamp(ui.mouse.x - r.x, SIDEBAR_MIN, SIDEBAR_MAX)
		vline(r.x + r.width - 1, r.y, r.y + r.height, C_ACCENT)
	}
}
