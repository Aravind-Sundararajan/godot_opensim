@tool
extends RefCounted
class_name OSimThemeBuilder

## Builds the application Theme in code, then writes it out as osim_theme.tres.
##
## Why a builder rather than a hand-authored .tres: a Theme is ~40 StyleBoxFlat
## sub-resources that differ only in two or three fields. Hand-editing that file
## means changing the same colour in a dozen places and getting one of them
## wrong. Here the palette is declared once at the top and every widget derives
## from it, so re-skinning the app is editing a handful of constants.
##
## The generated .tres IS the shipped artifact -- project.godot loads it as the
## default theme, so it applies to every Control including ones built in code
## (the appearance panel, the category search popup). Regenerate with
## `res://app/theme/regenerate_theme.tscn` after changing anything here.
##
## ICON RULE. Icons are white SVGs tinted by the theme's icon_*_color. Those are
## left at pure white on purpose: the category buttons carry a *generated*
## tri-state dot as their icon (see category_menu.gd), and any tint would recolour
## that dot and destroy the affordance. Only the disabled state dims, which is
## the one case where dimming the dot is correct.

const THEME_PATH := "res://app/theme/osim_theme.tres"

# -- Palette -------------------------------------------------------------------
#
# Cool near-black greys with a single sky-blue accent. Deliberately low
# saturation everywhere except the accent, so the 3D viewport -- which is the
# actual subject -- is the most colourful thing on screen.

const BG_DEEP := Color("#0f1216")     ## window / outermost
const BG_PANEL := Color("#161a20")    ## docks, side panels
const BG_RAISED := Color("#1e242c")   ## buttons, inputs
const BG_HOVER := Color("#273039")
const BG_ACTIVE := Color("#2f3945")

const BORDER := Color("#2a323c")
const BORDER_STRONG := Color("#3b4654")

const TEXT := Color("#e4e9f0")
const TEXT_DIM := Color("#8b95a5")
const TEXT_FAINT := Color("#5c6675")

const ACCENT := Color("#38bdf8")
const ACCENT_DEEP := Color("#0284c7")
const ACCENT_SOFT := Color("#38bdf8", 0.18)

const DANGER := Color("#f87171")

# -- Metrics -------------------------------------------------------------------

const RADIUS := 6
const RADIUS_LARGE := 9
const FONT_SIZE := 13
const FONT_SIZE_SMALL := 12
const FONT_SIZE_TITLE := 15


static func build() -> Theme:
	var theme := Theme.new()
	theme.default_font_size = FONT_SIZE

	_build_buttons(theme)
	_build_toggles(theme)
	_build_inputs(theme)
	_build_panels(theme)
	_build_popups(theme)
	_build_sliders(theme)
	_build_tree(theme)
	_build_scrollbars(theme)
	_build_misc(theme)
	return theme


## A flat rounded box. Every surface in the theme comes from here, so corner
## rounding and border weight stay consistent by construction.
static func _box(bg: Color, border_color: Color = Color(0, 0, 0, 0),
		radius: int = RADIUS, border_width: int = 0) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.set_corner_radius_all(radius)
	if border_width > 0:
		box.set_border_width_all(border_width)
		box.border_color = border_color
	box.content_margin_left = 10
	box.content_margin_right = 10
	# Kept tight on the vertical: the shell is three stacked bars over a
	# viewport, and every pixel spent on button padding comes out of the 3D view.
	box.content_margin_top = 4
	box.content_margin_bottom = 4
	box.anti_aliasing = true
	return box


static func _empty_box(margin: int = 0) -> StyleBoxEmpty:
	var box := StyleBoxEmpty.new()
	box.content_margin_left = margin
	box.content_margin_right = margin
	box.content_margin_top = margin
	box.content_margin_bottom = margin
	return box


