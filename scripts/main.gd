extends Node3D

# Rumah Angka Tujuh - PS1 analog horror, style kit: ps1-analog-horror-game-STYLE.md
# Kontrol: WASD jalan, mouse lihat, E interaksi, F senter, R restart
# Aturan style: low-res render, vertex wobble, dithering/noise, fog tebal,
# senter = resource, loading palsu, save point terbatas, entity menggantikan.

const WALK := 2.7
const RUN := 4.6
const MOUSE_SENS := 0.0022
const VIEW_RES := Vector2(320.0, 180.0)

const DOCS_NEEDED := 3

var player: CharacterBody3D
var cam: Camera3D
var torch: SpotLight3D
var head_bob := 0.0
var step_timer := 0.0

var battery := 100.0
var torch_on := false
var docs_read := 0
var key_item := false
var spawn_point := Vector3(15.0, 0.1, 20.5)
var exit_open := false
var state := "title"   # title | play | dead | win

var entity: Sprite3D
var entity_active := false
var entity_spots: Array = []
var entity_timer := 14.0
var stare := 0.0
var flicker_t := 0.0

var interact_target: Node = null
var doc_texts := [
	"CATATAN 1/4\npenghuni kamar 3 bilang angka tujuh\nmuncul tiap jam 7. jangan baca\ntiang malam. sudah terbaca.",
	"CATATAN 2/4\ntombol perekam = jangkar. balik\nsana kalau mulai aneh.\njangan percaya bayangan. dinding\npun bisa menggantikan.",
	"CATATAN 3/4\ntiga lembar cukup. pintu timur\nmembuka sendiri kalau kamu\nsudah tahu cukup banyak.\n3 dari 4. hitung.",
	"CATATAN 4/4\npemilik rumah tidak pernah ada.\nyang menandatangani surat ini\nadalah tangan yang sama\ndengan tanganmu. 7."
]

# --- shaders ---
const SNAP_SHADER := "shader_type spatial;\nuniform sampler2D tex : source_color, filter_nearest;\nuniform vec4 tint : source_color = vec4(1.0);\nuniform vec2 res = vec2(320.0, 180.0);\nvoid vertex() {\n\tvec4 rv = VIEW_MATRIX * vec4(VERTEX, 1.0);\n\tfloat d = max(0.1, -rv.z);\n\tvec2 px = vec2(2.0 * d / res.x, 2.0 * d / res.y);\n\trv.xy = floor(rv.xy / px + 0.5) * px;\n\tVERTEX = (INV_VIEW_MATRIX * rv).xyz;\n}\nvoid fragment() {\n\tvec4 t = texture(tex, UV);\n\tALBEDO = t.rgb * tint.rgb;\n\tROUGHNESS = 0.98;\n\tMETALLIC = 0.0;\n}\n"

const POST_SHADER := "shader_type canvas_item;\nuniform sampler2D screen_tex : hint_screen_texture, filter_nearest;\nuniform float seed_t = 0.0;\nuniform float dark = 0.0;\nfloat rnd(vec2 p){ return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }\nvoid fragment() {\n\tvec2 uv = SCREEN_UV;\n\tvec3 col = texture(screen_tex, uv).rgb;\n\tcol *= 0.86 + 0.14 * sin(uv.y * 1130.0);\n\tfloat n = rnd(uv * vec2(320.0, 180.0) + seed_t);\n\tcol += (n - 0.5) * (0.09 + dark * 0.22);\n\tfloat d = distance(uv, vec2(0.5));\n\tcol *= smoothstep(1.0, 0.30, d * 1.15);\n\tcol *= (1.0 - dark);\n\tCOLOR = vec4(col, 1.0);\n}\n"

var mat_cache := {}
var post_mat: ShaderMaterial
var ui: CanvasLayer
var title_panel: Control
var doc_panel: PanelContainer
var doc_label: Label
var hint_label: Label
var battery_bar: ColorRect
var battery_bg: ColorRect
var docs_label: Label
var rec_dot: ColorRect
var fade_rect: ColorRect
var win_panel: Control
var caught_flash: ColorRect

