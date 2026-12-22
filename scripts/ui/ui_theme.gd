class_name UITheme
extends RefCounted
## Shared visual language for every UI surface: one dark glass panel style,
## one accent colour, consistent type sizes.

const ACCENT := Color(0.36, 0.78, 0.92)
const ACCENT_DIM := Color(0.20, 0.45, 0.56)
const TEXT := Color(0.90, 0.94, 0.97)
const TEXT_DIM := Color(0.62, 0.70, 0.78)
const PANEL_BG := Color(0.055, 0.075, 0.105, 0.92)


static func panel_style(alpha := 0.92, radius := 18, border := true) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(PANEL_BG.r, PANEL_BG.g, PANEL_BG.b, alpha)
	sb.corner_radius_top_left = radius
	sb.corner_radius_top_right = radius
	sb.corner_radius_bottom_left = radius
	sb.corner_radius_bottom_right = radius
	sb.content_margin_left = 18.0
	sb.content_margin_right = 18.0
	sb.content_margin_top = 14.0
	sb.content_margin_bottom = 14.0
	if border:
		sb.border_width_left = 1
		sb.border_width_right = 1
		sb.border_width_top = 1
		sb.border_width_bottom = 1
		sb.border_color = Color(1, 1, 1, 0.10)
	return sb


static func button_style(bg: Color, radius := 10) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.corner_radius_top_left = radius
	sb.corner_radius_top_right = radius
	sb.corner_radius_bottom_left = radius
	sb.corner_radius_bottom_right = radius
	sb.content_margin_left = 14.0
	sb.content_margin_right = 14.0
	sb.content_margin_top = 8.0
	sb.content_margin_bottom = 8.0
	return sb


static func build_theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = 15

	t.set_stylebox("panel", "PanelContainer", panel_style())
	t.set_stylebox("panel", "Panel", panel_style())

	t.set_color("font_color", "Label", TEXT)

	t.set_stylebox("normal", "Button", button_style(Color(1, 1, 1, 0.08)))
	t.set_stylebox("hover", "Button", button_style(Color(1, 1, 1, 0.16)))
	t.set_stylebox("pressed", "Button", button_style(ACCENT_DIM))
	t.set_stylebox("disabled", "Button", button_style(Color(1, 1, 1, 0.04)))
	t.set_stylebox("focus", "Button", StyleBoxEmpty.new())
	t.set_color("font_color", "Button", TEXT)
	t.set_color("font_hover_color", "Button", Color.WHITE)
	t.set_color("font_pressed_color", "Button", Color.WHITE)

	t.set_stylebox("normal", "OptionButton", button_style(Color(1, 1, 1, 0.08)))
	t.set_stylebox("hover", "OptionButton", button_style(Color(1, 1, 1, 0.16)))
	t.set_stylebox("pressed", "OptionButton", button_style(ACCENT_DIM))
	t.set_stylebox("focus", "OptionButton", StyleBoxEmpty.new())
	t.set_color("font_color", "OptionButton", TEXT)

	t.set_stylebox("slider", "HSlider", _slider_track())
	t.set_stylebox("grabber_area", "HSlider", _slider_fill())
	t.set_stylebox("grabber_area_highlight", "HSlider", _slider_fill())

	t.set_color("font_color", "CheckButton", TEXT)
	t.set_color("font_pressed_color", "CheckButton", ACCENT)
	t.set_color("font_hover_color", "CheckButton", Color.WHITE)
	t.set_stylebox("focus", "CheckButton", StyleBoxEmpty.new())

	var scroll_grab := StyleBoxFlat.new()
	scroll_grab.bg_color = Color(1, 1, 1, 0.18)
	scroll_grab.corner_radius_top_left = 4
	scroll_grab.corner_radius_top_right = 4
	scroll_grab.corner_radius_bottom_left = 4
	scroll_grab.corner_radius_bottom_right = 4
	t.set_stylebox("grabber", "VScrollBar", scroll_grab)
	var scroll_bg := StyleBoxFlat.new()
	scroll_bg.bg_color = Color(0, 0, 0, 0.25)
	scroll_bg.corner_radius_top_left = 4
	scroll_bg.corner_radius_top_right = 4
	scroll_bg.corner_radius_bottom_left = 4
	scroll_bg.corner_radius_bottom_right = 4
	t.set_stylebox("scroll", "VScrollBar", scroll_bg)
	return t


static func _slider_track() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.14)
	sb.content_margin_top = 3.0
	sb.content_margin_bottom = 3.0
	sb.corner_radius_top_left = 3
	sb.corner_radius_top_right = 3
	sb.corner_radius_bottom_left = 3
	sb.corner_radius_bottom_right = 3
	return sb


static func _slider_fill() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = ACCENT
	sb.content_margin_top = 3.0
	sb.content_margin_bottom = 3.0
	sb.corner_radius_top_left = 3
	sb.corner_radius_top_right = 3
	sb.corner_radius_bottom_left = 3
	sb.corner_radius_bottom_right = 3
	return sb


static func label(text: String, size := 15, color := TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l
