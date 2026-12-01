class_name KerningExtractor
extends RefCounted

static func _is_valid_unicode(cp: int) -> bool:
	return cp >= 0 and cp <= 0x10FFFF and (cp < 0xD800 or cp > 0xDFFF)

static func _load_font_resource(font_path: String) -> FontFile:
	if font_path.is_empty():
		return null

	if font_path.begins_with("res://") and ResourceLoader.exists(font_path):
		var res: Resource = ResourceLoader.load(font_path)
		if res is FontFile:
			return res as FontFile

	if FileAccess.file_exists(font_path):
		var bytes: PackedByteArray = FileAccess.get_file_as_bytes(font_path)
		if not bytes.is_empty():
			if bytes.size() >= 4 and bytes[0] == 0x52 and bytes[1] == 0x53 and bytes[2] == 0x43 and bytes[3] == 0x43:
				if ResourceLoader.exists(font_path):
					var res: Resource = ResourceLoader.load(font_path)
					if res is FontFile:
						return res as FontFile
			var ff := FontFile.new()
			ff.data = bytes
			return ff

	if font_path.begins_with("res://"):
		var exe_dir: String = OS.get_executable_path().get_base_dir()
		var candidates: PackedStringArray = [
			exe_dir.path_join(font_path.trim_prefix("res://")),
			exe_dir.path_join(font_path.get_file())
		]
		for candidate in candidates:
			if FileAccess.file_exists(candidate):
				var bytes: PackedByteArray = FileAccess.get_file_as_bytes(candidate)
				if not bytes.is_empty():
					var ff := FontFile.new()
					ff.data = bytes
					return ff

	return null

static func prepare_kerning_state(font_path: String, codepoints: PackedInt32Array, em_size: int = 1000) -> Dictionary:
	var result: Array[Dictionary] = []
	if font_path.is_empty() or codepoints.size() < 2:
		return {"done": true, "kerning": result}

	var font: FontFile = _load_font_resource(font_path)
	if not font:
		return {"done": true, "kerning": result}

	var test_size: int = max(64, em_size)
	var glyph_indices: Dictionary = {}
	for cp in codepoints:
		if _is_kernable_codepoint(cp):
			var gid: int = font.get_glyph_index(test_size, cp, 0)
			if gid > 0:
				glyph_indices[cp] = gid

	var kernable_cps: Array = glyph_indices.keys()
	var kern_count: int = kernable_cps.size()
	if kern_count < 2:
		return {"done": true, "kerning": result}

	var ts: TextServer = TextServerManager.get_primary_interface()
	var font_rids: Array[RID] = font.get_rids()
	var font_rid: RID = font_rids[0] if not font_rids.is_empty() else RID()

	var glyph_to_cps: Dictionary = {}
	for cp in kernable_cps:
		var gid: int = glyph_indices[cp]
		if not glyph_to_cps.has(gid):
			glyph_to_cps[gid] = []
		glyph_to_cps[gid].append(cp)

	var pair_list: Array = []
	if font_rid.is_valid() and ts:
		pair_list = ts.font_get_kerning_list(font_rid, test_size)

	if not pair_list.is_empty():
		for p in pair_list:
			var g1: int = p.x
			var g2: int = p.y
			if glyph_to_cps.has(g1) and glyph_to_cps.has(g2):
				var k_vec: Vector2 = ts.font_get_kerning(font_rid, test_size, Vector2i(g1, g2))
				var adv_em: float = snappedf(k_vec.x / float(test_size), 0.0001)
				if absf(k_vec.x) > 0.05 and adv_em >= -0.35 and adv_em <= 0.35:
					for cp1 in glyph_to_cps[g1]:
						for cp2 in glyph_to_cps[g2]:
							result.append({
								"unicode1": cp1,
								"unicode2": cp2,
								"advance": adv_em
							})
		return {"done": true, "kerning": result}
	elif not font_rid.is_valid():
		for i in range(kern_count):
			var cp1: int = kernable_cps[i]
			var g1: int = glyph_indices[cp1]
			for j in range(kern_count):
				var cp2: int = kernable_cps[j]
				var g2: int = glyph_indices[cp2]
				var k_vec: Vector2 = font.get_kerning(0, test_size, Vector2i(g1, g2))
				var adv_em: float = snappedf(k_vec.x / float(test_size), 0.0001)
				if absf(k_vec.x) > 0.05 and adv_em >= -0.35 and adv_em <= 0.35:
					result.append({
						"unicode1": cp1,
						"unicode2": cp2,
						"advance": adv_em
					})
		return {"done": true, "kerning": result}

	# opentype gpos shaping pass if font lacks legacy kern table
	if ts and not font_rids.is_empty():
		var shaped: RID = ts.create_shaped_text()
		var single_shaped: RID = ts.create_shaped_text()
		var unkerned_adv: Dictionary = {}

		for cp in kernable_cps:
			ts.shaped_text_clear(single_shaped)
			ts.shaped_text_add_string(single_shaped, String.chr(cp), font_rids, test_size)
			ts.shaped_text_shape(single_shaped)
			unkerned_adv[cp] = ts.shaped_text_get_width(single_shaped)
		ts.free_rid(single_shaped)

		return {
			"done": false,
			"kerning": result,
			"ts": ts,
			"font": font,
			"font_rids": font_rids,
			"test_size": test_size,
			"kernable_cps": kernable_cps,
			"unkerned_adv": unkerned_adv,
			"shaped": shaped,
			"i": 0,
			"j": 0
		}

	return {"done": true, "kerning": result}

