package t3

import "core:strings"
import "libs:dui"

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

is_rule :: proc(t: string) -> bool {
	if len(t) < 3 do return false
	for c in transmute([]u8)t {
		if c != '-' && c != '*' && c != '_' do return false
	}
	return true
}

// The markdown the assistant writes: headings, lists, rules, fenced code, **bold** and `code`.
markdown :: proc(ui: ^dui.UI, text: string) {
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
			// Searched from the opening line's end, so an empty block still finds its closing fence.
			close := strings.index(text[end:], "\n```")
			body_end := n
			next := n
			if close >= 0 {
				body_end = end + close
				after := strings.index_byte(text[body_end + 1:], '\n')
				next = after < 0 ? n : body_end + 1 + after + 1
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
		} else if is_rule(t) {
			dui.divider(ui)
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
