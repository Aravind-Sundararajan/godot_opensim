# OpenSim Integration for Godot

This addon enables you to load, visualize, and simulate musculoskeletal models from OpenSim within the Godot game engine.

## Features

- Load OpenSim musculoskeletal models (.osim files)
- Visualize models in 3D with bones, joints, and muscles
- Run simulations and visualize results
- Export models to Godot-compatible format
- Settings management for OpenSim executable path and models directory

## Installation

1. Copy the `opensim_integration` folder to your project's `addons` directory
2. Enable the plugin in Godot: Project > Project Settings > Plugins > Enable "OpenSim Integration"

## Requirements

- Godot 4.x
- OpenSim installed on your system (for simulation features)

## Setup

1. After enabling the plugin, you'll see an "OpenSim Integration" dock in the editor's right panel
2. Click the "Settings" button and set the path to your OpenSim executable
3. Optionally, set a default directory for OpenSim models

## Usage

### Loading Models

1. Browse to select an OpenSim model file (.osim)
2. Click "Load Model" to parse and load the model
3. The model will appear in the recent models list

### Running Simulations

1. Load a model
2. Click "Run Simulation" to run a forward dynamics simulation
3. The results will be displayed in the viewport

### Exporting Models

1. Load a model
2. Click "Export to Godot" to export the model as a Godot-compatible resource
3. Choose a location to save the exported file

## Integration with Godot

You can use the exported models in your Godot projects for:

- Character animation
- Biomechanical simulation
- Educational applications
- Research visualization

## License

This addon is provided under the MIT License.

## Credits

This addon was created to integrate OpenSim with Godot. 
OpenSim is developed by the OpenSim Initiative (https://opensim.stanford.edu/).

## Support

For issues, feature requests, or contributions, please visit the GitHub repository. 