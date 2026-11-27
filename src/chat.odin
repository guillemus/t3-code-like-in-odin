package t3

import "core:fmt"
import "core:strings"
import "libs:dui"

BODY :: 14
BODY_LH :: 22

WORK_LABELS := [Work_Kind]string {
	.Command = "Ran command",
	.Edit    = "Edited file",
	.Read    = "Read file",
}

fmt_dur :: proc(d: f64) -> string {
	secs := int(max(d, 0))
	if secs < 60 {
		return fmt.tprintf("%ds", secs)
	}
	return fmt.tprintf("%dm %ds", secs / 60, secs % 60)
}

work_summary :: proc(m: ^Message) -> string {
	counts: [Work_Kind]int
	for e in m.work {
		counts[e.kind] += 1
	}
	parts := make([dynamic]string, 0, 3, context.temp_allocator)
	if counts[.Command] > 0 {
		append(&parts, plural(counts[.Command], "command"))
	}
	if counts[.Edit] > 0 {
		append(&parts, plural(counts[.Edit], "edit"))
	}
	if counts[.Read] > 0 {
		append(&parts, plural(counts[.Read], "read"))
	}
	return strings.join(parts[:], ", ", context.temp_allocator)
}

inline_spans :: proc(text: string, size: f32, bold_all := false) -> []dui.Span {
	spans := make([dynamic]dui.Span, 0, 8, context.temp_allocator)
	bold := false
	start := 0
	flush :: proc(spans: ^[dynamic]dui.Span, text: string, size: f32, bold: bool) {
		if len(text) == 0 do return

		style := dui.Text_Style {
			size  = size,
			color = C_TEXT,
		}
		if bold {
			style.weight = .Bold
		}
		append(spans, dui.Span{text = text, style = style})
	}
	i := 0
	for i < len(text) {
		if strings.has_prefix(text[i:], "**") && (bold || strings.contains(text[i + 2:], "**")) {
			flush(&spans, text[start:i], size, bold || bold_all)
			bold = !bold
			i += 2
			start = i
			continue
		}
		if text[i] == '`' {
			if j := strings.index_byte(text[i + 1:], '`'); j > 0 {
				flush(&spans, text[start:i], size, bold || bold_all)
				code := text[i + 1:i + 1 + j]
				append(
					&spans,
					dui.Span {
						text = code,
						style = {size = size * 0.88, mono = true, color = C_CODE_TEXT},
						fill = C_INLINE_CODE,
					},
				)
				i += j + 2
				start = i
				continue
			}
		}
		i += 1
	}
	flush(&spans, text[start:], size, bold || bold_all)
	return spans[:]
}

heading_level :: proc(t: string) -> int {
	n := 0
	for n < len(t) && n < 4 && t[n] == '#' {
		n += 1
	}
	if n > 0 && n < 4 && n < len(t) && t[n] == ' ' {
		return n
	}
	return 0
}

number_prefix :: proc(t: string) -> int {
	k := 0
	for k < len(t) && t[k] >= '0' && t[k] <= '9' {
		k += 1
	}
	if k > 0 && k + 1 < len(t) && t[k] == '.' && t[k + 1] == ' ' {
		return k
	}
	return 0
}

markdown :: proc(ui: ^dui.Context, text: string) {
	i := 0
	n := len(text)
	for i < n {
		j := strings.index_byte(text[i:], '\n')
		end := j < 0 ? n : i + j
		ln := text[i:end]
		t := strings.trim_left(ln, " \t")
		indent := f32((len(ln) - len(t)) / 2) * 18
		key := u64(i) + 1

		if strings.has_prefix(t, "```") {
			body_start := min(end + 1, n)
			close := strings.index(text[body_start:], "\n```")
			body_end := n
			next := n
			if close >= 0 {
				body_end = body_start + close
				after := strings.index_byte(text[body_end + 1:], '\n')
				next = after < 0 ? n : body_end + 1 + after + 1
			} else if strings.has_suffix(text[body_start:], "```") {
				body_end = n - 3
			}
			if dui.box(
				ui,
				{
					key = key,
					width = dui.grow(),
					padding = {14, 10, 14, 10},
					radius = 8,
					fill = C_CODE_BG,
					border = C_BORDER,
					border_width = 1,
				},
			) {
				code := strings.trim_right(text[body_start:max(body_start, body_end)], "\n")
				dui.text(ui, code, {key = key, mono = true, size = 12.5, line_height = 19, color = C_CODE_TEXT})
			}
			i = next
			continue
		}

		if len(strings.trim_space(t)) == 0 {
		} else if lvl := heading_level(t); lvl > 0 {
			size: f32 = lvl == 1 ? 20 : lvl == 2 ? 16.5 : 15
			dui.rich_text(
				ui,
				inline_spans(t[lvl + 1:], size, true),
				{key = key, line_height = size * 1.5, role = .Heading, width = dui.grow()},
			)
		} else if strings.has_prefix(t, "- ") || strings.has_prefix(t, "* ") || strings.has_prefix(t, "• ") {
			skip := strings.has_prefix(t, "• ") ? len("• ") : 2
			if dui.row(ui, {key = key, width = dui.grow(), gap = 6, padding = {indent, 0, 0, 0}}) {
				if dui.box(ui, {height = dui.fixed(BODY_LH), dir = .Row, align = .Center}) {
					glyph(ui, .Dot, 14, C_MUTED)
				}
				dui.rich_text(ui, inline_spans(t[skip:], BODY), {line_height = BODY_LH, width = dui.grow()})
			}
		} else if k := number_prefix(t); k > 0 {
			if dui.row(ui, {key = key, width = dui.grow(), gap = 6, padding = {indent + 2, 0, 0, 0}}) {
				dui.text(ui, t[:k + 1], {size = BODY, line_height = BODY_LH, color = C_MUTED})
				dui.rich_text(ui, inline_spans(t[k + 2:], BODY), {line_height = BODY_LH, width = dui.grow()})
			}
		} else {
			dui.rich_text(ui, inline_spans(t, BODY), {key = key, line_height = BODY_LH, width = dui.grow()})
		}
		i = end + 1
	}
}

