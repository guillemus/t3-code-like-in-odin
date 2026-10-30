package app

import "core:fmt"
import "core:math"
import "core:strings"
import rl "vendor:raylib"

BODY :: 14.0
BODY_LH :: 22.0
CODE :: 12.5
CODE_LH :: 19.0
GAP :: 20.0
SCROLL_SPEED :: 28.0

Style :: enum u8 {
	Normal,
	Bold,
	Italic,
	Code,
	Heading,
	Block,
	Number,
}

Frag :: struct {
	x, y, w, lh, size: f32,
	s, e:              int,
	style:             Style,
}

Box_Kind :: enum u8 {
	Code_Block,
	Bullet,
}

Block_Box :: struct {
	r:    rl.Rectangle,
	kind: Box_Kind,
}

Layout :: struct {
	frags:     [dynamic]Frag,
	boxes:     [dynamic]Block_Box,
	height:    f32,
	width:     f32,
	content_w: f32,
	text_len:  int,
	valid:     bool,
}

Token :: struct {
	s, e:  int,
	style: Style,
	space: bool,
}

style_font :: proc(st: Style) -> Font_Kind {
	switch st {
	case .Bold, .Heading:
		return .UI_Bold
	case .Code, .Block:
		return .Mono
	case .Normal, .Italic, .Number:
		return .UI
	}
	return .UI
}

push_frag :: proc(L: ^Layout, text: string, f: Frag) {
	if n := len(L.frags); n > 0 {
		last := &L.frags[n - 1]
		if last.y == f.y &&
		   last.style == f.style &&
		   f.style != .Code &&
		   last.e <= f.s &&
		   len(strings.trim_space(text[last.e:f.s])) == 0 {
			last.w = f.x + f.w - last.x
			last.e = f.e
			return
		}
	}
	append(&L.frags, f)
}

layout_inline :: proc(
	L: ^Layout,
	text: string,
	s, e: int,
	x0, y, width: f32,
	base: Style,
	size, lh: f32,
) -> f32 {
	toks := make([dynamic]Token, 0, 32, context.temp_allocator)
	bold := false
	i := s
	space := false
	for i < e {
		c := text[i]
		if c == ' ' || c == '\t' {
			space = true
			i += 1
			continue
		}
		if c == '*' && i + 1 < e && text[i + 1] == '*' {
			if bold || strings.index(text[i + 2:e], "**") >= 0 {
				bold = !bold
				i += 2
				continue
			}
		}
		if c == '`' {
			j := strings.index_byte(text[i + 1:e], '`')
			if j > 0 {
				append(&toks, Token{i + 1, i + 1 + j, .Code, space})
				space = false
				i = i + 2 + j
				continue
			}
		}
		j := i
		for j < e {
			cj := text[j]
			if cj == ' ' || cj == '\t' || cj == '`' do break
			if cj == '*' && j + 1 < e && text[j + 1] == '*' do break
			j += 1
		}
		if j == i do j = i + 1
		st := base
		if bold && base == .Normal do st = .Bold
		append(&toks, Token{i, j, st, space})
		space = false
		i = j
	}

	x := x0
	ly := y
	sp_w := measure(" ", size)
	for t in toks {
		font := style_font(t.style)
		tsize := t.style == .Code ? size * 0.88 : size
		pad: f32 = t.style == .Code ? 4 : 0
		w := measure(text[t.s:t.e], tsize, font)
		sp: f32 = t.space ? sp_w : 0
		if w + 2 * pad > width - x0 {
			cs := t.s
			for cs < t.e {
				if x > x0 {
					ly += lh
					x = x0
				}
				ce := fit_end(text, cs, t.e, tsize, width - x0 - 2 * pad, font)
				cw := measure(text[cs:ce], tsize, font)
				append(&L.frags, Frag{x + pad, ly, cw, lh, tsize, cs, ce, t.style})
				x += cw + 2 * pad
				cs = ce
			}
			continue
		}
		if x > x0 && x + sp + w + 2 * pad > width {
			ly += lh
			x = x0
			sp = 0
		}
		push_frag(L, text, Frag{x + sp + pad, ly, w, lh, tsize, t.s, t.e, t.style})
		x += sp + w + 2 * pad
		L.content_w = max(L.content_w, x)
	}
	return ly + lh
}

