# godot_opensim — OpenSim 4.6 Viewer & Addon for Godot 4

The Godot 4 project and `opensim_integration` addon for [gd-osim](https://github.com/Aravind-Sundararajan/gd-osim), running **OpenSim 4.6** and **Simbody 3.9.0** natively on desktop (**Linux, macOS, Windows**) and client-side in the browser (**WebAssembly**).

## Showcase

![Arm26 forward dynamics playback with muscle activation in the Godot 4 viewer](docs/media/arm26_motion.gif)

*Arm26 forward-dynamics playback with live muscle activation coloring ([WebM video](docs/media/arm26_motion.webm)).*

![Godot 4 OpenSim GUI overview](docs/media/gui_overview.png)

*Interactive viewer: model outliner, 3D viewport, coordinate sliders, inspector, and motion transport.*

![Body selection, coordinate frames, mass centers, and inspector](docs/media/gui_activation_inspector.png)

*Selecting `r_ulna_radius_hand` in the outliner or 3D viewport highlights the body, displays its transform and mesh count in the Inspector, and toggles coordinate frames, mass centers, and muscle activations.*

![Appearance customization dialog](docs/media/gui_appearance_panel.png)

*Built-in Appearance dialog (`View -> Appearance...`) with lighting presets, category overrides, background gradient, and floor grid controls.*

## Quick Start

```bash
# Populate Godot's global class_name cache (run once after cloning)
godot --headless --path . --import

# Run the GDExtension ABI smoke test
godot --headless --path . --script abi_smoke.gd

# Run the integration test suite
godot --headless --path . res://addons/opensim_integration/tests/phase_test.tscn

# Launch the interactive viewer
godot --path .
```

See [addons/opensim_integration/README.md](addons/opensim_integration/README.md) for the GDExtension API, OpenSim tool bindings, and test scene documentation.