draw_work :: proc(ui: ^dui.Context, m: ^Message) {
	has_work := len(m.work) > 0
	if dui.row(
		ui,
		{
			width = dui.grow(),
			height = dui.fixed(28),
			align = .Center,
			gap = 8,
			padding = {4, 0, 8, 0},
			radius = 6,
			clickable = has_work,
			focusable = has_work,
			cursor = has_work ? .Pointer : .Default,
			role = .Button,
			label = "Work log",
			hover = {fill = has_work ? C_HOVER : {}},
		},
	) {
		hovered := dui.here(ui).hovered && has_work
		if m.live {
			glyph(ui, .Spinner, 12, C_ACCENT)
		} else {
			dui.icon(ui, m.expanded ? .Chevron_Down : .Chevron_Right, 12, hovered ? C_TEXT_DIM : C_MUTED)
		}
		label :=
			m.live ? fmt.tprintf("Working for %s", fmt_dur(ui.time - m.started)) : fmt.tprintf("Worked for %s", fmt_dur(m.duration))
		if m.live {
			dui.wake(ui, ui.time + 1)
		}
		dui.text(ui, label, {size = 13, color = hovered ? C_TEXT : C_TEXT_DIM, nowrap = true})
		if has_work {
			dui.text(ui, "·", {size = 13, color = C_FAINT})
			dui.text(
				ui,
				work_summary(m),
				{size = 13, color = C_MUTED, nowrap = true, ellipsis = true, width = dui.grow()},
			)
		}
	}
	if dui.interact(ui, ui.last_id).clicked {
		m.expanded = !m.expanded
	}
	if !m.expanded || !has_work do return

	if dui.column(
		ui,
		{
			width = dui.grow(),
			padding = {14, 5, 14, 5},
			radius = 10,
			fill = C_SIDEBAR,
			border = C_BORDER,
			border_width = 1,
		},
	) {
		for e, idx in m.work {
			if dui.row(
				ui,
				{key = u64(idx) + 1, width = dui.grow(), height = dui.fixed(28), align = .Center, gap = 10},
			) {
				g: Glyph
				switch e.kind {
				case .Command:
					g = .Terminal
				case .Edit:
					g = .Pencil
				case .Read:
					g = .File
				}
				glyph(ui, g, 12, C_MUTED)
				dui.text(ui, WORK_LABELS[e.kind], {size = 13, color = C_TEXT_DIM, nowrap = true})
				dui.text(
					ui,
					e.detail,
					{size = 12, mono = true, color = C_MUTED, nowrap = true, ellipsis = true, width = dui.grow()},
				)
			}
		}
	}
}

draw_message :: proc(ui: ^dui.Context, m: ^Message, col_w: f32) {
	text := string(m.text[:])
	switch m.kind {
	case .User:
		if dui.row(ui, {width = dui.grow(), justify = .End}) {
			if dui.box(
				ui,
				{
					width = dui.fit(max = col_w * 0.78),
					padding = {16, 10, 16, 10},
					radius = 16,
					fill = C_HOVER,
					border = C_BORDER,
					border_width = 1,
				},
			) {
				dui.text(ui, text, {size = BODY, line_height = BODY_LH})
			}
		}
	case .Assistant:
		if dui.column(ui, {width = dui.grow(), gap = 10}) {
			markdown(ui, text)
		}
	case .Work:
		if dui.column(ui, {width = dui.grow(), gap = 4}) {
			draw_work(ui, m)
		}
	}
}

draw_empty :: proc(ui: ^dui.Context, t: ^Thread) {
	if dui.column(ui, {width = dui.grow(), height = dui.grow(), align = .Center, justify = .Center, gap = 12}) {
		dui.text(ui, fmt.tprintf("What should we build in %s?", t.project.name), {size = 22})
		hint := "Describe a task below. ⌘N starts another thread, ⌘B toggles the sidebar."
		if ui.host.platform != .Mac {
			hint = "Describe a task below. Ctrl+N starts another thread, Ctrl+B toggles the sidebar."
		}
		dui.text(ui, hint, {size = 13, color = C_MUTED})
	}
}

