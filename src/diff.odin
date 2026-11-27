package t3

import "core:fmt"
import "core:path/slashpath"
import "libs:dui"

DIFF_LH :: 19

draw_diff_line :: proc(ui: ^dui.Context, l: Diff_Line, idx: int) {
	fill: dui.Color
	bar: dui.Color
	sign := " "
	sign_color := C_FAINT
	text_color := C_CODE_TEXT
	switch l.kind {
	case .Add:
		fill, bar, sign, sign_color, text_color = C_ADD_BG, C_GREEN, "+", C_GREEN, C_TEXT
	case .Del:
		fill, bar, sign, sign_color, text_color = C_DEL_BG, C_RED, "-", C_RED, C_TEXT
	case .Hunk:
		fill = C_HUNK_BG
	case .Ctx:
	}

	if dui.row(
		ui,
		{key = u64(idx) + 1, width = dui.grow(), height = dui.fixed(DIFF_LH), align = .Center, fill = fill},
	) {
		dui.leaf(ui, {width = dui.fixed(2), height = dui.grow(), fill = bar})
		if l.kind == .Hunk {
			dui.gap(ui, 10)
			dui.text(
				ui,
				l.text,
				{size = 11.5, mono = true, color = C_MUTED, nowrap = true, ellipsis = true, width = dui.grow()},
			)
			return
		}
		old_no := l.old_no > 0 ? fmt.tprintf("%d", l.old_no) : ""
		new_no := l.new_no > 0 ? fmt.tprintf("%d", l.new_no) : ""
		dui.text(
			ui,
			old_no,
			{size = 11, mono = true, color = C_FAINT, nowrap = true, align = .End, width = dui.fixed(30)},
		)
		dui.text(
			ui,
			new_no,
			{size = 11, mono = true, color = C_FAINT, nowrap = true, align = .End, width = dui.fixed(32)},
		)
		dui.gap(ui, 8)
		dui.text(ui, sign, {size = 12, mono = true, color = sign_color, width = dui.fixed(12)})
		dui.text(
			ui,
			l.text,
			{size = 12, mono = true, color = text_color, nowrap = true, ellipsis = true, width = dui.grow()},
		)
	}
}

draw_diff_panel :: proc(ui: ^dui.Context, s: ^State, t: ^Thread) {
	open := dui.tween(ui, s.diff_open ? f32(1) : 0, {duration = 0.22, ease = dui.EASE_OUT})
	if open < 0.005 do return

	diff_w: f32 = s.narrow ? ui.size.x : DIFF_W
	if dui.row(ui, {width = dui.fixed(f32(int(diff_w * open + 0.5))), height = dui.grow(), clip = true}) {
		dui.leaf(ui, {width = dui.fixed(1), height = dui.grow(), fill = C_BORDER})
		if dui.column(
			ui,
			{width = dui.fixed(diff_w - 1), height = dui.grow(), fill = C_SIDEBAR, role = .Group, label = "Changes"},
		) {
			adds, dels := diff_totals(t)
			if dui.row(
				ui,
				{
					width = dui.grow(),
					height = dui.fixed(HEADER_H),
					align = .Center,
					gap = 10,
					padding = {18, 0, 12, 0},
				},
			) {
				dui.text(ui, "Changes", {size = 14, weight = .Bold, role = .Heading})
				if len(t.diffs) > 0 {
					dui.text(ui, plural(len(t.diffs), "file"), {size = 12.5, color = C_MUTED, nowrap = true})
					dui.text(ui, fmt.tprintf("+%d", adds), {size = 12, mono = true, color = C_GREEN, nowrap = true})
					dui.text(ui, fmt.tprintf("−%d", dels), {size = 12, mono = true, color = C_RED, nowrap = true})
				}
				dui.spacer(ui)
				if icon_button_builtin(ui, .Close, "Close changes", 28) {
					s.diff_open = false
				}
			}
			dui.divider(ui)

			if len(t.diffs) == 0 {
				if dui.column(
					ui,
					{width = dui.grow(), height = dui.grow(), align = .Center, justify = .Center, gap = 8},
				) {
					dui.text(ui, "No changes yet", {size = 14, color = C_TEXT_DIM})
					dui.text(ui, "Edits made by the agent will show up here.", {size = 12.5, color = C_MUTED})
				}
				return
			}

			t.diff_sel = clamp(t.diff_sel, 0, len(t.diffs) - 1)
			if dui.column(ui, {width = dui.grow(), padding = {8, 6, 8, 6}}) {
				for d, idx in t.diffs {
					if idx >= 8 do break

					selected := idx == t.diff_sel
					box := button_box(d.path, selected, true, u64(idx) + 1)
					box.width = dui.grow()
					box.gap = 8
					box.radius = 7
					if dui.box(ui, box) {
						hovered := dui.here(ui).hovered
						glyph(ui, .File, 12, C_MUTED)
						dui.text(
							ui,
							slashpath.base(d.path),
							{size = 13, color = selected || hovered ? C_TEXT : C_TEXT_DIM, nowrap = true},
						)
						dui.text(
							ui,
							slashpath.dir(d.path, context.temp_allocator),
							{size = 12, color = C_FAINT, nowrap = true, ellipsis = true, width = dui.grow()},
						)
						dui.text(
							ui,
							fmt.tprintf("+%d", d.adds),
							{size = 11.5, mono = true, color = C_GREEN, nowrap = true},
						)
						dui.text(
							ui,
							fmt.tprintf("−%d", d.dels),
							{size = 11.5, mono = true, color = C_RED, nowrap = true},
						)
					}
					if dui.interact(ui, ui.last_id).clicked {
						t.diff_sel = idx
					}
				}
			}
			dui.divider(ui)

			f := t.diffs[t.diff_sel]
			if dui.row(
				ui,
				{
					width = dui.grow(),
					height = dui.fixed(32),
					align = .Center,
					padding = {16, 0, 16, 0},
					fill = C_CARD,
				},
			) {
				dui.text(
					ui,
					f.path,
					{size = 12, mono = true, color = C_TEXT_DIM, nowrap = true, ellipsis = true, width = dui.grow()},
				)
			}
			dui.divider(ui)

			if dui.scroll(
				ui,
				{
					key = u64(uintptr(f)),
					width = dui.grow(),
					height = dui.grow(),
					padding = {0, 8, 0, 8},
					fill = C_BG,
					role = .Scroll_Area,
					label = "Diff",
				},
			) {
				if dui.column(ui, {width = dui.grow(), select_text = true}) {
					for l, idx in f.lines {
						draw_diff_line(ui, l, idx)
					}
				}
			}
		}
	}
}