static func _build_buttons(theme: Theme) -> void:
	for type in ["Button", "MenuButton", "OptionButton"]:
		theme.set_stylebox("normal", type, _box(BG_RAISED, BORDER, RADIUS, 1))
		theme.set_stylebox("hover", type, _box(BG_HOVER, BORDER_STRONG, RADIUS, 1))
		theme.set_stylebox("pressed", type, _box(BG_ACTIVE, ACCENT, RADIUS, 1))
		theme.set_stylebox("disabled", type, _box(BG_PANEL, BORDER, RADIUS, 1))
		# Focus is drawn as an accent ring rather than a fill, so a focused
		# button still reads as un-pressed.
		var focus := _box(Color(0, 0, 0, 0), ACCENT, RADIUS, 1)
		theme.set_stylebox("focus", type, focus)

		theme.set_color("font_color", type, TEXT)
		theme.set_color("font_hover_color", type, Color.WHITE)
		theme.set_color("font_pressed_color", type, ACCENT)
		theme.set_color("font_focus_color", type, TEXT)
		theme.set_color("font_disabled_color", type, TEXT_FAINT)

		# See the ICON RULE at the top of this file: no tint, or the generated
		# tri-state dots on the category buttons get recoloured.
		theme.set_color("icon_normal_color", type, Color.WHITE)
		theme.set_color("icon_hover_color", type, Color.WHITE)
		theme.set_color("icon_pressed_color", type, Color.WHITE)
		theme.set_color("icon_focus_color", type, Color.WHITE)
		theme.set_color("icon_disabled_color", type, Color(1, 1, 1, 0.35))

		theme.set_constant("h_separation", type, 7)
		theme.set_font_size("font_size", type, FONT_SIZE)


static func _build_toggles(theme: Theme) -> void:
	# CheckButton and CheckBox keep their built-in glyphs; only the surface and
	# text are restyled, so the tick/switch artwork stays the engine's.
	for type in ["CheckButton", "CheckBox"]:
		theme.set_stylebox("normal", type, _empty_box(6))
		theme.set_stylebox("hover", type, _box(BG_HOVER, Color(0, 0, 0, 0), RADIUS))
		theme.set_stylebox("pressed", type, _empty_box(6))
		theme.set_stylebox("disabled", type, _empty_box(6))
		theme.set_stylebox("focus", type, _box(Color(0, 0, 0, 0), ACCENT, RADIUS, 1))
		# Full-strength text: these carry one-letter labels (the L/C lock and
		# clamp columns on every coordinate row), and a dimmed single glyph
		# beside a checkbox is unreadable.
		theme.set_color("font_color", type, TEXT)
		theme.set_color("font_hover_color", type, Color.WHITE)
		theme.set_color("font_pressed_color", type, ACCENT)
		theme.set_color("font_disabled_color", type, TEXT_FAINT)
		theme.set_font_size("font_size", type, FONT_SIZE)
		theme.set_constant("h_separation", type, 6)

		# Tinting is safe here -- unlike the toolbar buttons, these carry tick
		# artwork rather than a generated state dot. Note the tint *multiplies*,
		# so it can only darken: the engine's own check icons are dark artwork
		# drawn for a light theme and go invisible on this panel no matter what
		# colour is set. CheckBox therefore ships its own white icons below.
		theme.set_color("icon_normal_color", type, TEXT_DIM)
		theme.set_color("icon_hover_color", type, TEXT)
		theme.set_color("icon_pressed_color", type, ACCENT)
		theme.set_color("icon_hover_pressed_color", type, ACCENT)
		theme.set_color("icon_disabled_color", type, TEXT_FAINT)

	var checked: Texture2D = load("res://app/theme/icons/checkbox-on.svg")
	var unchecked: Texture2D = load("res://app/theme/icons/checkbox-off.svg")
	if checked != null and unchecked != null:
		for state in ["checked", "checked_disabled"]:
			theme.set_icon(state, "CheckBox", checked)
		for state in ["unchecked", "unchecked_disabled"]:
			theme.set_icon(state, "CheckBox", unchecked)
		# Radio variants share the artwork rather than shipping a second pair;
		# nothing in this app uses radio buttons, and an unstyled fallback would
		# be the one dark control on the panel if something ever did.
		theme.set_icon("radio_checked", "CheckBox", checked)
		theme.set_icon("radio_unchecked", "CheckBox", unchecked)


