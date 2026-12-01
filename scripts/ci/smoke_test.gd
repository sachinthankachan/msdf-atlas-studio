extends SceneTree

func _init() -> void:
	if not ClassDB.class_exists("MSDFGenerator"):
		printerr("MSDFGenerator class not registered")
		quit(1)
		return

	var gen = ClassDB.instantiate("MSDFGenerator")
	if not gen or not gen.load_font_file("res://assets/fonts/DejaVuSans.ttf"):
		printerr("Failed to load bundled font")
		quit(1)
		return

	var cps := PackedInt32Array([65, 66, 67, 84, 111])
	gen.set_unicode_ranges(cps)
	gen.configure_atlas({
		"field_type": 2,
		"texture_width": 256,
		"texture_height": 256,
		"auto_size": false,
		"pixel_range": 4.0,
		"glyph_padding": 2,
		"edge_coloring_angle": 3.0,
		"miter_limit": 1.0,
		"packing_method": 0
	})

	var state := {"done": false, "ok": false, "err": ""}
	gen.generation_completed.connect(func(img: Image, meta: Dictionary):
		state["done"] = true
		state["img"] = img
		state["meta"] = meta
		state["ok"] = true
	)
	gen.generation_failed.connect(func(msg: String):
		state["done"] = true
		state["err"] = msg
	)

	gen.generate_async()
	var start_ms := Time.get_ticks_msec()
	while not state["done"] and Time.get_ticks_msec() - start_ms < 10000:
		OS.delay_msec(10)
		process_frame.emit()

	if not state["done"] or not state["ok"]:
		printerr("Generation failed or timed out: ", state["err"])
		quit(1)
		return

	var img: Image = state["img"]
	var meta: Dictionary = state["meta"]
	if not img or img.is_empty() or meta.get("glyphs", []).size() != cps.size():
		printerr("Unexpected generated atlas output")
		quit(1)
		return

	if JsonExporter.get_json_string(meta).is_empty():
		printerr("JSON export empty")
		quit(1)
		return
	if BMFontExporter.generate_text(meta, "atlas.png").is_empty():
		printerr("BMFont text export empty")
		quit(1)
		return
	if BMFontExporter.generate_xml(meta, "atlas.png").is_empty():
		printerr("BMFont XML export empty")
		quit(1)
		return
	if CHeaderExporter.generate_header(meta, "test_font").is_empty():
		printerr("C header export empty")
		quit(1)
		return

	print("Smoke test passed: ", meta.get("glyphs", []).size(), " glyphs")
	quit(0)