heading_level :: proc(t: string) -> int {
	n := 0
	for n < len(t) && n < 4 && t[n] == '#' do n += 1
	if n > 0 && n < 4 && n < len(t) && t[n] == ' ' do return n
	return 0
}

number_prefix :: proc(t: string) -> int {
	k := 0
	for k < len(t) && t[k] >= '0' && t[k] <= '9' do k += 1
	if k > 0 && k + 1 < len(t) && t[k] == '.' && t[k + 1] == ' ' do return k
	return 0
}

layout_markdown :: proc(L: ^Layout, text: string, width: f32) {
	clear(&L.frags)
	clear(&L.boxes)
	L.content_w = 0
	y: f32 = 0
	in_code := false
	code_y: f32 = 0
	i := 0
	n := len(text)
	for i <= n {
		j := strings.index_byte(text[i:], '\n')
		end := j < 0 ? n : i + j
		ln := text[i:end]
		t := strings.trim_left(ln, " \t")
		indent := len(ln) - len(t)
		ls := i + indent
		if strings.has_prefix(t, "```") {
			if !in_code {
				in_code = true
				if y > 0 do y += 4
				code_y = y
				y += 12
			} else {
				in_code = false
				y += 10
				append(&L.boxes, Block_Box{{0, code_y, width, y - code_y}, .Code_Block})
				y += 12
			}
		} else if in_code {
			ce := fit_end(text, i, end, CODE, width - 28, .Mono)
			append(
				&L.frags,
				Frag{14, y, measure(text[i:ce], CODE, .Mono), CODE_LH, CODE, i, ce, .Block},
			)
			y += CODE_LH
		} else if len(strings.trim_space(t)) == 0 {
			if y > 0 do y += 10
		} else if lvl := heading_level(t); lvl > 0 {
			size: f32 = lvl == 1 ? 20 : lvl == 2 ? 16.5 : 15
			if y > 0 do y += 8
			y = layout_inline(L, text, ls + lvl + 1, end, 0, y, width, .Heading, size, size * 1.5)
			y += 2
		} else if strings.has_prefix(t, "- ") ||
		   strings.has_prefix(t, "* ") ||
		   strings.has_prefix(t, "• ") {
			off := f32(indent / 2) * 18
			skip := strings.has_prefix(t, "• ") ? len("• ") : 2
			append(&L.boxes, Block_Box{{off + 6, y + BODY_LH / 2, 0, 0}, .Bullet})
			y = layout_inline(L, text, ls + skip, end, off + 20, y, width, .Normal, BODY, BODY_LH)
			y += 3
		} else if k := number_prefix(t); k > 0 {
			off := f32(indent / 2) * 18
			append(
				&L.frags,
				Frag {
					off + 2,
					y,
					measure(text[ls:ls + k + 1], BODY),
					BODY_LH,
					BODY,
					ls,
					ls + k + 1,
					.Number,
				},
			)
			y = layout_inline(L, text, ls + k + 2, end, off + 22, y, width, .Normal, BODY, BODY_LH)
			y += 3
		} else {
			y = layout_inline(L, text, ls, end, 0, y, width, .Normal, BODY, BODY_LH)
		}
		if j < 0 do break
		i = end + 1
	}
	if in_code {
		y += 10
		append(&L.boxes, Block_Box{{0, code_y, width, y - code_y}, .Code_Block})
	}
	L.height = y
}

layout_plain :: proc(L: ^Layout, text: string, width: f32) {
	clear(&L.frags)
	clear(&L.boxes)
	L.content_w = 0
	lines := wrap_lines(text, BODY, width)
	y: f32 = 0
	for l in lines {
		s := strings.trim_right_space(text[l.s:l.e])
		w := measure(s, BODY)
		append(&L.frags, Frag{0, y, w, BODY_LH, BODY, l.s, l.s + len(s), .Normal})
		L.content_w = max(L.content_w, w)
		y += BODY_LH
	}
	L.height = y
}

ensure_layout :: proc(m: ^Message, width: f32) {
	L := &m.layout
	if L.valid && L.width == width && L.text_len == len(m.text) do return
	text := string(m.text[:])
	if m.kind == .User do layout_plain(L, text, width)
	else do layout_markdown(L, text, width)
	L.width = width
	L.text_len = len(m.text)
	L.valid = true
}

