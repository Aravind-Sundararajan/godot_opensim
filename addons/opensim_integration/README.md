# OpenSim Integration for Godot

A GDExtension that embeds [OpenSim](https://opensim.stanford.edu/) — the
musculoskeletal modelling and simulation library — directly inside Godot, on the
desktop **and in the browser via WebAssembly**.

OpenSim is statically linked into the extension. There is no external OpenSim
install, no executable path to configure, and nothing is uploaded to a server:
the solver itself runs in-process, including in a web export.

## What this actually is

A binding layer, not a reimplementation. Every number produced here comes from
OpenSim's own solver and tool code, which is what makes results comparable to a
desktop OpenSim run — and, where checked against OpenSim 4.6's own command-line
tools, identical to them.

41 OpenSim types are exposed to GDScript (`GodotOpenSimModel`,
`GodotOpenSimCoordinate`, `GodotOpenSimInverseKinematicsSolver`,
`GodotOpenSimProbe`, …), plus hand-written glue:

| class | purpose |
|---|---|
| `GodotOpenSimTools` | run OpenSim's analysis tools from a setup XML; diff results |
| `GodotOpenSimAnalysisDriver` | step OpenSim analyses one frame at a time without blocking the UI |
| `GodotOpenSimRenderData` | extract contacts, forces and wrap objects for rendering |
| `GodotOpenSimPoseSolver` | interactive IK drag-to-pose solver |
| `GodotOpenSimOptimizerProbe` | build identity + numerical diagnostics |

## Requirements

- Godot 4.5 or newer (`compatibility_minimum = 4.5`)
- A prebuilt extension binary in `bin/` for your platform

Web exports additionally need Godot's **dlink, no-threads** web template and the
**standard** Godot editor — the Mono build ships no dlink templates.

## Running OpenSim's tools

`GodotOpenSimTools.run_tool()` drives ScaleTool, InverseKinematicsTool,
InverseDynamicsTool, AnalyzeTool (which is what runs StaticOptimization,
JointReaction, MuscleAnalysis and the metabolics probes), ForwardTool, RRATool,
CMCTool, and the OpenSense IMU tools — from their unmodified setup XML.

```gdscript
# work_dir is chdir'd into first: every OpenSim tool resolves the paths inside
# its setup XML relative to the process cwd.
var result := GodotOpenSimTools.run_tool(work_dir, "subject01_Setup_IK.xml")
print(result["ran"], " in ", result["elapsed_ms"], " ms")

# Numeric diff, column by column -- how "it ran" becomes "it computed the same
# answer as the reference".
var diff := GodotOpenSimTools.compare_storage(produced_path, baseline_path)
print(diff["max_abs_error"], " worst: ", diff["worst_column"])
```

On web, inputs must be copied out of the `res://` pack into `user://` first.
OpenSim opens files through the Emscripten filesystem and cannot see pack
contents at all.

### One caveat that matters

`run_tool()` **blocks**. On web that means it blocks the single browser thread
for the duration of the solve — measured at ~36 s for Arm26 CMC — during which
the page is unresponsive. It is appropriate for batch and benchmark use. For
interactive use, drive `GodotOpenSimAnalysis` (`begin`/`step`/`end`) or the
`InverseKinematicsSolver`/`InverseDynamicsSolver` bindings a frame at a time
instead.

## Tests

Headless scenes under `tests/`, each runnable directly:

```bash
godot --headless --path godot_opensim res://addons/opensim_integration/tests/so_validation.tscn
```

| scene | what it checks |
|---|---|
| `benchmark_sweep` | every runnable setup in the OpenSim 4.6 example corpus, timed |
| `so_validation` | StaticOptimization against a native baseline |
| `metabolics_demo` | metabolic cost, joint reactions and muscle forces |
| `storage_diff` | ad-hoc numeric diff of two `.sto`/`.mot` files |
| `pipeline_test` | chained Scale → IK → ID |
| `muscle_probe`, `optimizer_probe` | numerical diagnostics |

Release web builds swallow stdout, so these scenes also publish their results to
`window.__osim_*` via `JavaScriptBridge` for reading with a JS eval.

### Getting the model data

`models/Benchmark/` and the metabolics inputs are **not** tracked: they are ~27 MB
assembled from OpenSim's own example models, fully regenerable, and tracking them
would mean redistributing third-party models that carry their own citation and
licence terms. The one authored file, `models/Metabolics/metabolics_Setup_Analyze.xml`,
IS tracked.

From the repository root, with OpenSim 4.6's example models installed:

```bash
python scripts/stage_bench.py
python scripts/stage_metabolics.py
```

Set `OPENSIM_MODELS` if they are not at `~/Documents/OpenSim/4.6/Models`. Then run
the sweep natively once and stage its outputs as the comparison baselines:

```bash
python scripts/stage_baseline.py
```

## Credits and licence

Licensed under the **Apache License, Version 2.0** (see [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt)).

OpenSim and Simbody are developed by Stanford University and the OpenSim Initiative and are licensed under Apache 2.0. Sample musculoskeletal models and bone meshes (`Arm26`, `Gait2354`) are licensed by their authors under **CC BY 3.0**. This addon is an independent community integration and is not affiliated with or endorsed by Stanford University or the OpenSim Project.
