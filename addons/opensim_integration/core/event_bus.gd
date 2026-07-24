extends Node

## Global signal bus for the OpenSim addon.
##
## Mirrors the EventBus in osim_render (api/managers/event_bus.py). Used for
## cross-panel UI synchronisation only -- the per-frame render path does NOT go
## through here, it is a direct call into OpenSimScene.apply_transforms().

## Emitted after a model and its state are ready. `info` carries
## {path, name, geometry_path, num_bodies, num_coordinates}.
signal model_loaded(info: Dictionary)
signal model_load_failed(path: String, error: String)
signal model_unloaded()

## A single coordinate was changed by the user (slider, script).
signal coordinate_changed(coordinate_name: String, value: float)

## A bulk pose was applied (motion playback, IK solve). `values` is
## {coordinate_name: radians_or_metres}.
signal pose_changed(values: Dictionary, marker_error: float)

## Drag-to-pose interaction boundaries (phase 6).
signal pose_drag_started(body_name: String)
signal pose_drag_ended(body_name: String)

## Selection sync between the outliner, the inspector and viewport picking.
## kind is one of "body", "joint", "marker", "muscle", "coordinate";
## an empty name clears the selection.
signal selection_changed(kind: String, item_name: String)

## Motion playback state.
signal motion_loaded(info: Dictionary)
## Ground reactions were loaded from an external file (or cleared, with an
## empty payload). Carries {path, plates, frames, peak}.
signal grf_loaded(info: Dictionary)
signal playback_state_changed(playing: bool)
signal playback_time_changed(time: float, frame_index: int)