var snd_drone: AudioStreamPlayer
var snd_hiss: AudioStreamPlayer
var snd_step: AudioStreamPlayer
var snd_sting: AudioStreamPlayer
var snd_tape: AudioStreamPlayer
var snd_page: AudioStreamPlayer

var rng := RandomNumberGenerator.new()
var game_time := 0.0

func _ready() -> void:
	rng.randomize()
	get_viewport().scaling_3d_scale = 0.42
	_build_env()
	_build_level()
	_build_props()
	_build_player()
	_build_entity()
	_build_ui()
	_build_audio()
	_fake_loading()

func _snap_shader_mat(tex_name: String, tint: Color) -> ShaderMaterial:
	var ck := tex_name + str(tint)
	if mat_cache.has(ck):
		return mat_cache[ck]
	var sh := Shader.new()
	sh.code = SNAP_SHADER
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("tex", load("res://assets/%s.png" % tex_name))
	m.set_shader_parameter("tint", tint)
	m.set_shader_parameter("res", VIEW_RES)
	mat_cache[ck] = m
	return m

func _box(pos: Vector3, size: Vector3, mat: Material, collide := true) -> Node3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	add_child(mi)
	if collide:
		var sb := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var sh := BoxShape3D.new()
		sh.size = size
		cs.shape = sh
		sb.position = pos
		sb.add_child(cs)
		add_child(sb)
	return mi

func _wall_seg(x1: float, z1: float, x2: float, z2: float) -> void:
	var mid := Vector3((x1 + x2) * 0.5, 1.5, (z1 + z2) * 0.5)
	var len_x: float = absf(x2 - x1)
	var len_z: float = absf(z2 - z1)
	var size := Vector3(max(len_x, 0.3), 3.0, max(len_z, 0.3))
	_box(mid, size, _snap_shader_mat("wall", Color(1, 1, 1)))

func _build_env() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.008, 0.008, 0.010)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.05, 0.05, 0.06)
	env.ambient_light_energy = 0.35
	env.fog_enabled = true
	env.fog_light_color = Color(0.012, 0.012, 0.014)
	env.fog_density = 0.10
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

func _build_level() -> void:
	# floor + ceiling
	_box(Vector3(15, -0.25, 11), Vector3(31, 0.5, 23), _snap_shader_mat("floor", Color(1, 1, 1)))
	_box(Vector3(15, 3.25, 11), Vector3(31, 0.5, 23), _snap_shader_mat("ceiling", Color(1, 1, 1)))
	# outer walls (gap di x22..24, z=22 = pintu keluar)
	_wall_seg(0, 0, 30, 0)          # utara
	_wall_seg(0, 0, 0, 22)          # barat
	_wall_seg(30, 0, 30, 22)        # timur
	_wall_seg(0, 22, 22, 22)        # selatan kiri
	_wall_seg(24, 22, 30, 22)       # selatan kanan
	# sekat horizontal
	_wall_seg(0, 8, 12, 8)
	_wall_seg(14, 8, 30, 8)
	_wall_seg(0, 15, 18, 15)
	_wall_seg(20, 15, 30, 15)
	# sekat vertikal
	_wall_seg(10, 0, 10, 6)
	_wall_seg(20, 0, 20, 6)
	_wall_seg(8, 8, 8, 13)
	_wall_seg(22, 8, 22, 13)
	_wall_seg(15, 15, 15, 20)
	# pintu keluar (terkunci sampai docs >= 3)
	var exit_door := _box(Vector3(23, 1.5, 22), Vector3(2.0, 3.0, 0.4), _snap_shader_mat("door_locked", Color(1, 1, 1)))
	exit_door.name = "ExitDoor"
	# pintu terkunci dalam (kunci di lemari kamar timur-laut)
	var locked := _box(Vector3(22, 1.5, 10.7), Vector3(2.0, 3.0, 0.35), _snap_shader_mat("door", Color(0.7, 0.6, 0.55)))
	locked.name = "LockedDoor"
	var lock_sb := StaticBody3D.new()
	lock_sb.position = Vector3(22, 1.5, 10.7)
	lock_sb.name = "LockBody"
	var lc := CollisionShape3D.new()
	var ls := BoxShape3D.new()
	ls.size = Vector3(2.0, 3.0, 0.5)
	lc.shape = ls
	lock_sb.add_child(lc)
	add_child(lock_sb)