draw_layout :: proc(L: ^Layout, text: string, ox, oy: f32, clip: rl.Rectangle) {
	for b in L.boxes {
		r := rl.Rectangle{ox + b.r.x, oy + b.r.y, b.r.width, b.r.height}
		switch b.kind {
		case .Code_Block:
			box(r, 8, C_CODE_BG, C_BORDER)
		case .Bullet:
			rl.DrawCircleV({r.x, r.y}, 2.2, C_MUTED)
		}
	}
	for f in L.frags {
		fy := oy + f.y
		if fy + f.lh < clip.y || fy > clip.y + clip.height do continue
		if f.e > len(text) do continue
		s := text[f.s:f.e]
		cy := fy + f.lh / 2
		switch f.style {
		case .Code:
			ch := f.size * 1.55
			rounded({ox + f.x - 4, cy - ch / 2, f.w + 8, ch}, 4, C_INLINE_CODE)
			draw_text(s, ox + f.x, cy, f.size, C_CODE_TEXT, .Mono)
		case .Block:
			draw_text(s, ox + f.x, cy, f.size, C_CODE_TEXT, .Mono)
		case .Bold, .Heading:
			draw_text(s, ox + f.x, cy, f.size, C_TEXT, .UI_Bold)
		case .Number:
			draw_text(s, ox + f.x, cy, f.size, C_MUTED)
		case .Normal, .Italic:
			draw_text(s, ox + f.x, cy, f.size, C_TEXT)
		}
	}
}

WORK_LABELS := [Work_Kind]string {
	.Command = "Ran command",
	.Edit    = "Edited file",
	.Read    = "Read file",
}

fmt_dur :: proc(d: f64) -> string {
	s := int(max(d, 0))
	if s < 60 do return fmt.tprintf("%ds", s)
	return fmt.tprintf("%dm %ds", s / 60, s % 60)
}

rel_time :: proc(t: f64) -> string {
	d := ui.wall - t
	if d < 60 do return "now"
	if d < 3600 do return fmt.tprintf("%dm", int(d / 60))
	if d < 86400 do return fmt.tprintf("%dh", int(d / 3600))
	return fmt.tprintf("%dd", int(d / 86400))
}

plural :: proc(n: int, word: string) -> string {
	return fmt.tprintf("%d %s%s", n, word, n == 1 ? "" : "s")
}

work_summary :: proc(m: ^Message) -> string {
	counts: [Work_Kind]int
	for e in m.work do counts[e.kind] += 1
	parts := make([dynamic]string, 0, 3, context.temp_allocator)
	if counts[.Command] > 0 do append(&parts, plural(counts[.Command], "command"))
	if counts[.Edit] > 0 do append(&parts, plural(counts[.Edit], "edit"))
	if counts[.Read] > 0 do append(&parts, plural(counts[.Read], "read"))
	return strings.join(parts[:], ", ", context.temp_allocator)
}

WORK_ROW :: 28.0

msg_height :: proc(m: ^Message, col_w: f32) -> f32 {
	switch m.kind {
	case .User:
		ensure_layout(m, col_w * 0.78 - 32)
		return m.layout.height + 20
	case .Assistant:
		ensure_layout(m, col_w)
		return max(m.layout.height, BODY_LH)
	case .Work:
		h: f32 = 28
		if m.expanded do h += 4 + f32(len(m.work)) * WORK_ROW + 10
		return h
	}
	return 0
}

draw_message :: proc(m: ^Message, x, y, w, h: f32, clip: rl.Rectangle) {
	text := string(m.text[:])
	switch m.kind {
	case .User:
		bw := min(w * 0.78, m.layout.content_w + 32)
		bx := x + w - bw
		box({bx, y, bw, h}, 16, C_BUBBLE, C_BORDER)
		draw_layout(&m.layout, text, bx + 16, y + 10, clip)
	case .Assistant:
		draw_layout(&m.layout, text, x, y, clip)
	case .Work:
		draw_work(m, x, y, w)
	}
}