static func step_kerning_state(state: Dictionary, time_budget_usec: int = 8000) -> bool:
	if state.get("done", true):
		return true

	var ts: TextServer = state["ts"]
	var font_rids: Array[RID] = state["font_rids"]
	var test_size: int = state["test_size"]
	var kernable_cps: Array = state["kernable_cps"]
	var kern_count: int = kernable_cps.size()
	var unkerned_adv: Dictionary = state["unkerned_adv"]
	var shaped: RID = state["shaped"]
	var result: Array[Dictionary] = state["kerning"]

	var start_us: int = Time.get_ticks_usec()
	var i: int = state["i"]
	var j: int = state["j"]
	var checks: int = 0

	while i < kern_count:
		var cp1: int = kernable_cps[i]
		var a1: float = unkerned_adv.get(cp1, 0.0)
		if a1 <= 0.0:
			i += 1
			j = 0
			continue

		while j < kern_count:
			var cp2: int = kernable_cps[j]
			var a2: float = unkerned_adv.get(cp2, 0.0)
			if a2 > 0.0:
				ts.shaped_text_clear(shaped)
				ts.shaped_text_add_string(shaped, String.chr(cp1) + String.chr(cp2), font_rids, test_size)
				ts.shaped_text_shape(shaped)

				# make sure harfbuzz formed two distinct glyphs so we skip ligatures like fi
				var shaped_glyphs: Array = ts.shaped_text_get_glyphs(shaped)
				if shaped_glyphs.size() == 2:
					var pair_w: float = ts.shaped_text_get_width(shaped)
					var diff: float = pair_w - (a1 + a2)
					var adv_em: float = snappedf(diff / float(test_size), 0.0001)
					if absf(diff) > 0.1 and adv_em >= -0.35 and adv_em <= 0.35:
						result.append({
							"unicode1": cp1,
							"unicode2": cp2,
							"advance": adv_em
						})

			j += 1
			checks += 1
			if time_budget_usec > 0 and (checks % 64 == 0) and (Time.get_ticks_usec() - start_us >= time_budget_usec):
				state["i"] = i
				state["j"] = j
				return false

		i += 1
		j = 0

	cleanup_kerning_state(state)
	state["done"] = true
	return true

static func cleanup_kerning_state(state: Dictionary) -> void:
	if state.has("shaped") and state.has("ts"):
		var ts: TextServer = state["ts"]
		var shaped: RID = state["shaped"]
		if ts and shaped.is_valid():
			ts.free_rid(shaped)
			state["shaped"] = RID()

static func extract_kerning(font_path: String, codepoints: PackedInt32Array, em_size: int = 1000) -> Array[Dictionary]:
	var state: Dictionary = prepare_kerning_state(font_path, codepoints, em_size)
	if not state.get("done", true):
		step_kerning_state(state, 0)
	var out: Array[Dictionary] = []
	out.assign(state.get("kerning", []))
	return out

static func _is_kernable_codepoint(cp: int) -> bool:
	if not _is_valid_unicode(cp):
		return false
	if cp < 32 or (cp >= 127 and cp < 160):
		return false
	# cjk ideographs, hangul, and private use characters do not use pair kerning
	if (cp >= 0x2E80 and cp <= 0x9FFF) or (cp >= 0xAC00 and cp <= 0xD7AF) or (cp >= 0xE000 and cp <= 0xF8FF):
		return false
	return true