static func _build_inputs(theme: Theme) -> void:
	var normal := _box(BG_DEEP, BORDER, RADIUS, 1)
	var focus := _box(BG_DEEP, ACCENT, RADIUS, 1)
	theme.set_stylebox("normal", "LineEdit", normal)
	theme.set_stylebox("focus", "LineEdit", focus)
	theme.set_stylebox("read_only", "LineEdit", _box(BG_PANEL, BORDER, RADIUS, 1))
	theme.set_color("font_color", "LineEdit", TEXT)
	theme.set_color("font_placeholder_color", "LineEdit", TEXT_FAINT)
	theme.set_color("font_uneditable_color", "LineEdit", TEXT_DIM)
	theme.set_color("caret_color", "LineEdit", ACCENT)
	theme.set_color("selection_color", "LineEdit", ACCENT_SOFT)
	theme.set_font_size("font_size", "LineEdit", FONT_SIZE)

	theme.set_color("font_color", "SpinBox", TEXT)

	theme.set_color("font_color", "Label", TEXT)
	theme.set_font_size("font_size", "Label", FONT_SIZE)


static func _build_panels(theme: Theme) -> void:
	var panel := _box(BG_PANEL, BORDER, RADIUS_LARGE, 1)
	panel.content_margin_left = 10
	panel.content_margin_right = 10
	panel.content_margin_top = 8
	panel.content_margin_bottom = 8
	theme.set_stylebox("panel", "Panel", panel)
	theme.set_stylebox("panel", "PanelContainer", panel)

	# Splitters: a thin accent-on-hover grabber rather than the default dots.
	for type in ["HSplitContainer", "VSplitContainer", "SplitContainer"]:
		theme.set_constant("separation", type, 3)
		theme.set_constant("minimum_grab_thickness", type, 8)
		theme.set_stylebox("split_bar_background", type,
			_box(BORDER, Color(0, 0, 0, 0), 0))

	theme.set_constant("separation", "BoxContainer", 6)
	theme.set_constant("separation", "HBoxContainer", 6)
	theme.set_constant("separation", "VBoxContainer", 6)

	theme.set_color("separator", "HSeparator", BORDER)
	theme.set_stylebox("separator", "HSeparator", _box(BORDER, Color(0, 0, 0, 0), 0))
	theme.set_stylebox("separator", "VSeparator", _box(BORDER, Color(0, 0, 0, 0), 0))
	theme.set_constant("separation", "HSeparator", 8)
	theme.set_constant("separation", "VSeparator", 8)


static func _build_popups(theme: Theme) -> void:
	var popup := _box(BG_PANEL, BORDER_STRONG, RADIUS_LARGE, 1)
	popup.content_margin_left = 6
	popup.content_margin_right = 6
	popup.content_margin_top = 6
	popup.content_margin_bottom = 6
	popup.shadow_color = Color(0, 0, 0, 0.45)
	popup.shadow_size = 12
	theme.set_stylebox("panel", "PopupMenu", popup)
	theme.set_stylebox("panel", "PopupPanel", popup)
	theme.set_stylebox("panel", "Window", popup)

	theme.set_stylebox("hover", "PopupMenu", _box(BG_HOVER, Color(0, 0, 0, 0), RADIUS))
	theme.set_color("font_color", "PopupMenu", TEXT)
	theme.set_color("font_hover_color", "PopupMenu", Color.WHITE)
	theme.set_color("font_disabled_color", "PopupMenu", TEXT_FAINT)
	theme.set_color("font_accelerator_color", "PopupMenu", TEXT_FAINT)
	theme.set_font_size("font_size", "PopupMenu", FONT_SIZE)
	theme.set_constant("v_separation", "PopupMenu", 3)
	theme.set_constant("item_start_padding", "PopupMenu", 6)
	theme.set_constant("item_end_padding", "PopupMenu", 6)

	theme.set_color("title_color", "Window", TEXT)
	theme.set_font_size("title_font_size", "Window", FONT_SIZE_TITLE)


## A slider's track is drawn at the stylebox's *minimum* size, which for a
## StyleBoxFlat is its content margins plus borders. Zeroing the margins to make
## a thin track therefore collapses it to nothing and leaves a grabber floating
## on empty background -- the margins are the thickness.
const TRACK_HALF_THICKNESS := 3