draw_work :: proc(m: ^Message, x, y, w: f32) {
	hr := rl.Rectangle{x - 8, y, w + 16, 28}
	h := hover(hr) && len(m.work) > 0
	if h do ui.cursor = .POINTING_HAND
	if h && ui.pressed do m.expanded = !m.expanded
	cy := y + 14
	if m.live {
		icon_spinner({x + 6, cy}, 5, C_ACCENT)
	} else {
		icon_chevron({x + 6, cy}, 8, m.expanded ? .Down : .Right, h ? C_TEXT_DIM : C_MUTED)
	}
	label :=
		m.live ? fmt.tprintf("Working for %s", fmt_dur(ui.time - m.started)) : fmt.tprintf("Worked for %s", fmt_dur(m.duration))
	tx := draw_text(label, x + 20, cy, 13, h ? C_TEXT : C_TEXT_DIM)
	if len(m.work) > 0 {
		tx = draw_text(" · ", tx + 2, cy, 13, C_FAINT)
		draw_text(work_summary(m), tx + 2, cy, 13, C_MUTED)
	}
	if !m.expanded do return
	br := rl.Rectangle{x, y + 32, w, f32(len(m.work)) * WORK_ROW + 10}
	box(br, 10, C_SIDEBAR, C_BORDER)
	for e, i in m.work {
		ey := br.y + 5 + f32(i) * WORK_ROW + WORK_ROW / 2
		ic := rl.Vector2{br.x + 20, ey}
		switch e.kind {
		case .Command:
			icon_terminal(ic, 11, C_MUTED)
		case .Edit:
			icon_pencil(ic, 12, C_MUTED)
		case .Read:
			icon_file(ic, 12, C_MUTED)
		}
		lx := draw_text(WORK_LABELS[e.kind], br.x + 36, ey, 13, C_TEXT_DIM)
		avail := br.x + br.width - 14 - (lx + 10)
		draw_text(truncate(e.detail, 12, avail, .Mono), lx + 10, ey, 12, C_MUTED, .Mono)
	}
}

draw_timeline :: proc(t: ^Thread, r: rl.Rectangle) {
	col_w := min(COL_MAX, r.width - 48)
	col_x := math.round(r.x + (r.width - col_w) / 2)
	if len(t.messages) == 0 {
		cy := r.y + r.height * 0.45
		draw_text_center(
			fmt.tprintf("What should we build in %s?", t.project.name),
			r.x + r.width / 2,
			cy,
			22,
			C_TEXT,
		)
		draw_text_center(
			"Describe a task below. ⌘N starts another thread, ⌘B toggles the sidebar.",
			r.x + r.width / 2,
			cy + 34,
			13,
			C_MUTED,
		)
		return
	}
	total: f32 = 28
	for m in t.messages do total += msg_height(m, col_w) + GAP
	show_working := t.status == .Running && (t.sim.work == nil || !t.sim.work.live)
	if show_working do total += 28
	total += 16
	max_s := max(0, total - r.height)
	if hover(r) && ui.wheel.y != 0 {
		t.scroll_target -= ui.wheel.y * SCROLL_SPEED
		t.stick = t.scroll_target >= max_s - 1
	}
	if t.stick do t.scroll_target = max_s
	t.scroll_target = clamp(t.scroll_target, 0, max_s)
	if t.snap {
		t.scroll = t.scroll_target
		t.snap = false
	}
	approach(&t.scroll, t.scroll_target, 18)
	if abs(t.scroll - t.scroll_target) < 0.3 do t.scroll = t.scroll_target
	t.scroll = clamp(t.scroll, 0, max_s)

	clip_begin(r)
	y := r.y + 28 - t.scroll
	for m in t.messages {
		h := msg_height(m, col_w)
		if y + h > r.y - 40 && y < r.y + r.height + 40 do draw_message(m, col_x, math.round(y), col_w, h, r)
		y += h + GAP
	}
	if show_working {
		cy := y + 12
		icon_spinner({col_x + 6, cy}, 5, C_ACCENT)
		dots := int(ui.time * 3) % 4
		draw_text(
			fmt.tprintf(
				"Working%s %s",
				strings.repeat(".", dots, context.temp_allocator),
				fmt_dur(ui.time - t.sim.started),
			),
			col_x + 20,
			cy,
			13,
			C_MUTED,
		)
	}
	if max_s > 0 && hover(r) {
		bar_h := max(32, r.height * r.height / total)
		bar_y := r.y + (r.height - bar_h) * (t.scroll / max_s)
		rounded({r.x + r.width - 8, bar_y, 4, bar_h}, 2, rl.ColorAlpha(C_TEXT, 0.15))
	}
	clip_end()
	fade := rl.Color{C_BG.r, C_BG.g, C_BG.b, 0}
	rl.DrawRectangleGradientV(i32(r.x), i32(r.y + r.height - 20), i32(r.width), 20, fade, C_BG)
}

