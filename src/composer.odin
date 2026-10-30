package app

import "core:math"
import "core:strings"
import "core:unicode/utf8"
import rl "vendor:raylib"

Text_Field :: struct {
	buf:       [dynamic]u8,
	cursor:    int,
	anchor:    int,
	multiline: bool,
	blink:     f64,
	pref_x:    f32,
	scroll_x:  f32,
	scroll_y:  f32,
	word_drag: bool,
}

COMPOSER_LH :: 22.0
TOOLBAR_H :: 42.0
COMPOSER_PAD_T :: 14.0
PLACEHOLDER :: "Ask anything, @tag files/folders, or use / to show available commands"

tf_text :: proc(f: ^Text_Field) -> string {
	return string(f.buf[:])
}

tf_sel :: proc(f: ^Text_Field) -> (int, int) {
	return min(f.cursor, f.anchor), max(f.cursor, f.anchor)
}

tf_set :: proc(f: ^Text_Field, s: string) {
	clear(&f.buf)
	append(&f.buf, s)
	f.cursor = len(f.buf)
	f.anchor = f.cursor
	f.pref_x = -1
}

tf_delete_sel :: proc(f: ^Text_Field) -> bool {
	lo, hi := tf_sel(f)
	if lo == hi do return false
	remove_range(&f.buf, lo, hi)
	f.cursor = lo
	f.anchor = lo
	return true
}

tf_insert :: proc(f: ^Text_Field, s: string) {
	tf_delete_sel(f)
	inject_at_elems(&f.buf, f.cursor, ..transmute([]u8)s)
	f.cursor += len(s)
	f.anchor = f.cursor
	f.pref_x = -1
}

tf_move :: proc(f: ^Text_Field, to: int, extend: bool) {
	f.cursor = to
	if !extend do f.anchor = to
	f.pref_x = -1
}

prev_rune :: proc(s: string, i: int) -> int {
	if i <= 0 do return 0
	j := i - 1
	for j > 0 && !utf8.rune_start(s[j]) do j -= 1
	return j
}

next_rune :: proc(s: string, i: int) -> int {
	if i >= len(s) do return len(s)
	_, n := utf8.decode_rune_in_string(s[i:])
	return i + n
}

is_word_byte :: proc(c: u8) -> bool {
	return(
		c != ' ' &&
		c != '\n' &&
		c != '\t' &&
		c != '.' &&
		c != ',' &&
		c != '/' &&
		c != '(' &&
		c != ')' \
	)
}

word_left :: proc(s: string, i: int) -> int {
	j := i
	for j > 0 && !is_word_byte(s[j - 1]) do j -= 1
	for j > 0 && is_word_byte(s[j - 1]) do j -= 1
	return j
}

word_right :: proc(s: string, i: int) -> int {
	j := i
	for j < len(s) && !is_word_byte(s[j]) do j += 1
	for j < len(s) && is_word_byte(s[j]) do j += 1
	return j
}

line_home :: proc(s: string, i: int) -> int {
	j := i
	for j > 0 && s[j - 1] != '\n' do j -= 1
	return j
}

line_end :: proc(s: string, i: int) -> int {
	j := i
	for j < len(s) && s[j] != '\n' do j += 1
	return j
}

line_of :: proc(lines: []Line, idx: int) -> int {
	li := 0
	for l, k in lines do if l.s <= idx do li = k
	return li
}

index_at_x :: proc(text: string, l: Line, x, size: f32, kind: Font_Kind) -> int {
	e := get_font(kind, size)
	acc: f32 = 0
	for r, i in text[l.s:l.e] {
		w := glyph_adv(e, glyph_idx(e, r)) / ui.dpi
		if x < acc + w / 2 do return l.s + i
		acc += w
	}
	if l.e < len(text) && text[l.e] != '\n' && l.e > l.s && text[l.e - 1] == ' ' do return l.e - 1
	return l.e
}

key_rep :: proc(k: rl.KeyboardKey) -> bool {
	return rl.IsKeyPressed(k) || rl.IsKeyPressedRepeat(k)
}

