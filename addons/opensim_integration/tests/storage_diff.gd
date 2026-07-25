extends Node

## Numeric diff of two OpenSim result files, driven from the command line.
##
##   godot --headless --path godot_opensim \
##       res://addons/opensim_integration/tests/storage_diff.tscn -- A.sto B.sto [...]
##
## Arguments are taken in pairs, so several columns of the validation table can
## be produced in one invocation. Exits non-zero if any pair disagrees by more
## than TOLERANCE, which makes it usable as a check and not just a report.
##
## This exists because the two things worth diffing live in different places:
## our glue's output against the stock 4.6 CLI's (does the glue drive OpenSim
## the same way the reference implementation does?), and native output against
## web (does WebAssembly compute the same answer?). Both are "two .sto files on
## disk", so neither needs its own harness.

## OpenSim writes .sto to 8 decimal places, so this is agreement to the
## precision the files actually carry. Note that a pass here is a claim about
## absolute error; max_rel_error is reported alongside because joint moments run
## to hundreds of N*m while activations are O(1).
const TOLERANCE := 1e-6


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2 or args.size() % 2 != 0:
		push_error("expected an even number of paths (A B [A B ...]), got %d" % args.size())
		get_tree().quit(2)
		return

	var worst := 0.0
	var failures := 0
	var pairs: Array = []

	for i in range(0, args.size(), 2):
		var a: String = args[i]
		var b: String = args[i + 1]
		var d: Dictionary = GodotOpenSimTools.compare_storage(a, b)
		# Both comparisons, because the DIFFERENCE between them is the diagnostic:
		# positional-large / aligned-small means the two files simply sit on
		# different sample grids, while both-large means the values really differ.
		var al: Dictionary = GodotOpenSimTools.compare_storage_aligned(a, b)
		print("  aligned:    rows=%s cols=%s max_abs=%s max_rel=%s worst=%s t=%s..%s skipped_cols=%s %s" % [
			al["rows"], al["columns"], al["max_abs_error"], al["max_rel_error"],
			al["worst_column"], al["t_start"], al["t_end"], al["skipped_columns"],
			"" if str(al["error"]).is_empty() else "error=" + str(al["error"]),
		])

		var abs_err := float(d["max_abs_error"])
		# ok=false means the files could not be read or were empty -- that is a
		# failure, not a zero-error match. Guard on it before trusting abs_err.
		var ok: bool = bool(d["ok"]) and abs_err >= 0.0 \
			and abs_err < TOLERANCE and int(d["rows"]) > 0
		if not ok:
			failures += 1
		else:
			worst = maxf(worst, abs_err)

		print("%s\n  vs %s" % [a, b])
		print("  rows=%d columns=%d max_abs_error=%s max_rel_error=%s worst_column=%s%s" % [
			d["rows"], d["columns"], d["max_abs_error"], d["max_rel_error"],
			d["worst_column"], "" if str(d["error"]).is_empty() else "  error=" + str(d["error"]),
		])
		# RMS is the statistic to quote: max_abs_error above is one worst frame,
		# which a single badly-conditioned instant in one weakly-observable DOF
		# can set for the whole file.
		print("  rms=%s  worst normalised column: %s at %s%% of its range" % [
			d["rms_error"], d["worst_rms_column"], d["worst_rms_pct"],
		])
		print("  ", "MATCH" if ok else "MISMATCH")

		pairs.append({
			"a": a, "b": b, "ok": ok,
			"rows": d["rows"], "columns": d["columns"],
			"max_abs_error": d["max_abs_error"],
			"max_rel_error": d["max_rel_error"],
			"worst_column": d["worst_column"],
			"rms_error": d["rms_error"],
			"worst_rms_column": d["worst_rms_column"],
			"worst_rms_pct": d["worst_rms_pct"],
			"columns_detail": d["columns_detail"],
			"error": d["error"],
		})

	print("--- %d of %d pair(s) matched within %s (worst %s) ---" % [
		pairs.size() - failures, pairs.size(), TOLERANCE, worst])

	var f := FileAccess.open("user://storage_diff.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({
			"tolerance": TOLERANCE, "failures": failures, "pairs": pairs,
		}, " "))
		f.close()

	get_tree().quit(0 if failures == 0 else 1)