func _build_props() -> void:
	var wood := _snap_shader_mat("floor", Color(1.25, 1.05, 0.85))
	var metal := _snap_shader_mat("ceiling", Color(1.5, 1.5, 1.55))
	# meja / ranjang / lemari tersebar
	var props := [
		Vector3(5, 0.5, 4), Vector3(17, 0.5, 3.5), Vector3(26, 0.5, 5),
		Vector3(4, 0.5, 11.5), Vector3(26, 0.5, 11.5), Vector3(12, 0.5, 18.5),
		Vector3(25, 0.5, 18.5)
	]
	for p in props:
		_box(p, Vector3(1.6, 1.0, 0.8), wood)
	# lemari kunci (kamar timur-laut, N3)
	_box(Vector3(28.5, 1.0, 2.0), Vector3(0.9, 2.0, 1.6), metal)
	# dokumen (4)
	var doc_pos := [
		Vector3(5.0, 1.15, 4.0), Vector3(26.0, 1.15, 5.0),
		Vector3(4.0, 1.15, 11.5), Vector3(12.0, 1.15, 18.5)
	]
	for i in range(doc_pos.size()):
		var d: Vector3 = doc_pos[i]
		var mi := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(0.45, 0.35)
		mi.mesh = pm
		mi.material_override = _snap_shader_mat("paper", Color(1, 1, 1))
		mi.position = d
		mi.rotation.y = rng.randf_range(0.0, 3.14)
		mi.name = "Doc%d" % i
		add_child(mi)
		var ar := Area3D.new()
		ar.position = d
		ar.name = "DocArea%d" % i
		var cs := CollisionShape3D.new()
		var sh := BoxShape3D.new()
		sh.size = Vector3(1.4, 1.4, 1.4)
		cs.shape = sh
		ar.add_child(cs)
		add_child(ar)
	# perekam (save point) di ruang tengah
	var rec := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.7, 0.25, 0.5)
	rec.mesh = bm
	rec.material_override = _snap_shader_mat("recorder", Color(1, 1, 1))
	rec.position = Vector3(15.0, 1.1, 11.5)
	rec.name = "Recorder"
	add_child(rec)
	var ra := Area3D.new()
	ra.position = rec.position
	ra.name = "RecArea"
	var rcs := CollisionShape3D.new()
	var rsh := BoxShape3D.new()
	rsh.size = Vector3(1.4, 1.4, 1.4)
	rcs.shape = rsh
	ra.add_child(rcs)
	add_child(ra)
	# kunci pintu terkunci (di lemari kamar timur-laut)
	var keymesh := MeshInstance3D.new()
	var km := BoxMesh.new()
	km.size = Vector3(0.3, 0.08, 0.12)
	keymesh.mesh = km
	keymesh.material_override = _snap_shader_mat("recorder", Color(1.8, 1.5, 0.4))
	keymesh.position = Vector3(28.5, 2.2, 2.0)
	keymesh.name = "KeyItem"
	add_child(keymesh)
	var ka := Area3D.new()
	ka.position = keymesh.position
	ka.name = "KeyArea"
	var kcs := CollisionShape3D.new()
	var ksh := BoxShape3D.new()
	ksh.size = Vector3(1.2, 1.2, 1.2)
	kcs.shape = ksh
	ka.add_child(kcs)
	add_child(ka)
	# baterai cadangan di kamar selatan
	var bat := MeshInstance3D.new()
	var bmm := BoxMesh.new()
	bmm.size = Vector3(0.18, 0.18, 0.18)
	bat.mesh = bmm
	bat.material_override = _snap_shader_mat("recorder", Color(2.0, 1.2, 0.4))
	bat.position = Vector3(25.0, 1.1, 18.5)
	bat.name = "Battery"
	add_child(bat)
	var ba := Area3D.new()
	ba.position = bat.position
	ba.name = "BatArea"
	var bcs := CollisionShape3D.new()
	var bsh := BoxShape3D.new()
	bsh.size = Vector3(1.2, 1.2, 1.2)
	bcs.shape = bsh
	ba.add_child(bcs)
	add_child(ba)