diff_totals :: proc(t: ^Thread) -> (adds, dels: int) {
	for d in t.diffs {
		adds += d.adds
		dels += d.dels
	}
	return
}

draw_header :: proc(t: ^Thread, r: rl.Rectangle) {
	fill(r, C_BG)
	hline(r.x, r.x + r.width, r.y + r.height - 1, C_BORDER)
	cy := r.y + r.height / 2
	x := r.x + 18
	if !app.sidebar_open {
		b := rl.Rectangle{x - 6, cy - 14, 28, 28}
		h, p := ghost_button(b)
		icon_sidebar({b.x + 14, cy}, 14, h ? C_TEXT : C_MUTED)
		if p do app.sidebar_open = true
		x += 32
	}

	rx := r.x + r.width - 14
	label := "Commit & push"
	gw := measure(label, 13) + 40
	gb := rl.Rectangle{rx - gw, cy - 15, gw, 30}
	gh := hover(gb)
	box(gb, 8, gh ? C_HOVER : C_CARD, C_BORDER)
	icon_branch({gb.x + 16, cy}, 13, C_TEXT_DIM)
	draw_text(label, gb.x + 28, cy, 13, C_TEXT)
	if gh do ui.cursor = .POINTING_HAND
	if gh && ui.pressed {
		if len(t.diffs) == 0 {
			toast("Nothing to commit")
		} else {
			toast(fmt.tprintf("Committed %s and pushed to main", plural(len(t.diffs), "file")))
			clear(&t.diffs)
		}
	}
	rx = gb.x - 8

	adds, dels := diff_totals(t)
	has := len(t.diffs) > 0
	dw := measure("Diff", 13) + 28
	if has do dw += measure(fmt.tprintf("+%d −%d", adds, dels), 12, .Mono) + 8
	db := rl.Rectangle{rx - dw, cy - 15, dw, 30}
	dh := hover(db)
	active := app.diff_open
	box(db, 8, active ? C_SELECTED : dh ? C_HOVER : C_CARD, active ? C_BORDER_HI : C_BORDER)
	dx := draw_text("Diff", db.x + 14, cy, 13, active ? C_TEXT : C_TEXT_DIM)
	if has {
		dx = draw_text(fmt.tprintf("+%d", adds), dx + 8, cy, 12, C_GREEN, .Mono)
		draw_text(fmt.tprintf("−%d", dels), dx + 6, cy, 12, C_RED, .Mono)
	}
	if dh do ui.cursor = .POINTING_HAND
	if dh && ui.pressed do app.diff_open = !app.diff_open
	rx = db.x - 12

	if t.status == .Running {
		sw := measure("Working", 12) + 26
		sr := rl.Rectangle{rx - sw, cy - 11, sw, 22}
		rounded(sr, 11, rl.ColorAlpha(C_ACCENT, 0.12))
		a := 0.55 + 0.45 * math.sin(f32(ui.time) * 5)
		rl.DrawCircleV({sr.x + 11, cy}, 3, rl.ColorAlpha(C_ACCENT, a))
		draw_text("Working", sr.x + 19, cy, 12, C_ACCENT)
		rx = sr.x - 10
	}

	chip_w := measure(t.project.name, 12) + 30
	avail := rx - x - chip_w - 12
	title := truncate(t.title, 14, avail, .UI_Bold)
	tx := draw_text(title, x, cy, 14, C_TEXT, .UI_Bold)
	if avail > 40 {
		cr := rl.Rectangle{tx + 10, cy - 11, chip_w, 22}
		box(cr, 6, C_BG, C_BORDER)
		icon_folder({cr.x + 12, cy}, 11, C_MUTED)
		draw_text(t.project.name, cr.x + 22, cy, 12, C_MUTED)
	}
}
