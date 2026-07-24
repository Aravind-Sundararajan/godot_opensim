extends Resource
class_name OSimViewSettings

## Everything about how the viewport *looks*, in one place.
##
## The rule that makes this worth having: no widget touches the Environment, the
## lights or the floor directly. A control writes a field here, then calls
## OSimScenePresentation.apply(). That keeps appearance state readable and
## assertable without a window -- the headless suite can check a preset round
## trips through the config file the same way it checks transforms.
##
## Mirrors the discipline of OpenSimScene.apply_frame(): one seam, one direction.

enum BackgroundMode { SOLID, GRADIENT }
enum FloorStyle { GRID, CHECKER, SOLID }
## Where the floor sits. AUTO drops it at the bottom of the model's bounds, which
## looks grounded for any model; GROUND pins it to y=0, the convention gait
## models are built to; MANUAL uses floor_height verbatim.
enum FloorPlacement { AUTO, GROUND, MANUAL }

# -- Background ---------------------------------------------------------------
@export var background_mode: BackgroundMode = BackgroundMode.GRADIENT
@export var background_color := Color(0.149, 0.149, 0.149)
@export var background_top := Color(0.204, 0.227, 0.267)
@export var background_bottom := Color(0.063, 0.071, 0.086)

# -- Floor --------------------------------------------------------------------
@export var floor_visible := true
@export var floor_style: FloorStyle = FloorStyle.GRID
@export var floor_color := Color(0.180, 0.196, 0.220)
@export var floor_line_color := Color(0.300, 0.330, 0.380)
## Metres per grid cell. 0.1 m reads well at human scale.
@export var floor_cell := 0.1
## Every Nth line is drawn heavier.
@export var floor_major_every := 10.0
## Side length of the floor quad, metres. Wants to be comfortably past fade_end
## so the quad's own edge is never visible.
@export var floor_size := 40.0
## Distance from the camera at which the floor has fully dissolved into the
## background. Without this the grid tiles to a hard horizon line.
@export var floor_fade_start := 1.5
@export var floor_fade_end := 9.0
@export var floor_placement: FloorPlacement = FloorPlacement.AUTO
@export var floor_height := 0.0

# -- Lighting -----------------------------------------------------------------
@export var key_energy := 1.35
## Pitch then yaw, degrees. Default is the standard over-the-shoulder key.
@export var key_angle := Vector2(-45.0, -35.0)
@export var fill_energy := 0.45
@export var fill_angle := Vector2(-15.0, 130.0)
@export var rim_energy := 0.7
@export var rim_angle := Vector2(-10.0, 190.0)
@export var ambient_color := Color(0.6, 0.6, 0.65)
@export var ambient_energy := 0.55
@export var shadows_enabled := true

# -- Rendering ----------------------------------------------------------------
## Note: the web build runs the Compatibility renderer, which implements SSAO by
## its own approximation rather than the Forward+ one. Tune these against a web
## export, not a desktop screenshot.
@export var ssao_enabled := true
@export var glow_enabled := false
@export var tonemap := 2  # Environment.TONE_MAPPER_FILMIC

# -- Per-category appearance ---------------------------------------------------
#
# category name -> {"color": Color, "opacity": float, "size": float}. Only
# categories the user has actually overridden appear here; an absent category
# keeps whatever its visualizer chose, so presets stay meaningful and a model
# with no overrides looks exactly as before. Keys within an entry are optional
# too -- setting only "opacity" leaves the visualizer's colour alone.
@export var category_appearance: Dictionary = {}


## The override entry for `category`, or an empty dictionary.
func category_override(category: String) -> Dictionary:
	return category_appearance.get(category, {})


## Set one field of a category's override. Passing null clears that field, and
## clearing the last field drops the category so it reverts to its visualizer.
func set_category_override(category: String, key: String, value) -> void:
	var entry: Dictionary = category_appearance.get(category, {}).duplicate()
	if value == null:
		entry.erase(key)
	else:
		entry[key] = value
	if entry.is_empty():
		category_appearance.erase(category)
	else:
		category_appearance[category] = entry


## Flat string->Variant form for ConfigFile. Colors and Vector2s survive
## ConfigFile round-tripping natively, so no packing is needed.
func to_dict() -> Dictionary:
	var out := {}
	for property in get_property_list():
		if property["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE \
				and property["usage"] & PROPERTY_USAGE_STORAGE:
			out[property["name"]] = get(property["name"])
	return out


## Restore from to_dict(). Unknown keys are ignored and missing keys keep their
## default, so an older config file loads cleanly after new fields are added.
func from_dict(data: Dictionary) -> void:
	var known := {}
	for property in get_property_list():
		if property["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE:
			known[property["name"]] = true
	for key in data:
		if known.has(key):
			set(key, data[key])


func duplicate_settings() -> OSimViewSettings:
	var copy := OSimViewSettings.new()
	copy.from_dict(to_dict())
	return copy