tf_keys :: proc(f: ^Text_Field, lines: []Line, size: f32, kind: Font_Kind) -> (submit: bool) {
	changed := false
	typed := false
	for r in ui.chars {
		if r == '\n' || r == '\r' || r == '\t' do continue
		buf, n := utf8.encode_rune(r)
		tf_insert(f, string(buf[:n]))
		changed = true
		typed = true
	}
	sh := ui.shift
	text := tf_text(f)
	if key_rep(.LEFT) {
		lo, hi := tf_sel(f)
		if lo != hi && !sh do tf_move(f, lo, false)
		else if ui.cmd do tf_move(f, line_home(text, f.cursor), sh)
		else if ui.alt do tf_move(f, word_left(text, f.cursor), sh)
		else do tf_move(f, prev_rune(text, f.cursor), sh)
		changed = true
	}
	if key_rep(.RIGHT) {
		lo, hi := tf_sel(f)
		if lo != hi && !sh do tf_move(f, hi, false)
		else if ui.cmd do tf_move(f, line_end(text, f.cursor), sh)
		else if ui.alt do tf_move(f, word_right(text, f.cursor), sh)
		else do tf_move(f, next_rune(text, f.cursor), sh)
		changed = true
	}
	up := key_rep(.UP)
	down := key_rep(.DOWN)
	if f.multiline && !typed && (up || down) && len(lines) > 0 {
		if ui.cmd {
			f.cursor = up ? 0 : len(text)
			if !sh do f.anchor = f.cursor
		} else {
			li := line_of(lines, f.cursor)
			l := lines[li]
			c := clamp(f.cursor, l.s, l.e)
			x := f.pref_x >= 0 ? f.pref_x : measure(text[l.s:c], size, kind)
			to: int
			if up do to = li == 0 ? 0 : index_at_x(text, lines[li - 1], x, size, kind)
			else do to = li == len(lines) - 1 ? len(text) : index_at_x(text, lines[li + 1], x, size, kind)
			f.cursor = to
			if !sh do f.anchor = to
			f.pref_x = x
		}
		changed = true
	}
	if key_rep(.HOME) {
		tf_move(f, line_home(text, f.cursor), sh)
		changed = true
	}
	if key_rep(.END) {
		tf_move(f, line_end(text, f.cursor), sh)
		changed = true
	}
	if key_rep(.BACKSPACE) {
		text = tf_text(f)
		if !tf_delete_sel(f) {
			from :=
				ui.cmd ? line_home(text, f.cursor) : ui.alt ? word_left(text, f.cursor) : prev_rune(text, f.cursor)
			if from == f.cursor && ui.cmd do from = prev_rune(text, f.cursor)
			if from < f.cursor {
				remove_range(&f.buf, from, f.cursor)
				f.cursor = from
				f.anchor = from
			}
		}
		f.pref_x = -1
		changed = true
	}
	if key_rep(.DELETE) {
		text = tf_text(f)
		if !tf_delete_sel(f) {
			to := ui.alt ? word_right(text, f.cursor) : next_rune(text, f.cursor)
			if to > f.cursor do remove_range(&f.buf, f.cursor, to)
		}
		f.pref_x = -1
		changed = true
	}
	if ui.cmd && rl.IsKeyPressed(.A) {
		f.anchor = 0
		f.cursor = len(f.buf)
		changed = true
	}
	if ui.cmd && (rl.IsKeyPressed(.C) || rl.IsKeyPressed(.X)) {
		lo, hi := tf_sel(f)
		if lo != hi {
			rl.SetClipboardText(
				strings.clone_to_cstring(tf_text(f)[lo:hi], context.temp_allocator),
			)
			if rl.IsKeyPressed(.X) do tf_delete_sel(f)
			changed = true
		}
	}
	if ui.cmd && key_rep(.V) {
		if c := rl.GetClipboardText(); c != nil {
			s, _ := strings.replace_all(string(c), "\r", "", context.temp_allocator)
			if !f.multiline do s, _ = strings.replace_all(s, "\n", " ", context.temp_allocator)
			tf_insert(f, s)
			changed = true
		}
	}
	if rl.IsKeyPressed(.ENTER) || rl.IsKeyPressed(.KP_ENTER) {
		if f.multiline && sh do tf_insert(f, "\n")
		else do submit = true
		changed = true
	} else if f.multiline && sh && rl.IsKeyPressedRepeat(.ENTER) {
		tf_insert(f, "\n")
		changed = true
	}
	f.cursor = clamp(f.cursor, 0, len(f.buf))
	f.anchor = clamp(f.anchor, 0, len(f.buf))
	if changed do f.blink = ui.time
	return
}

tf_hit :: proc(
	f: ^Text_Field,
	lines: []Line,
	origin: rl.Vector2,
	lh, size: f32,
	kind: Font_Kind,
) -> int {
	li := clamp(int(math.floor((ui.mouse.y - origin.y) / lh)), 0, len(lines) - 1)
	return index_at_x(tf_text(f), lines[li], ui.mouse.x - origin.x, size, kind)
}

tf_mouse :: proc(
	f: ^Text_Field,
	area: rl.Rectangle,
	lines: []Line,
	origin: rl.Vector2,
	lh, size: f32,
	kind: Font_Kind,
) {
	if hover(area) do ui.cursor = .IBEAM
	if clicked(area) {
		ui.focus = f
		idx := tf_hit(f, lines, origin, lh, size, kind)
		text := tf_text(f)
		if ui.double {
			f.anchor = word_left(text, min(idx + 1, len(text)))
			f.cursor = word_right(text, idx)
			f.word_drag = true
		} else {
			f.cursor = idx
			if !ui.shift do f.anchor = idx
			f.word_drag = false
		}
		f.pref_x = -1
		f.blink = ui.time
		ui.drag = .Text
		ui.drag_field = f
	} else if ui.drag == .Text && ui.drag_field == f && ui.down && !f.word_drag {
		f.cursor = tf_hit(f, lines, origin, lh, size, kind)
	}
}