func _build_player() -> void:
	player = CharacterBody3D.new()
	player.position = spawn_point
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.7
	cs.shape = cap
	cs.position = Vector3(0, 0.85, 0)
	player.add_child(cs)
	add_child(player)
	cam = Camera3D.new()
	cam.position = Vector3(0, 1.6, 0)
	cam.fov = 72.0
	cam.near = 0.08
	player.add_child(cam)
	torch = SpotLight3D.new()
	torch.position = Vector3(0.2, 1.5, 0.1)
	torch.spot_range = 11.0
	torch.spot_angle = 24.0
	torch.light_energy = 2.6
	torch.light_color = Color(1.0, 0.86, 0.62)
	torch.visible = false
	player.add_child(torch)
	torch.set_meta("mount", cam)

func _build_entity() -> void:
	entity = Sprite3D.new()
	entity.texture = load("res://assets/entity.png")
	entity.pixel_size = 0.055
	entity.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	entity.shaded = false
	entity.modulate = Color(0.9, 0.88, 0.86)
	entity.visible = false
	add_child(entity)
	entity_spots = [
		Vector3(3, 1.0, 4), Vector3(17, 1.0, 4), Vector3(27, 1.0, 4),
		Vector3(4, 1.0, 11.5), Vector3(26, 1.0, 11.5),
		Vector3(6, 1.0, 18), Vector3(25, 1.0, 18), Vector3(15, 1.0, 17)
	]

func _build_ui() -> void:
	ui = CanvasLayer.new()
	add_child(ui)
	# post shader overlay
	var post := ColorRect.new()
	post.set_anchors_preset(Control.PRESET_FULL_RECT)
	post.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = POST_SHADER
	post_mat = ShaderMaterial.new()
	post_mat.shader = sh
	post.material = post_mat
	ui.add_child(post)
	# fade
	fade_rect = ColorRect.new()
	fade_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	fade_rect.color = Color(0, 0, 0, 1)
	fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(fade_rect)
	# title
	title_panel = Control.new()
	title_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	ui.add_child(title_panel)
	var tb := ColorRect.new()
	tb.set_anchors_preset(Control.PRESET_FULL_RECT)
	tb.color = Color(0, 0, 0, 0.92)
	title_panel.add_child(tb)
	var t1 := Label.new()
	t1.text = "RUMAH ANGKA TUJUH"
	t1.set_anchors_preset(Control.PRESET_CENTER)
	t1.position = Vector2(0, -80)
	t1.add_theme_font_size_override("font_size", 42)
	t1.add_theme_color_override("font_color", Color(0.78, 0.74, 0.66))
	title_panel.add_child(t1)
	var t2 := Label.new()
	t2.text = "klik untuk mulai  |  WASD jalan  |  E interaksi  |  F senter  |  R ulang"
	t2.set_anchors_preset(Control.PRESET_CENTER)
	t2.position = Vector2(0, 20)
	t2.add_theme_font_size_override("font_size", 16)
	title_panel.add_child(t2)
	var t3 := Label.new()
	t3.text = "kaset #3. rumah ini tidak pernah punya pemilik."
	t3.set_anchors_preset(Control.PRESET_CENTER)
	t3.position = Vector2(0, 60)
	t3.add_theme_font_size_override("font_size", 14)
	t3.add_theme_color_override("font_color", Color(0.55, 0.5, 0.45))
	title_panel.add_child(t3)
	# HUD
	battery_bg = ColorRect.new()
	battery_bg.position = Vector2(24, 24)
	battery_bg.size = Vector2(120, 10)
	battery_bg.color = Color(0, 0, 0, 0.6)
	ui.add_child(battery_bg)
	battery_bar = ColorRect.new()
	battery_bar.position = Vector2(26, 26)
	battery_bar.size = Vector2(116, 6)
	battery_bar.color = Color(0.85, 0.55, 0.12)
	ui.add_child(battery_bar)
	docs_label = Label.new()
	docs_label.position = Vector2(24, 40)
	docs_label.add_theme_font_size_override("font_size", 15)
	docs_label.text = "DOKUMEN 0/4"
	ui.add_child(docs_label)
	rec_dot = ColorRect.new()
	rec_dot.position = Vector2(1220, 26)
	rec_dot.size = Vector2(14, 14)
	rec_dot.color = Color(0.7, 0.1, 0.05)
	ui.add_child(rec_dot)
	hint_label = Label.new()
	hint_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	hint_label.position = Vector2(0, -56)
	hint_label.add_theme_font_size_override("font_size", 17)
	hint_label.text = ""
	ui.add_child(hint_label)
	# panel dokumen
	doc_panel = PanelContainer.new()
	doc_panel.set_anchors_preset(Control.PRESET_CENTER)
	doc_panel.position = Vector2(-180, -120)
	doc_panel.custom_minimum_size = Vector2(360, 240)
	doc_panel.visible = false
	ui.add_child(doc_panel)
	doc_label = Label.new()
	doc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	doc_label.add_theme_font_size_override("font_size", 17)
	doc_label.add_theme_color_override("font_color", Color(0.1, 0.1, 0.1))
	doc_panel.add_child(doc_label)
	# caught flash
	caught_flash = ColorRect.new()
	caught_flash.set_anchors_preset(Control.PRESET_FULL_RECT)
	caught_flash.color = Color(0, 0, 0, 0)
	caught_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(caught_flash)
	# win panel
	win_panel = Control.new()
	win_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	win_panel.visible = false
	ui.add_child(win_panel)
	var wb := ColorRect.new()
	wb.set_anchors_preset(Control.PRESET_FULL_RECT)
	wb.color = Color(0, 0, 0, 0.95)
	win_panel.add_child(wb)
	var wl := Label.new()
	wl.name = "WinLabel"
	wl.set_anchors_preset(Control.PRESET_CENTER)
	wl.add_theme_font_size_override("font_size", 26)
	wl.add_theme_color_override("font_color", Color(0.78, 0.74, 0.66))
	win_panel.add_child(wl)

