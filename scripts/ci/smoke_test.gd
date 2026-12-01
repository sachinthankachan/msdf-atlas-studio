extends SceneTree

var _gen = null
var _phase: int = 0
var _start_ms: int = 0
var _done: bool = false
var _ok: bool = false
var _err: String = ""
var _img: Image = null
var _meta: Dictionary = {}

func _initialize() -> void:
	if not ClassDB.class_exists("MSDFGenerator"):
		printerr("MSDFGenerator class not registered")
		quit(1)
		return

	_gen = ClassDB.instantiate("MSDFGenerator")
	if not _gen or not _gen.load_font_file("res://assets/fonts/DejaVuSans.ttf"):
		printerr("Failed to load bundled font")
		quit(1)
		return

	var cps := PackedInt32Array([65, 66, 67, 84, 86, 97, 111])
	_gen.set_unicode_ranges(cps)
	_gen.configure_atlas({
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

	_gen.generation_completed.connect(_on_completed)
	_gen.generation_failed.connect(_on_failed)

	# verify cancel followed immediately by generate_async completes cleanly
	_gen.generate_async()
	_gen.cancel()
	_start_ms = Time.get_ticks_msec()
	_gen.generate_async()

func _on_completed(img: Image, meta: Dictionary) -> void:
	_done = true
	_ok = true
	_img = img
	_meta = meta

func _on_failed(msg: String) -> void:
	_done = true
	_ok = false
	_err = msg

func _process(_delta: float) -> bool:
	if _phase != 0:
		return false

	if not _done:
		if Time.get_ticks_msec() - _start_ms > 15000:
			printerr("Generation timed out")
			quit(1)
			return true
		return false

	_phase = 1
	if not _ok:
		printerr("Generation failed: ", _err)
		quit(1)
		return true

	if not _img or _img.is_empty() or _meta.get("glyphs", []).size() != 7:
		printerr("Unexpected generated atlas output")
		quit(1)
		return true

	if JsonExporter.get_json_string(_meta).is_empty():
		printerr("JSON export empty")
		quit(1)
		return true
	if BMFontExporter.generate_text(_meta, "atlas.png").is_empty():
		printerr("BMFont text export empty")
		quit(1)
		return true
	if BMFontExporter.generate_xml(_meta, "atlas.png").is_empty():
		printerr("BMFont XML export empty")
		quit(1)
		return true
	if CHeaderExporter.generate_header(_meta, "test_font").is_empty():
		printerr("C header export empty")
		quit(1)
		return true

	var rel := MSDFProjectManager.make_relative_path("/tmp/fonts/DejaVuSans.ttf", "/tmp/projects")
	if rel != "../fonts/DejaVuSans.ttf":
		printerr("Unexpected relative path: ", rel)
		quit(1)
		return true

	var kerning := KerningExtractor.extract_kerning("res://assets/fonts/DejaVuSans.ttf", PackedInt32Array([65, 84, 86, 97, 111]))
	print("Smoke test passed: ", _meta.get("glyphs", []).size(), " glyphs, ", kerning.size(), " kerning pairs")
	quit(0)
	return true