draw_timeline :: proc(ui: ^dui.Context, s: ^State, t: ^Thread) {
	if len(t.messages) == 0 {
		draw_empty(ui, t)
		return
	}

	if dui.scroll(
		ui,
		{
			key = u64(uintptr(t)),
			width = dui.grow(),
			height = dui.grow(),
			align = .Center,
			padding = {side_pad(s), 28, side_pad(s), 16},
			role = .Scroll_Area,
			label = "Conversation",
		},
		keys = .Page,
	) {
		scroll_id := dui.current_id(ui)
		if dui.column(ui, {width = dui.grow(max = COL_MAX), gap = 20, select_text = true}) {
			col_w := dui.width(ui)
			for m in t.messages {
				dui.scope(ui, dui.Id(uintptr(m)))
				draw_message(ui, m, col_w)
			}
			if t.status == .Running && (t.sim.work == nil || !t.sim.work.live) {
				if dui.row(ui, {height = dui.fixed(28), align = .Center, gap = 8, padding = {4, 0, 0, 0}}) {
					glyph(ui, .Spinner, 12, C_ACCENT)
					dots := int(ui.time * 3) % 4
					dui.text(
						ui,
						fmt.tprintf(
							"Working%s %s",
							strings.repeat(".", dots, context.temp_allocator),
							fmt_dur(ui.time - t.sim.started),
						),
						{size = 13, color = C_MUTED, nowrap = true},
					)
				}
			}
		}
		end := dui.leaf(ui, {width = dui.fixed(1), height = dui.fixed(1)})

		if st := dui.scroll_state(ui, scroll_id); st != nil {
			max_y := st.content.y - st.view.y
			if st.pending.y < 0 || st.drag {
				t.stick = false
			}
			if st.offset.y >= max_y - 2 && st.pending.y >= 0 {
				t.stick = true
			}
		}
		if t.stick {
			ui.reveal = end.id
		}
	}
}

draw_header :: proc(ui: ^dui.Context, s: ^State, t: ^Thread) {
	if dui.row(
		ui,
		{
			width = dui.grow(),
			height = dui.fixed(HEADER_H),
			align = .Center,
			gap = 10,
			padding = {s.narrow ? 10 : 18, 0, s.narrow ? 10 : 14, 0},
		},
	) {
		if !s.sidebar_open {
			if icon_button(ui, .Sidebar, "Show sidebar") {
				s.sidebar_open = true
			}
		}
		dui.text(ui, t.title, {size = 14, weight = .Bold, nowrap = true, ellipsis = true, role = .Heading})
		if !s.narrow {
			if dui.row(
				ui,
				{
					align = .Center,
					gap = 6,
					height = dui.fixed(22),
					padding = {8, 0, 9, 0},
					radius = 6,
					border = C_BORDER,
					border_width = 1,
				},
			) {
				glyph(ui, .Folder, 11, C_MUTED)
				dui.text(ui, t.project.name, {size = 12, color = C_MUTED, nowrap = true})
			}
		}
		dui.spacer(ui)

		if t.status == .Running && !s.narrow {
			if dui.row(
				ui,
				{
					align = .Center,
					gap = 6,
					height = dui.fixed(22),
					padding = {8, 0, 10, 0},
					radius = 11,
					fill = dui.with_alpha(C_ACCENT, 30),
				},
			) {
				glyph(ui, .Pulse, 10, C_ACCENT)
				dui.text(ui, "Working", {size = 12, color = C_ACCENT, nowrap = true})
			}
		}

		adds, dels := diff_totals(t)
		if dui.box(ui, button_box("Diff", s.diff_open)) {
			dui.text(ui, "Diff", {size = 13, color = s.diff_open ? C_TEXT : C_TEXT_DIM, nowrap = true})
			if len(t.diffs) > 0 {
				dui.text(ui, fmt.tprintf("+%d", adds), {size = 12, mono = true, color = C_GREEN, nowrap = true})
				dui.text(ui, fmt.tprintf("−%d", dels), {size = 12, mono = true, color = C_RED, nowrap = true})
			}
		}
		if dui.interact(ui, ui.last_id).clicked {
			s.diff_open = !s.diff_open
		}

		if dui.box(ui, button_box("Commit & push")) {
			glyph(ui, .Branch, 13, C_TEXT_DIM)
			if !s.narrow {
				dui.text(ui, "Commit & push", {size = 13, nowrap = true})
			}
		}
		if dui.interact(ui, ui.last_id).clicked {
			if len(t.diffs) == 0 {
				toast(ui, s, "Nothing to commit")
			} else {
				toast(ui, s, fmt.tprintf("Committed %s and pushed to main", plural(len(t.diffs), "file")))
				clear(&t.diffs)
			}
		}
	}
	dui.divider(ui)
}