func _build_audio() -> void:
	snd_drone = _mk_snd("drone", -6.0, true)
	snd_hiss = _mk_snd("hiss", -14.0, true)
	snd_step = _mk_snd("step", -8.0, false)
	snd_sting = _mk_snd("sting", -5.0, false)
	snd_tape = _mk_snd("tape", -8.0, false)
	snd_page = _mk_snd("page", -8.0, false)

func _mk_snd(n: String, db: float, loop: bool) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = load("res://audio/%s.wav" % n)
	p.volume_db = db
	p.bus = "Master"
	add_child(p)
	if loop:
		p.finished.connect(p.play)
	return p

func _fake_loading() -> void:
	state = "title"
	title_panel.visible = false
	fade_rect.color = Color(0, 0, 0, 1)
	snd_tape.play()
	var t := create_tween()
	t.tween_interval(2.4)
	t.tween_callback(func () -> void:
		fade_rect.color = Color(0, 0, 0, 0.0)
		title_panel.visible = true
		snd_drone.play()
		snd_hiss.play()
	)

func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.pressed and state == "title":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		title_panel.visible = false
		state = "play"
		_hint("baca 3 dokumen, buka pintu selatan. jangan percaya bayangan.")
	elif e is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and state == "play":
		player.rotate_y(-e.relative.x * MOUSE_SENS)
		cam.rotate_x(-e.relative.y * MOUSE_SENS)
		cam.rotation.x = clamp(cam.rotation.x, -1.2, 1.2)
	elif e.is_action_pressed("flashlight") and state == "play":
		if battery > 0.0:
			torch_on = not torch_on
			torch.visible = torch_on
			snd_page.play()
	elif e.is_action_pressed("interact") and state == "play":
		_do_interact()
	elif e.is_action_pressed("restart"):
		get_tree().reload_current_scene()

func _hint(s: String) -> void:
	hint_label.text = s
	var t := create_tween()
	t.tween_interval(3.5)
	t.tween_callback(func () -> void:
		if hint_label.text == s:
			hint_label.text = ""
	)

