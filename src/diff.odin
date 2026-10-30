package app

import "core:fmt"
import "core:path/slashpath"
import "core:strings"
import rl "vendor:raylib"

DIFF_LH :: 19.0

hunk_num :: proc(ln: string, sign: u8) -> int {
	i := strings.index_byte(ln, sign)
	if i < 0 do return 1
	i += 1
	n := 0
	for i < len(ln) && ln[i] >= '0' && ln[i] <= '9' {
		n = n * 10 + int(ln[i] - '0')
		i += 1
	}
	return n
}

parse_diff :: proc(path, body: string) -> ^Diff_File {
	f := new(Diff_File)
	f.path = path
	old_no, new_no := 0, 0
	rest := strings.trim(body, "\n")
	for ln in strings.split_lines_iterator(&rest) {
		if strings.has_prefix(ln, "@@") {
			old_no = hunk_num(ln, '-')
			new_no = hunk_num(ln, '+')
			append(&f.lines, Diff_Line{.Hunk, 0, 0, ln})
			continue
		}
		c: u8 = len(ln) > 0 ? ln[0] : ' '
		txt := len(ln) > 0 ? ln[1:] : ""
		switch c {
		case '+':
			append(&f.lines, Diff_Line{.Add, 0, new_no, txt})
			new_no += 1
			f.adds += 1
		case '-':
			append(&f.lines, Diff_Line{.Del, old_no, 0, txt})
			old_no += 1
			f.dels += 1
		case:
			append(&f.lines, Diff_Line{.Ctx, old_no, new_no, txt})
			old_no += 1
			new_no += 1
		}
	}
	return f
}

draw_diff_panel :: proc(t: ^Thread, r: rl.Rectangle) {
	fill(r, C_SIDEBAR)
	vline(r.x, r.y, r.y + r.height, C_BORDER)
	cy := r.y + HEADER_H / 2
	x := draw_text("Changes", r.x + 18, cy, 14, C_TEXT, .UI_Bold)
	adds, dels := diff_totals(t)
	if len(t.diffs) > 0 {
		x = draw_text(plural(len(t.diffs), "file"), x + 10, cy, 12.5, C_MUTED)
		x = draw_text(fmt.tprintf("+%d", adds), x + 10, cy, 12, C_GREEN, .Mono)
		draw_text(fmt.tprintf("−%d", dels), x + 6, cy, 12, C_RED, .Mono)
	}
	cb := rl.Rectangle{r.x + r.width - 40, cy - 14, 28, 28}
	ch, cp := ghost_button(cb)
	icon_x({cb.x + 14, cy}, 9, ch ? C_TEXT : C_MUTED)
	if cp do app.diff_open = false
	hline(r.x, r.x + r.width, r.y + HEADER_H - 1, C_BORDER)

	if len(t.diffs) == 0 {
		mid := r.y + r.height * 0.45
		draw_text_center("No changes yet", r.x + r.width / 2, mid, 14, C_TEXT_DIM)
		draw_text_center(
			"Edits made by the agent will show up here.",
			r.x + r.width / 2,
			mid + 24,
			12.5,
			C_MUTED,
		)
		return
	}

	t.diff_sel = clamp(t.diff_sel, 0, len(t.diffs) - 1)
	y := r.y + HEADER_H + 6
	for d, i in t.diffs {
		if i >= 8 do break
		row := rl.Rectangle{r.x + 8, y, r.width - 16, 30}
		sel := i == t.diff_sel
		h, p := ghost_button(row, sel, 7)
		mid := row.y + 15
		icon_file({row.x + 16, mid}, 12, C_MUTED)
		ax := draw_text_right(
			fmt.tprintf("−%d", d.dels),
			row.x + row.width - 10,
			mid,
			11.5,
			C_RED,
			.Mono,
		)
		ax = draw_text_right(fmt.tprintf("+%d", d.adds), ax - 6, mid, 11.5, C_GREEN, .Mono)
		name := slashpath.base(d.path)
		dir := slashpath.dir(d.path, context.temp_allocator)
		nx := draw_text(
			truncate(name, 13, ax - row.x - 50),
			row.x + 30,
			mid,
			13,
			sel || h ? C_TEXT : C_TEXT_DIM,
		)
		avail := ax - nx - 18
		if avail > 30 do draw_text(truncate(dir, 12, avail), nx + 8, mid, 12, C_FAINT)
		if p {
			t.diff_sel = i
			t.diff_scroll = 0
		}
		y += 30
	}
	y += 6
	hline(r.x, r.x + r.width, y, C_BORDER)
	f := t.diffs[t.diff_sel]
	fh := rl.Rectangle{r.x + 1, y + 1, r.width - 1, 32}
	fill(fh, C_CARD)
	draw_text(
		truncate(f.path, 12, r.width - 32, .Mono),
		r.x + 16,
		fh.y + 16,
		12,
		C_TEXT_DIM,
		.Mono,
	)
	y += 33
	hline(r.x, r.x + r.width, y, C_BORDER)
	y += 1

	view := rl.Rectangle{r.x + 1, y, r.width - 1, r.y + r.height - y}
	fill(view, C_BG)
	content := f32(len(f.lines)) * DIFF_LH + 16
	max_s := max(0, content - view.height)
	if hover(view) && ui.wheel.y != 0 do t.diff_scroll -= ui.wheel.y * SCROLL_SPEED
	t.diff_scroll = clamp(t.diff_scroll, 0, max_s)
	clip_begin(view)
	gut: f32 = 78
	first := max(0, int(t.diff_scroll / DIFF_LH) - 1)
	for i in first ..< len(f.lines) {
		ly := view.y + 8 + f32(i) * DIFF_LH - t.diff_scroll
		if ly > view.y + view.height do break
		l := f.lines[i]
		row := rl.Rectangle{view.x, ly, view.width, DIFF_LH}
		mid := ly + DIFF_LH / 2
		sign := " "
		col := C_CODE_TEXT
		switch l.kind {
		case .Add:
			fill(row, C_ADD_BG)
			fill({row.x, row.y, 2, row.height}, C_GREEN)
			sign = "+"
			col = C_TEXT
		case .Del:
			fill(row, C_DEL_BG)
			fill({row.x, row.y, 2, row.height}, C_RED)
			sign = "-"
			col = C_TEXT
		case .Hunk:
			fill(row, C_HUNK_BG)
			draw_text(
				truncate(l.text, 11.5, view.width - 24, .Mono),
				view.x + 12,
				mid,
				11.5,
				C_MUTED,
				.Mono,
			)
			continue
		case .Ctx:
		}
		if l.old_no > 0 do draw_text_right(fmt.tprintf("%d", l.old_no), view.x + 32, mid, 11, C_FAINT, .Mono)
		if l.new_no > 0 do draw_text_right(fmt.tprintf("%d", l.new_no), view.x + 64, mid, 11, C_FAINT, .Mono)
		sc := l.kind == .Add ? C_GREEN : l.kind == .Del ? C_RED : C_FAINT
		draw_text(sign, view.x + gut - 8, mid, 12, sc, .Mono)
		draw_text(
			truncate(l.text, 12, view.width - gut - 14, .Mono),
			view.x + gut + 4,
			mid,
			12,
			col,
			.Mono,
		)
	}
	clip_end()
}
