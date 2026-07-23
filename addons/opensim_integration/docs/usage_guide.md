# OpenSim Integration for Godot - Usage Guide

This guide explains how to use the OpenSim Integration addon for Godot to work with musculoskeletal models in your projects.

## Table of Contents

1. [Getting Started](#getting-started)
2. [Loading Models](#loading-models)
3. [Visualizing Models](#visualizing-models)
4. [Running Simulations](#running-simulations)
5. [Exporting Models](#exporting-models)
6. [API Reference](#api-reference)

## Getting Started

After installing and enabling the addon:

1. The OpenSim dock panel will appear in the right side of the editor
2. Configure the addon settings first:
   - Click the "Settings" button
   - Set the path to your OpenSim executable
   - Optionally set a default models directory

## Loading Models

There are several ways to load an OpenSim model:

### From the Dock Panel

1. Enter the path to the .osim file in the path field, or click "Browse" to select it
2. Click "Load Model"
3. The model will be loaded and added to the recent models list

### From GDScript

```gdscript
# Get the OpenSim handler
var opensim_handler = load("res://addons/opensim_integration/scripts/opensim_handler.gd").new()

# Connect to signals if needed
opensim_handler.model_loaded.connect(_on_model_loaded)
opensim_handler.error_occurred.connect(_on_error_occurred)

# Load a model
opensim_handler.load_model("path/to/your/model.osim")

# Handle the loaded model
func _on_model_loaded(model_name):
    print("Loaded model: " + model_name)
```

## Visualizing Models

### Using the Model Viewer

The addon includes a model viewer scene that you can use in your projects:

1. Instance the model viewer scene: `res://addons/opensim_integration/ui/model_viewer.tscn`
2. Get a reference to the visualizer:
   ```gdscript
   var visualizer = $ModelViewer/ModelVisualizer
   ```
3. Visualize a model:
   ```gdscript
   visualizer.visualize_model(model_data)
   ```

### Creating a Custom Visualizer

You can also create your own visualization system by using the model data:

```gdscript
func visualize_custom(model_data):
    # Access model components
    for bone in model_data.bones:
        # Create a mesh for the bone
        var bone_mesh = create_bone_mesh(bone)
        add_child(bone_mesh)
    
    for muscle in model_data.muscles:
        # Create a mesh for the muscle
        var muscle_mesh = create_muscle_mesh(muscle)
        add_child(muscle_mesh)
```

## Running Simulations

### Basic Simulation

To run a basic simulation:

1. Load a model
2. Set up simulation parameters:
   ```gdscript
   var parameters = {
       "duration": 1.0,
       "step_size": 0.01,
       "initial_states": {...}
   }
   ```
3. Run the simulation:
   ```gdscript
   opensim_handler.run_simulation(parameters)
   ```
4. Handle the results:
   ```gdscript
   func _on_simulation_completed(results):
       # Process simulation results
       var time_series = results.data.time
       var positions = results.data.positions
       # etc.
   ```

### Advanced Simulation Options

For more advanced simulations:

```gdscript
# Forward dynamics
var controls = [...]  # Muscle excitations over time
var results = opensim_handler.run_forward_dynamics(controls, 2.0, 0.01)

# Inverse dynamics
var kinematics = [...]  # Joint angles over time
var forces = opensim_handler.run_inverse_dynamics(kinematics)
```

## Exporting Models

To export a model for use in Godot:

```gdscript
# Export to a file
opensim_handler.export_model_to_godot("res://models/exported_model.json")

# Load the exported model later
var file = FileAccess.open("res://models/exported_model.json", FileAccess.READ)
var model_json = file.get_as_text()
file.close()
var model_data = JSON.parse_string(model_json)
```

## API Reference

### OpenSimHandler

- `load_model(path: String) -> bool`: Loads an OpenSim model
- `run_simulation(parameters: Dictionary) -> bool`: Runs a simulation
- `export_model_to_godot(path: String) -> bool`: Exports a model to Godot format
- `run_forward_dynamics(controls: Array, duration: float, step_size: float) -> Dictionary`: Runs forward dynamics
- `run_inverse_dynamics(kinematics: Array) -> Dictionary`: Runs inverse dynamics
- `compute_muscle_activations(states: Array) -> Dictionary`: Computes muscle activations

### ModelVisualizer

- `visualize_model(model: Dictionary)`: Visualizes a model
- `clear_visualization()`: Clears the current visualization
- `set_muscle_activation(muscle_name: String, activation: float)`: Sets muscle activation level

### OpenSimParser

- `parse_osim_file(path: String) -> Dictionary`: Parses an OpenSim file

## Troubleshooting

If you encounter issues:

1. Check that the OpenSim executable path is correctly set
2. Verify that your .osim file is valid
3. Check the Godot console for error messages
4. Make sure you have the required OpenSim dependencies installed 