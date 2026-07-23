extends RefCounted
class_name OSimViewPresets

## Named looks for the viewport.
##
## A preset dropdown buys far more perceived polish per click than twenty
## individual sliders, and it gives the web deploy a defensible default instead
## of whatever the scene file happened to contain. The panel still exposes every
## field underneath; these are just good starting points.

const STUDIO := "Studio"
const BLUEPRINT := "Blueprint"
const DARK := "Dark"
const PRINT := "Print"

const NAMES: Array[String] = [STUDIO, BLUEPRINT, DARK, PRINT]


## Build a preset by name. Falls back to Studio for an unknown name so a stale
## config file cannot leave the viewport unstyled.
static func make(preset_name: String) -> OSimViewSettings:
	match preset_name:
		BLUEPRINT:
			return _blueprint()
		DARK:
			return _dark()
		PRINT:
			return _print()
		_:
			return _studio()


## The default. Neutral cool grey, grounded, key light over the shoulder.
static func _studio() -> OSimViewSettings:
	return OSimViewSettings.new()


## Technical-drawing look: cool blue field, brighter grid, flat lighting so the
## geometry reads as line work rather than as a lit object.
static func _blueprint() -> OSimViewSettings:
	var settings := OSimViewSettings.new()
	settings.background_top = Color(0.106, 0.169, 0.263)
	settings.background_bottom = Color(0.043, 0.075, 0.129)
	settings.floor_color = Color(0.075, 0.125, 0.200)
	settings.floor_line_color = Color(0.310, 0.500, 0.700)
	settings.floor_major_every = 5.0
	settings.ambient_color = Color(0.65, 0.75, 0.90)
	settings.ambient_energy = 0.85
	settings.key_energy = 0.85
	settings.fill_energy = 0.55
	settings.rim_energy = 0.35
	settings.shadows_enabled = false
	settings.ssao_enabled = false
	return settings


## Near-black surround so the model carries all the attention. The floor stays,
## but only just -- enough to anchor the model without drawing the eye.
static func _dark() -> OSimViewSettings:
	var settings := OSimViewSettings.new()
	settings.background_top = Color(0.078, 0.078, 0.086)
	settings.background_bottom = Color(0.020, 0.020, 0.024)
	settings.floor_color = Color(0.055, 0.055, 0.063)
	settings.floor_line_color = Color(0.145, 0.145, 0.165)
	settings.ambient_color = Color(0.35, 0.35, 0.42)
	settings.ambient_energy = 0.40
	settings.key_energy = 1.6
	settings.rim_energy = 1.0
	settings.glow_enabled = true
	return settings


## Light background for figures that end up on paper or a white slide.
##
## The light rig is dialled well down here, which looks wrong written out but is
## the point: bone albedo is already 0.85 and the floor is near-white, so the
## energies that flatter a dark surround drive both straight to clipped white and
## the skeleton disappears into the page. Bright backgrounds need *less* light,
## not more. The background itself is unlit (BG_COLOR is drawn as-is), so only
## the floor and the model respond to these.
static func _print() -> OSimViewSettings:
	var settings := OSimViewSettings.new()
	settings.background_mode = OSimViewSettings.BackgroundMode.SOLID
	settings.background_color = Color(0.929, 0.933, 0.941)
	settings.background_top = Color(0.965, 0.965, 0.972)
	settings.background_bottom = Color(0.878, 0.882, 0.898)
	settings.floor_color = Color(0.520, 0.533, 0.557)
	settings.floor_line_color = Color(0.376, 0.388, 0.416)
	settings.ambient_color = Color(0.85, 0.85, 0.88)
	settings.ambient_energy = 0.30
	settings.key_energy = 0.75
	settings.fill_energy = 0.22
	settings.rim_energy = 0.12
	settings.ssao_enabled = true
	settings.glow_enabled = false
	return settings