static func _build_sliders(theme: Theme) -> void:
	for type in ["HSlider", "VSlider"]:
		# Explicitly typed: `type` comes from an untyped array literal, so it is
		# a Variant and `:=` cannot infer the comparison's result.
		var vertical: bool = type == "VSlider"
		theme.set_stylebox("slider", type,
			_track(BG_DEEP, BORDER, 1, vertical))
		theme.set_stylebox("grabber_area", type,
			_track(ACCENT_DEEP, Color(0, 0, 0, 0), 0, vertical))
		theme.set_stylebox("grabber_area_highlight", type,
			_track(ACCENT, Color(0, 0, 0, 0), 0, vertical))


static func _track(bg: Color, border_color: Color, border_width: int,
		vertical: bool) -> StyleBoxFlat:
	var box := _box(bg, border_color, TRACK_HALF_THICKNESS, border_width)
	# Thickness across the track, nothing along it.
	box.content_margin_top = 0.0 if vertical else float(TRACK_HALF_THICKNESS)
	box.content_margin_bottom = 0.0 if vertical else float(TRACK_HALF_THICKNESS)
	box.content_margin_left = float(TRACK_HALF_THICKNESS) if vertical else 0.0
	box.content_margin_right = float(TRACK_HALF_THICKNESS) if vertical else 0.0
	return box


static func _build_tree(theme: Theme) -> void:
	var bg := _box(BG_PANEL, BORDER, RADIUS_LARGE, 1)
	theme.set_stylebox("panel", "Tree", bg)
	theme.set_stylebox("focus", "Tree", _box(Color(0, 0, 0, 0), ACCENT, RADIUS_LARGE, 1))
	theme.set_stylebox("selected", "Tree", _box(ACCENT_SOFT, Color(0, 0, 0, 0), 4))
	theme.set_stylebox("selected_focus", "Tree", _box(ACCENT_SOFT, ACCENT, 4, 1))
	theme.set_stylebox("hovered", "Tree", _box(BG_HOVER, Color(0, 0, 0, 0), 4))
	theme.set_color("font_color", "Tree", TEXT_DIM)
	theme.set_color("font_selected_color", "Tree", Color.WHITE)
	theme.set_color("guide_color", "Tree", Color(BORDER, 0.5))
	theme.set_font_size("font_size", "Tree", FONT_SIZE)
	theme.set_constant("v_separation", "Tree", 5)
	theme.set_constant("item_margin", "Tree", 14)


static func _build_scrollbars(theme: Theme) -> void:
	for type in ["VScrollBar", "HScrollBar"]:
		theme.set_stylebox("scroll", type, _box(Color(0, 0, 0, 0.25), Color(0, 0, 0, 0), 4))
		theme.set_stylebox("grabber", type, _box(BORDER_STRONG, Color(0, 0, 0, 0), 4))
		theme.set_stylebox("grabber_highlight", type, _box(TEXT_FAINT, Color(0, 0, 0, 0), 4))
		theme.set_stylebox("grabber_pressed", type, _box(ACCENT, Color(0, 0, 0, 0), 4))


static func _build_misc(theme: Theme) -> void:
	theme.set_stylebox("panel", "TooltipPanel", _box(BG_DEEP, BORDER_STRONG, RADIUS, 1))
	theme.set_color("font_color", "TooltipLabel", TEXT)
	theme.set_font_size("font_size", "TooltipLabel", FONT_SIZE_SMALL)

	theme.set_stylebox("panel", "ProgressBar", _box(BG_DEEP, BORDER, 4, 1))
	theme.set_stylebox("fill", "ProgressBar", _box(ACCENT_DEEP, Color(0, 0, 0, 0), 4))


## Build and write the theme to disk. Returns the save error code.
static func write() -> int:
	var theme := build()
	var error := ResourceSaver.save(theme, THEME_PATH)
	if error != OK:
		push_error("[theme] could not save %s (%s)" % [THEME_PATH, error_string(error)])
	return error