tf_draw :: proc(
	f: ^Text_Field,
	lines: []Line,
	origin: rl.Vector2,
	lh, size: f32,
	kind: Font_Kind,
	clip: rl.Rectangle,
	focused: bool,
) {
	text := tf_text(f)
	lo, hi := tf_sel(f)
	for l, k in lines {
		ly := origin.y + f32(k) * lh
		if ly + lh < clip.y || ly > clip.y + clip.height do continue
		if lo != hi && focused {
			a := max(lo, l.s)
			b := min(hi, l.e)
			if a <= b && (a < b || hi > l.e) {
				xa := origin.x + measure(text[l.s:a], size, kind)
				xb := origin.x + measure(text[l.s:b], size, kind)
				if hi > l.e && l.e < len(text) && text[l.e] == '\n' do xb += 5
				rl.DrawRectangleRec({xa, ly + 2, xb - xa, lh - 4}, C_SELECTION)
			}
		}
		draw_text(text[l.s:l.e], origin.x, ly + lh / 2, size, C_TEXT, kind)
	}
	if focused && math.mod(ui.time - f.blink, 1.06) < 0.6 {
		li := line_of(lines, f.cursor)
		l := lines[li]
		cx := origin.x + measure(text[l.s:clamp(f.cursor, l.s, l.e)], size, kind)
		cy := origin.y + f32(li) * lh
		rl.DrawRectangleRec({snap(cx), cy + 3, 1.5, lh - 6}, C_TEXT)
	}
}

Composer_Layout :: struct {
	lines:  []Line,
	text_h: f32,
	vis_h:  f32,
	card_h: f32,
}

composer_lines :: proc(cw: f32) -> []Line {
	return wrap_lines(tf_text(&app.composer.field), BODY, cw - 34)
}

composer_layout :: proc(cw: f32) -> Composer_Layout {
	L: Composer_Layout
	L.lines = composer_lines(cw)
	L.text_h = f32(len(L.lines)) * COMPOSER_LH
	L.vis_h = clamp(L.text_h, COMPOSER_LH * 2, 220)
	L.card_h = COMPOSER_PAD_T + L.vis_h + 4 + TOOLBAR_H
	return L
}

toolbar_button :: proc(
	x, cy: f32,
	label: string,
	color: rl.Color,
	icon_w: f32,
	chevron := false,
) -> (
	r: rl.Rectangle,
	hovered, pressed: bool,
) {
	w := measure(label, 13) + 20 + icon_w + (chevron ? 16 : 0)
	r = {x, cy - 14, w, 28}
	hovered, pressed = ghost_button(r)
	draw_text(label, x + 10 + icon_w, cy, 13, hovered ? C_TEXT : color)
	if chevron do icon_chevron({r.x + r.width - 13, cy + 1}, 7, .Down, C_MUTED, 1.3)
	return
}

