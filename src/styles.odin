package t3

import "libs:dui"

Colors :: struct {
	bg, fg, muted, muted_fg, border, input, ring, primary, primary_fg, primary_hover: dui.Color,
	raised, hover, danger, popover, selection, overlay, shadow, scrollbar:            dui.Color,
}

COLORS :: Colors {
	bg            = C_BG,
	fg            = C_TEXT,
	muted         = C_CARD,
	muted_fg      = C_MUTED,
	border        = C_BORDER,
	input         = C_BORDER_HI,
	ring          = C_ACCENT,
	primary       = {0xfa, 0xfa, 0xfa, 255},
	primary_fg    = {0x18, 0x18, 0x1b, 255},
	primary_hover = {0xd4, 0xd4, 0xd8, 255},
	raised        = C_HOVER,
	hover         = C_HOVER,
	danger        = {0xdc, 0x26, 0x26, 255},
	popover       = C_CARD,
	selection     = {0x7c, 0x8c, 0xff, 90},
	overlay       = {0, 0, 0, 150},
	shadow        = {0, 0, 0, 120},
	scrollbar     = {255, 255, 255, 80},
}

t3_styles :: proc() -> dui.Styles {
	s := colored_styles(COLORS)
	s.button.variants[.Ghost] = {
		text       = C_MUTED,
		hover      = C_HOVER,
		hover_text = C_TEXT,
	}
	return s
}

colored_styles :: proc(c: Colors) -> dui.Styles {
	s := dui.default_styles()
	s.background = c.bg
	s.text.color = c.fg
	s.selection = c.selection
	s.focus_ring.color = c.ring
	s.muted.color = c.muted_fg
	s.divider.color = c.border
	s.drag.lift.shadow.color = c.shadow

	v := &s.button.variants
	v[.Default] = {
		fill         = c.bg,
		border       = c.input,
		border_width = 1,
		hover        = c.hover,
		pressed      = c.raised,
	}
	v[.Outline] = v[.Default]
	v[.Primary] = {
		fill  = c.primary,
		text  = c.primary_fg,
		hover = c.primary_hover,
	}
	v[.Secondary] = {
		fill  = c.muted,
		hover = c.raised,
	}
	v[.Ghost] = {
		hover   = c.hover,
		pressed = c.raised,
	}
	v[.Link] = {
		text = c.ring,
	}
	s.button.selected = c.raised
	s.badge.variants = v^

	s.checkbox.fill = c.bg
	s.checkbox.border = c.input
	s.checkbox.on_fill = c.primary
	s.checkbox.on_border = c.primary
	s.checkbox.mark = c.primary_fg
	s.checkbox.ring.color = c.ring
	s.toggle.off = c.input
	s.toggle.on = c.primary
	s.toggle.knob = c.bg
	s.toggle.knob_shadow.color = c.shadow
	s.toggle.ring.color = c.ring
	s.radio.fill = c.bg
	s.radio.border = c.input
	s.radio.on_border = c.primary
	s.radio.dot = c.primary
	s.radio.ring.color = c.ring
	s.slider.track = c.raised
	s.slider.fill = c.primary
	s.slider.thumb = c.bg
	s.slider.thumb_border = c.primary
	s.slider.ring = dui.with_alpha(c.ring, 70)
	s.slider.thumb_shadow.color = c.shadow
	s.progress.track = c.raised
	s.progress.fill = c.primary

	s.kbd.surface.fill = c.muted
	s.kbd.surface.border = c.border
	s.kbd.text.color = c.muted_fg
	s.card.surface.fill = c.bg
	s.card.surface.border = c.border
	s.card.surface.shadow.color = dui.with_alpha(c.shadow, c.shadow.a / 3)
	s.link.color = c.ring
	s.link.hover = c.primary_hover
	s.disclosure.hover = c.hover
	s.disclosure.chevron = c.muted_fg

	popup := &s.menu.panel
	popup.fill = c.popover
	popup.border = c.border
	popup.shadow.color = c.shadow
	s.menu.highlight = c.hover
	s.menu.chevron = c.muted_fg
	s.menu.shortcut.color = c.muted_fg
	s.menu.separator = c.border
	s.menu.label.color = c.muted_fg
	s.menubar.bar.border = c.border
	s.menubar.hover = c.hover
	s.menubar.open = c.hover
	s.popover.surface.fill = c.popover
	s.popover.surface.border = c.border
	s.popover.surface.shadow.color = c.shadow
	s.dialog.scrim = c.overlay
	s.dialog.panel.fill = c.bg
	s.dialog.panel.border = c.border
	s.dialog.panel.shadow.color = c.shadow
	s.dialog.description.color = c.muted_fg
	s.dialog.close_hover = c.hover
	s.dialog.close_icon = c.muted_fg
	s.tooltip.surface.fill = c.primary
	s.tooltip.text.color = c.primary_fg

	option := &s.listbox.option
	option.selected = c.raised
	option.highlight = c.hover
	option.hover = c.hover
	option.hint.color = c.muted_fg
	s.listbox.surface.border = c.border
	s.select.option = option^
	s.select.trigger = v[.Outline]
	s.select.placeholder = c.muted_fg
	s.select.chevron = c.muted_fg
	s.select.popup = popup^
	s.combobox.option = option^
	s.combobox.popup = popup^
	s.combobox.empty = c.muted_fg

	s.tabs.list.fill = c.muted
	s.tabs.text.color = c.muted_fg
	s.tabs.hover_text = c.fg
	s.tabs.selected_text = c.fg
	s.tabs.selected_fill = c.bg
	s.tabs.selected_shadow.color = dui.with_alpha(c.shadow, c.shadow.a / 2)

	s.field.fill = c.bg
	s.field.border = c.input
	s.field.focus_border = c.ring
	s.field.ring = dui.with_alpha(c.ring, 60)
	s.field.adornment = c.muted_fg
	s.field.placeholder = c.muted_fg
	s.field.caret = c.fg
	s.field.selection = c.selection
	s.field.selection_unfocused = dui.with_alpha(c.selection, 120)

	s.scrollbar.thumb = c.scrollbar
	s.scrollbar.thumb_hover = dui.with_alpha(c.scrollbar, u8(min(255, int(c.scrollbar.a) * 2)))
	s.scrollbar.band = dui.with_alpha(c.scrollbar, c.scrollbar.a / 4)
	return s
}