func _physics_process(dt: float) -> void:
	if state != "play":
		return
	game_time += dt
	post_mat.set_shader_parameter("seed_t", game_time)
	post_mat.set_shader_parameter("dark", clamp(1.0 - battery / 100.0 * 0.3, 0.0, 0.3) if battery < 40.0 else 0.0)
	# gerak
	var fwd := Input.is_key_pressed(KEY_W)
	var back := Input.is_key_pressed(KEY_S)
	var left := Input.is_key_pressed(KEY_A)
	var right := Input.is_key_pressed(KEY_D)
	var dir := Vector3.ZERO
	var basis_y := player.global_transform.basis
	if fwd: dir -= basis_y.z
	if back: dir += basis_y.z
	if left: dir -= basis_y.x
	if right: dir += basis_y.x
	var running := Input.is_key_pressed(KEY_SHIFT) and battery > 0.0
	var spd := RUN if running else WALK
	if dir.length() > 0.01:
		dir = dir.normalized()
		player.velocity = dir * spd
		player.move_and_slide()
		head_bob += dt * (10.0 if running else 7.0)
		cam.position.y = 1.6 + sin(head_bob) * 0.045
		step_timer -= dt * (1.7 if running else 1.0)
		if step_timer <= 0.0:
			step_timer = 0.5
			snd_step.pitch_scale = rng.randf_range(0.9, 1.1)
			snd_step.play()
	else:
		player.velocity = Vector3.ZERO
	# senter
	if torch_on and battery > 0.0:
		battery = max(0.0, battery - dt * 1.15)
		if battery <= 0.0:
			torch_on = false
			torch.visible = false
			_hint("senter mati. cari baterai cadangan.")
	battery_bar.size.x = max(2.0, 116.0 * battery / 100.0)
	# REC dot blink
	rec_dot.color.a = 0.9 if fmod(game_time, 1.2) < 0.6 else 0.15
	# entity
	_entity_tick(dt)
	# interaksi: cari area terdekat
	_scan_interact()
	# exit zone
	if exit_open and player.global_position.z > 22.3 and absf(player.global_position.x - 23.0) < 2.0:
		_win()

func _scan_interact() -> void:
	interact_target = null
	var best := 1.9
	var pp := player.global_position
	for n in get_children():
		if n is Area3D and (n.name.begins_with("DocArea") or n.name in ["RecArea", "BatArea", "KeyArea"]):
			var d: float = pp.distance_to(n.global_position)
			if d < best:
				best = d
				interact_target = n
	if interact_target == null and exit_open:
		var gate := get_node_or_null("ExitDoor")
		if gate and pp.distance_to(gate.global_position) < 2.5:
			pass
	var locked_body := get_node_or_null("LockBody")
	if locked_body and pp.distance_to(locked_body.global_position) < 1.9:
		if not key_item:
			_hint("pintu terkunci. butuh kunci.")
		elif interact_target == null:
			interact_target = locked_body

func _do_interact() -> void:
	if interact_target == null:
		return
	var nm: String = interact_target.name
	if nm.begins_with("DocArea"):
		var idx := int(nm.substr(7))
		var doc_node := get_node_or_null("Doc%d" % idx)
		if doc_node:
			doc_node.visible = false
		interact_target.queue_free()
		interact_target = null
		docs_read += 1
		docs_label.text = "DOKUMEN %d/4" % docs_read
		snd_page.play()
		_show_doc(doc_texts[idx])
		if docs_read >= DOCS_NEEDED and not exit_open:
			_open_exit()
	elif nm == "KeyArea":
		var k := get_node_or_null("KeyItem")
		if k: k.visible = false
		interact_target.queue_free()
		interact_target = null
		key_item = true
		snd_page.play()
		_hint("kunci berkarat diambil. pintu terkunci di koridor timur.")
	elif nm == "RecArea":
		spawn_point = player.global_position
		spawn_point.y = 0.1
		snd_tape.play()
		_hint("kaset disimpan. titik kembali dicatat.")
	elif nm == "LockBody":
		var ld := get_node_or_null("LockedDoor")
		var lb := get_node_or_null("LockBody")
		if ld: ld.visible = false
		if lb: lb.queue_free()
		interact_target = null
		snd_page.play()
		_hint("pintu terbuka dengan kunci berkarat.")
	elif nm == "BatArea":
		var b := get_node_or_null("Battery")
		if b:
			b.visible = false
		interact_target.queue_free()
		interact_target = null
		battery = min(100.0, battery + 55.0)
		snd_page.play()
		_hint("baterai cadangan dipakai.")