draw_composer :: proc(t: ^Thread, L: Composer_Layout, card: rl.Rectangle) {
	c := &app.composer
	f := &c.field
	focused := ui.focus == f
	shadow(card, 16)
	box(card, 16, C_CARD, focused ? C_BORDER_HI : C_BORDER)

	text_r := rl.Rectangle{card.x + 16, card.y + COMPOSER_PAD_T, card.width - 34, L.vis_h}
	text := tf_text(f)
	if focused && len(L.lines) > 0 {
		li := line_of(L.lines, f.cursor)
		ly := f32(li) * COMPOSER_LH
		if ly < f.scroll_y do f.scroll_y = ly
		if ly + COMPOSER_LH > f.scroll_y + L.vis_h do f.scroll_y = ly + COMPOSER_LH - L.vis_h
	}
	if hover(text_r) && ui.wheel.y != 0 do f.scroll_y -= ui.wheel.y * SCROLL_SPEED
	f.scroll_y = clamp(f.scroll_y, 0, max(0, L.text_h - L.vis_h))
	origin := rl.Vector2{text_r.x, text_r.y - f.scroll_y}
	click_r := rl.Rectangle{card.x, card.y, card.width, card.height - TOOLBAR_H}
	tf_mouse(f, click_r, L.lines, origin, COMPOSER_LH, BODY, .UI)
	if len(text) == 0 {
		draw_text(
			truncate(PLACEHOLDER, BODY, text_r.width),
			text_r.x,
			text_r.y + COMPOSER_LH / 2,
			BODY,
			C_FAINT,
		)
	}
	clip_begin({text_r.x - 2, text_r.y, text_r.width + 6, text_r.height})
	tf_draw(f, L.lines, origin, COMPOSER_LH, BODY, .UI, text_r, focused)
	clip_end()

	cy := card.y + card.height - TOOLBAR_H / 2 - 2
	x := card.x + 8
	mr, _, mp := toolbar_button(x, cy, MODELS[c.model], C_TEXT_DIM, 0, true)
	c.model_btn = mr
	if mp do c.model_open = !c.model_open
	x = mr.x + mr.width + 4
	vline(x, cy - 8, cy + 8, C_BORDER)
	x += 5

	mode := c.plan ? "Plan" : "Build"
	br, bh, bp := toolbar_button(x, cy, mode, c.plan ? C_ACCENT : C_TEXT_DIM, 18)
	if c.plan do icon_list({br.x + 17, cy}, 11, c.plan ? C_ACCENT : C_MUTED)
	else do icon_pencil({br.x + 17, cy}, 11, bh ? C_TEXT : C_MUTED)
	if bp do c.plan = !c.plan
	x = br.x + br.width + 4
	vline(x, cy - 8, cy + 8, C_BORDER)
	x += 5

	access := c.full_access ? "Full access" : "Supervised"
	ar, ah, ap := toolbar_button(x, cy, access, c.full_access ? C_TEXT_DIM : C_MUTED, 18)
	icon_lock(
		{ar.x + 17, cy + 1},
		11,
		c.full_access ? C_AMBER : ah ? C_TEXT : C_MUTED,
		c.full_access,
	)
	if ap do c.full_access = !c.full_access

	sc := rl.Vector2{card.x + card.width - 26, cy}
	sr := rl.Rectangle{sc.x - 15, sc.y - 15, 30, 30}
	sh := hover(sr)
	running := t.status == .Running
	can_send := len(strings.trim_space(text)) > 0 && !running
	if running {
		rl.DrawCircleV(sc, 15, sh ? C_TEXT_DIM : C_TEXT)
		rounded({sc.x - 5, sc.y - 5, 10, 10}, 2, C_BG)
	} else if can_send {
		rl.DrawCircleV(sc, 15, sh ? C_TEXT_DIM : C_TEXT)
		icon_send(sc, 13, C_BG)
	} else {
		rl.DrawCircleV(sc, 15, C_SELECTED)
		icon_send(sc, 13, C_FAINT)
	}
	if sh && (running || can_send) do ui.cursor = .POINTING_HAND
	if sh && ui.pressed {
		if running do stop_sim(t)
		else if can_send do composer_send(t)
	}

	uy := card.y + card.height + 17
	lx := card.x + 2
	env := c.worktree ? "Worktree" : "Local"
	er, eh, ep := toolbar_button(lx - 8, uy, env, C_MUTED, 18, true)
	icon_monitor({er.x + 17, uy}, 11, eh ? C_TEXT : C_MUTED)
	if ep do c.worktree = !c.worktree

	bw := measure("main", 13) + 20 + 18 + 16
	rr, rh, rp := toolbar_button(card.x + card.width - bw + 8, uy, "main", C_MUTED, 18, true)
	icon_branch({rr.x + 17, uy}, 12, rh ? C_TEXT : C_MUTED)
	if rp do toast("Branch switching isn't wired up yet")
}

composer_send :: proc(t: ^Thread) {
	f := &app.composer.field
	if send_message(t, tf_text(f)) {
		tf_set(f, "")
		f.scroll_y = 0
	}
}

draw_model_popup :: proc() {
	c := &app.composer
	if !c.model_open do return
	row_h: f32 = 32
	w: f32 = 240
	h := 34 + f32(len(MODELS)) * row_h + 6
	r := rl.Rectangle{c.model_btn.x, c.model_btn.y - h - 8, w, h}
	if ui.pressed && !inside(r, ui.mouse) && !inside(c.model_btn, ui.mouse) {
		c.model_open = false
		return
	}
	begin_overlay(r)
	defer end_overlay()
	shadow(r, 12)
	box(r, 12, C_CARD, C_BORDER_HI)
	draw_text("Model", r.x + 14, r.y + 18, 11.5, C_FAINT, .UI_Bold)
	for name, i in MODELS {
		rr := rl.Rectangle{r.x + 5, r.y + 30 + f32(i) * row_h, w - 10, row_h}
		h, p := ghost_button(rr)
		cy := rr.y + row_h / 2
		draw_text(name, rr.x + 10, cy, 13, h || i == c.model ? C_TEXT : C_TEXT_DIM)
		if i == c.model do icon_check({rr.x + rr.width - 16, cy}, 11, C_ACCENT)
		if p {
			c.model = i
			c.model_open = false
		}
	}
}