func _show_doc(text: String) -> void:
	doc_label.text = text
	doc_panel.visible = true
	var t := create_tween()
	t.tween_interval(6.0)
	t.tween_callback(func () -> void: doc_panel.visible = false)

func _open_exit() -> void:
	exit_open = true
	snd_tape.play()
	fade_rect.color = Color(0, 0, 0, 1)
	title_panel.visible = false
	var t := create_tween()
	t.tween_interval(2.2)
	t.tween_callback(func () -> void:
		fade_rect.color = Color(0, 0, 0, 0)
		var door := get_node_or_null("ExitDoor")
		if door:
			door.visible = false
		_hint("pintu selatan terbuka. keluar. sekarang.")
	)

func _win() -> void:
	state = "win"
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var wl := win_panel.get_node("WinLabel") as Label
	var mins := int(game_time) / 60
	var secs := int(game_time) % 60
	wl.text = "KAMU KELUAR.\n%d/%d dokumen dibaca. waktu %d:%02d.\nrumah ini mencatat kunjunganmu sebagai kunjungan ke-7." % [docs_read, 4, mins, secs]
	win_panel.visible = true
	snd_tape.play()

func _entity_tick(dt: float) -> void:
	flicker_t -= dt
	if flicker_t < 0.0:
		flicker_t = rng.randf_range(4.0, 9.0)
		if entity_active:
			torch.light_energy = 2.6
	var pp := player.global_position
	if entity_active:
		var d := pp.distance_to(entity.global_position)
		# apakah pemain melihat entity
		var to_e := (entity.global_position - cam.global_position).normalized()
		var look := -cam.global_transform.basis.z
		if rad_to_deg(to_e.angle_to(look)) < 24.0 and d < 14.0:
			stare += dt
			if stare > 2.2:
				_entity_vanish()
		else:
			stare = max(0.0, stare - dt * 0.6)
		# menghadap pemain perlahan
		var flat := Vector3(pp.x - entity.global_position.x, 0.0, pp.z - entity.global_position.z)
		if flat.length() > 0.01:
			entity.look_at(Vector3(pp.x, entity.global_position.y, pp.z), Vector3.UP)
		if d < 1.8:
			_caught()
	else:
		entity_timer -= dt
		if entity_timer <= 0.0:
			entity_timer = rng.randf_range(13.0, 26.0)
			_entity_spawn()

func _entity_spawn() -> void:
	var pp := player.global_position
	var cam_fwd := -cam.global_transform.basis.z
	var fwd_flat := Vector3(cam_fwd.x, 0.0, cam_fwd.z).normalized()
	var cands: Array = []
	for s in entity_spots:
		var d: float = pp.distance_to(s)
		var dir := (Vector3(s.x, 0, s.z) - Vector3(pp.x, 0, pp.z)).normalized()
		var dotv := dir.dot(fwd_flat)
		if d > 4.0 and dotv < 0.35:   # di luar pandangan
			cands.append(s)
	if cands.is_empty():
		return
	var spot: Vector3 = cands[rng.randi() % cands.size()]
	entity.global_position = spot
	entity.visible = true
	entity_active = true
	stare = 0.0
	# flicker senter
	var t := create_tween()
	for i in range(4):
		t.tween_property(torch, "light_energy", 0.2, 0.06)
		t.tween_property(torch, "light_energy", 2.6, 0.08)

func _entity_vanish() -> void:
	entity.visible = false
	entity_active = false
	stare = 0.0
	snd_sting.play()
	flicker_t = 0.1
	var t := create_tween()
	t.tween_property(torch, "light_energy", 0.1, 0.05)
	t.tween_property(torch, "light_energy", 2.6, 0.3)

func _caught() -> void:
	state = "dead"
	snd_sting.play()
	var t := create_tween()
	t.tween_property(caught_flash, "color", Color(0, 0, 0, 1), 0.25)
	t.tween_callback(func () -> void:
		player.global_position = spawn_point
		player.velocity = Vector3.ZERO
		entity.visible = false
		entity_active = false
		state = "play"
		var t2 := create_tween()
		t2.tween_property(caught_flash, "color", Color(0, 0, 0, 0), 0.8)
		_hint("dia menggantikan ruangmu. lanjut dari titik simpanan.")
	)
