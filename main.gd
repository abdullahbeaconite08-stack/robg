extends Node3D

const UnitScene = preload("res://unit.gd")
const ROUND_LENGTH := 600.0
const KILL_TARGET := 40
const WEAPONS := [
	{"name": "AR-4", "damage": 24.0, "mag": 30, "reserve": 120, "rate": 0.12, "range": 120.0, "reload": 2.1},
	{"name": "Vector-9", "damage": 16.0, "mag": 36, "reserve": 144, "rate": 0.075, "range": 80.0, "reload": 1.8},
	{"name": "Longshot", "damage": 80.0, "mag": 5, "reserve": 30, "rate": 1.0, "range": 180.0, "reload": 2.8},
]

var player: TDMUnit
@onready var camera: Camera3D = $Camera3D
var units: Array[TDMUnit] = []
var bots: Array[TDMUnit] = []
var red_score := 0
var blue_score := 0
var time_left := ROUND_LENGTH
var round_live := false
var yaw := 0.0
var pitch := -0.12
var smoothed_yaw := 0.0
var smoothed_pitch := -0.12
var recoil_pitch := 0.0
var jump_requested := false
var animation_clock := 0.0
var firing := false
var reloading := false
var current_weapon := 0
var ammo := [30, 36, 5]
var reserves := [120, 144, 30]
var fire_cooldown := 0.0
var reload_left := 0.0
var bot_fire_times: Dictionary = {}
var bot_respawn_times: Dictionary = {}
var player_respawn_left := -1.0
var hud_red_score: Label
var hud_blue_score: Label
var hud_timer: Label
var hud_status: Label
var hud_ammo: Label
var hud_health: Label
var hud_feed: Label
var hud_board: Label
var start_overlay: Control
var end_overlay: Control
var end_title: Label
var end_subtitle: Label
var shoot_sfx: AudioStreamPlayer
var hit_sfx: AudioStreamPlayer
var death_sfx: AudioStreamPlayer
var feed_text := ""
var feed_time := 0.0
var random := RandomNumberGenerator.new()

func _ready() -> void:
	random.randomize()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_build_world()
	_build_hud()
	_build_audio()
	_spawn_teams()
	start_overlay = _make_overlay("BLOCKFRONT", "5v5 TEAM DEATHMATCH\nRED vs BLUE  •  FIRST TO 40", "START MATCH", _start_match)
	end_overlay = _make_overlay("MATCH OVER", "", "PLAY AGAIN", _restart_round)
	end_title = end_overlay.get_node("Panel/Content/Title") as Label
	end_subtitle = end_overlay.get_node("Panel/Content/Subtitle") as Label
	end_overlay.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_update_hud()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and player:
		yaw -= event.relative.x * 0.0019
		pitch = clampf(pitch - event.relative.y * 0.0022, -0.7, 0.48)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		firing = event.pressed and round_live
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED
		elif event.keycode == KEY_R:
			_start_reload()
		elif event.keycode == KEY_1:
			_select_weapon(0)
		elif event.keycode == KEY_2:
			_select_weapon(1)
		elif event.keycode == KEY_3:
			_select_weapon(2)
		elif event.keycode == KEY_TAB:
			hud_board.visible = true
		elif event.keycode == KEY_ENTER and not round_live:
			_restart_round()
		elif event.keycode == KEY_SPACE and round_live:
			jump_requested = true
	elif event is InputEventKey and not event.pressed and event.keycode == KEY_TAB:
		hud_board.visible = false

func _physics_process(delta: float) -> void:
	if not round_live:
		return
	animation_clock += delta
	time_left = maxf(0.0, time_left - delta)
	if time_left <= 0.0:
		_end_round("Red" if red_score > blue_score else "Blue" if blue_score > red_score else "Draw")
		return
	if fire_cooldown > 0.0:
		fire_cooldown -= delta
	if reloading:
		reload_left -= delta
		if reload_left <= 0.0:
			_finish_reload()
	_move_player(delta)
	_update_bots(delta)
	if firing and fire_cooldown <= 0.0 and not reloading and player and player.health > 0:
		_fire_weapon()
	if player_respawn_left >= 0.0:
		player_respawn_left -= delta
		if player_respawn_left < 0.0:
			_respawn_player()
	if feed_time > 0.0:
		feed_time -= delta
		if feed_time <= 0.0:
			feed_text = ""
	_update_hud()

func _process(_delta: float) -> void:
	if not player or not is_instance_valid(player):
		return
	var follow := 1.0 - exp(-_delta * 9.0)
	smoothed_yaw = lerp_angle(smoothed_yaw, yaw, follow)
	recoil_pitch = move_toward(recoil_pitch, 0.0, _delta * 0.065)
	smoothed_pitch = lerpf(smoothed_pitch, clampf(pitch + recoil_pitch, -0.7, 0.48), 1.0 - exp(-_delta * 12.0))
	player.rotation.y = smoothed_yaw
	var offset := Vector3(0.0, 2.65, 6.5).rotated(Vector3.UP, smoothed_yaw)
	var camera_position := player.global_position + offset
	camera.global_position = camera.global_position.lerp(camera_position, follow)
	var aim_basis := Basis(Vector3.UP, smoothed_yaw) * Basis(Vector3.RIGHT, smoothed_pitch)
	camera.global_transform = Transform3D(aim_basis, camera.global_position)

func _build_world() -> void:
	var floor := _add_box("ArenaFloor", Vector3(110, 1, 76), Vector3(0, -0.5, 0), Color(0.56, 0.61, 0.6), true)
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	noise.frequency = 0.055
	var ground_texture := NoiseTexture2D.new()
	ground_texture.width = 256
	ground_texture.height = 256
	ground_texture.seamless = true
	ground_texture.noise = noise
	var ground_material := StandardMaterial3D.new()
	ground_material.albedo_color = Color(0.55, 0.62, 0.61)
	ground_material.albedo_texture = ground_texture
	ground_material.uv1_scale = Vector3(12, 12, 12)
	ground_material.roughness = 0.95
	floor.material_override = ground_material
	var wall := Color("394750")
	_add_box("BackWall", Vector3(110, 10, 2), Vector3(0, 5, -38), wall, true)
	_add_box("FrontWall", Vector3(110, 10, 2), Vector3(0, 5, 38), wall, true)
	_add_box("LeftWall", Vector3(2, 10, 76), Vector3(-55, 5, 0), wall, true)
	_add_box("RightWall", Vector3(2, 10, 76), Vector3(55, 5, 0), wall, true)
	_add_box("RedSpawnStripe", Vector3(1, 0.035, 28), Vector3(-47, 0.025, 0), Color("c9453e"), false)
	_add_box("BlueSpawnStripe", Vector3(1, 0.035, 28), Vector3(47, 0.025, 0), Color("397dd0"), false)
	_add_box("CenterLaneMark", Vector3(0.18, 0.035, 62), Vector3(0, 0.025, 0), Color("d9c87a"), false)
	var covers := [
		[Vector3(13, 5, 2), Vector3(-25, 2.5, -14)], [Vector3(13, 5, 2), Vector3(25, 2.5, 14)],
		[Vector3(2, 5, 13), Vector3(-10, 2.5, 0)], [Vector3(2, 5, 13), Vector3(10, 2.5, 0)],
		[Vector3(9, 2.2, 5), Vector3(-40, 1.1, 14)], [Vector3(9, 2.2, 5), Vector3(40, 1.1, -14)],
		[Vector3(11, 3.4, 2), Vector3(0, 1.7, -27)], [Vector3(11, 3.4, 2), Vector3(0, 1.7, 27)],
		[Vector3(5, 4.4, 5), Vector3(-37, 2.2, -24)], [Vector3(5, 4.4, 5), Vector3(37, 2.2, 24)],
	]
	for i in range(covers.size()):
		var spec: Array = covers[i]
		var is_container := i % 3 == 0
		var cover_color := Color("9a6338") if is_container else Color("68787a")
		_add_box("Container" if is_container else "Cover", spec[0], spec[1], cover_color, true)
		if is_container:
			var stripe_size := Vector3(spec[0].x, 0.12, 0.04) if spec[0].x > spec[0].z else Vector3(0.04, 0.12, spec[0].z)
			_add_box("ContainerStripe", stripe_size, spec[1] + Vector3(0, spec[0].y * 0.34, 0), Color("dfb55b"), false)

func _add_box(label: String, size: Vector3, pos: Vector3, color: Color, collider: bool) -> MeshInstance3D:
	var mesh_node := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh_node.mesh = mesh
	mesh_node.position = pos
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.82
	mesh_node.material_override = material
	mesh_node.name = label
	add_child(mesh_node)
	if collider:
		var body := StaticBody3D.new()
		body.name = label + "Collision"
		body.position = pos
		var shape_node := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = size
		shape_node.shape = shape
		body.add_child(shape_node)
		add_child(body)
	return mesh_node

func _spawn_teams() -> void:
	player = _create_unit("Red", true, "You", Vector3(-45, 0, 0))
	for i in range(4):
		var angle := TAU * float(i) / 4.0
		_create_unit("Red", false, "Red Ally %d" % (i + 1), Vector3(-42 + cos(angle) * 5.0, 0, sin(angle) * 14.0))
	for i in range(5):
		var z := -24.0 + float(i) * 12.0
		_create_unit("Blue", false, "Blue Bot %d" % (i + 1), Vector3(43, 0, z))

func _create_unit(team: String, human: bool, label: String, pos: Vector3) -> TDMUnit:
	var unit: TDMUnit = UnitScene.new() as TDMUnit
	unit.configure(team, human, label)
	unit.position = pos
	unit.name = label.replace(" ", "")
	unit.eliminated.connect(_on_unit_eliminated)
	add_child(unit)
	units.append(unit)
	if not human:
		bots.append(unit)
		bot_fire_times[unit] = random.randf_range(0.2, 1.8)
	return unit

func _move_player(delta: float) -> void:
	if not player or player.health <= 0:
		return
	var input_dir := Vector2.ZERO
	if Input.is_key_pressed(KEY_W): input_dir.y -= 1
	if Input.is_key_pressed(KEY_S): input_dir.y += 1
	if Input.is_key_pressed(KEY_A): input_dir.x -= 1
	if Input.is_key_pressed(KEY_D): input_dir.x += 1
	input_dir = input_dir.normalized()
	var forward := Vector3(-sin(yaw), 0, -cos(yaw))
	var right := Vector3(cos(yaw), 0, -sin(yaw))
	var sprinting := Input.is_key_pressed(KEY_SHIFT)
	var speed := 8.2 if sprinting else 5.2
	var move_dir := right * input_dir.x + forward * -input_dir.y
	var desired_velocity := move_dir * speed
	var horizontal := Vector3(player.velocity.x, 0, player.velocity.z)
	var acceleration := 26.0 if player.is_on_floor() else 8.0
	horizontal = horizontal.move_toward(desired_velocity, acceleration * delta)
	player.velocity.x = horizontal.x
	player.velocity.z = horizontal.z
	if not player.is_on_floor():
		player.velocity.y -= 22.0 * delta
	elif jump_requested:
		player.velocity.y = 7.8
	jump_requested = false
	player.move_and_slide()
	player.animate_visual(animation_clock, horizontal.length(), sprinting)

func _fire_weapon() -> void:
	var gun: Dictionary = WEAPONS[current_weapon]
	if ammo[current_weapon] <= 0:
		_start_reload()
		return
	ammo[current_weapon] -= 1
	fire_cooldown = gun.rate
	recoil_pitch = minf(recoil_pitch + 0.018, 0.13)
	yaw += random.randf_range(-0.004, 0.004)
	_play_tone(shoot_sfx, random.randf_range(105, 145), 0.055, 0.7)
	_spawn_muzzle_flash(player.muzzle_marker.global_position, "Red")
	var origin := camera.global_position
	var direction := -camera.global_transform.basis.z
	var query := PhysicsRayQueryParameters3D.create(origin, origin + direction * gun.range)
	query.exclude = [player.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		_spawn_hit_effect(hit.position, "Red" if hit.collider in units else "Neutral")
		var target := hit.collider as TDMUnit
		if target != null:
			_play_tone(hit_sfx, 640.0, 0.07, 0.5)
			target.apply_damage(gun.damage, player)

func _start_reload() -> void:
	if reloading or ammo[current_weapon] >= WEAPONS[current_weapon].mag or reserves[current_weapon] <= 0:
		return
	reloading = true
	reload_left = WEAPONS[current_weapon].reload

func _finish_reload() -> void:
	var needed: int = WEAPONS[current_weapon].mag - ammo[current_weapon]
	var loaded: int = mini(needed, reserves[current_weapon])
	ammo[current_weapon] += loaded
	reserves[current_weapon] -= loaded
	reloading = false

func _select_weapon(index: int) -> void:
	current_weapon = clampi(index, 0, WEAPONS.size() - 1)
	reloading = false

func _update_bots(delta: float) -> void:
	for bot in bots.duplicate():
		if not is_instance_valid(bot): continue
		if bot.health <= 0: continue
		var target: TDMUnit = _nearest_enemy(bot)
		if target == null: continue
		var difference: Vector3 = target.global_position - bot.global_position
		var distance := difference.length()
		var direction := Vector3(difference.x, 0, difference.z).normalized()
		var target_velocity := direction * 3.15 if distance > 11.0 else Vector3.ZERO
		var horizontal := Vector3(bot.velocity.x, 0, bot.velocity.z).move_toward(target_velocity, 10.0 * delta)
		bot.velocity.x = horizontal.x
		bot.velocity.z = horizontal.z
		if not bot.is_on_floor():
			bot.velocity.y -= 22.0 * delta
		bot.move_and_slide()
		if direction.length_squared() > 0.01:
			bot.rotation.y = lerp_angle(bot.rotation.y, atan2(-direction.x, -direction.z), 1.0 - exp(-delta * 7.0))
		bot.animate_visual(animation_clock, horizontal.length(), false)
		var remaining: float = bot_fire_times.get(bot, 1.0) - delta
		if remaining <= 0:
			bot_fire_times[bot] = random.randf_range(0.8, 1.5)
			if distance < 42.0 and random.randf() < 0.63 and _has_line_of_sight(bot, target):
				_spawn_muzzle_flash(bot.muzzle_marker.global_position, bot.team)
				target.apply_damage(random.randf_range(8, 17), bot)
		else:
			bot_fire_times[bot] = remaining
	for bot in bots:
		if is_instance_valid(bot) and bot.health <= 0:
			bot_respawn_times[bot] = float(bot_respawn_times.get(bot, 3.0)) - delta
			if bot_respawn_times[bot] <= 0:
				bot.health = 100.0
				bot.hit_by.clear()
				bot.set_alive(true)
				bot.position = Vector3(-43 if bot.team == "Red" else 43, 0, random.randf_range(-24, 24))
				bot.velocity = Vector3.ZERO
				bot_respawn_times.erase(bot)

func _has_line_of_sight(shooter: TDMUnit, target: TDMUnit) -> bool:
	var origin := shooter.global_position + Vector3(0, 1.75, 0)
	var destination := target.global_position + Vector3(0, 1.5, 0)
	var query := PhysicsRayQueryParameters3D.create(origin, destination)
	query.exclude = [shooter.get_rid()]
	var result := get_world_3d().direct_space_state.intersect_ray(query)
	return not result.is_empty() and result.collider == target

func _build_audio() -> void:
	shoot_sfx = _make_audio_player("ShootSFX")
	hit_sfx = _make_audio_player("HitSFX")
	death_sfx = _make_audio_player("DeathSFX")

func _make_audio_player(label: String) -> AudioStreamPlayer:
	var audio := AudioStreamPlayer.new()
	audio.name = label
	add_child(audio)
	return audio

func _play_tone(audio: AudioStreamPlayer, frequency: float, duration: float, volume: float) -> void:
	if not audio:
		return
	var stream := AudioStreamGenerator.new()
	stream.mix_rate = 22050
	stream.buffer_length = maxf(0.1, duration + 0.03)
	audio.stream = stream
	audio.volume_db = linear_to_db(volume)
	audio.play()
	var playback := audio.get_stream_playback() as AudioStreamGeneratorPlayback
	if not playback:
		return
	var frames := PackedVector2Array()
	var frame_count := int(stream.mix_rate * duration)
	for i in range(frame_count):
		var envelope := minf(1.0, float(frame_count - i) / (stream.mix_rate * 0.018))
		var sample := sin(TAU * frequency * float(i) / stream.mix_rate) * envelope
		frames.append(Vector2(sample, sample))
	playback.push_buffer(frames)

func _spawn_muzzle_flash(pos: Vector3, team: String) -> void:
	var flash_color := Color("ff6245") if team == "Red" else Color("62a9ff")
	var flash := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.12
	sphere.height = 0.24
	sphere.radial_segments = 6
	sphere.rings = 3
	flash.mesh = sphere
	flash.position = pos
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = flash_color
	material.emission_enabled = true
	material.emission = flash_color
	flash.material_override = material
	add_child(flash)
	var light := OmniLight3D.new()
	light.position = pos
	light.light_color = flash_color
	light.light_energy = 2.8
	light.omni_range = 3.5
	add_child(light)
	get_tree().create_timer(0.055).timeout.connect(flash.queue_free)
	get_tree().create_timer(0.07).timeout.connect(light.queue_free)

func _spawn_hit_effect(pos: Vector3, team: String) -> void:
	var burst := CPUParticles3D.new()
	burst.position = pos
	burst.amount = 12
	burst.lifetime = 0.32
	burst.one_shot = true
	burst.explosiveness = 1.0
	burst.spread = 180.0
	burst.initial_velocity_min = 1.2
	burst.initial_velocity_max = 3.4
	burst.gravity = Vector3(0, -2.0, 0)
	var process_material := ParticleProcessMaterial.new()
	process_material.direction = Vector3.UP
	process_material.spread = 180.0
	process_material.initial_velocity_min = 1.2
	process_material.initial_velocity_max = 3.4
	process_material.gravity = Vector3(0, -2.0, 0)
	burst.process_material = process_material
	var particle_mesh := SphereMesh.new()
	particle_mesh.radius = 0.055
	particle_mesh.height = 0.11
	particle_mesh.radial_segments = 5
	particle_mesh.rings = 3
	var particle_material := StandardMaterial3D.new()
	particle_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	particle_material.albedo_color = Color("ff6853") if team == "Red" else Color("7ec0ff")
	burst.mesh = particle_mesh
	burst.material_override = particle_material
	add_child(burst)
	burst.emitting = true
	get_tree().create_timer(0.55).timeout.connect(burst.queue_free)

func _spawn_death_effect(pos: Vector3, team: String) -> void:
	var burst := CPUParticles3D.new()
	burst.position = pos + Vector3(0, 1.2, 0)
	burst.amount = 28
	burst.lifetime = 0.62
	burst.one_shot = true
	burst.explosiveness = 1.0
	var process_material := ParticleProcessMaterial.new()
	process_material.direction = Vector3.UP
	process_material.spread = 180.0
	process_material.initial_velocity_min = 2.0
	process_material.initial_velocity_max = 5.4
	process_material.gravity = Vector3(0, -4.5, 0)
	process_material.scale_min = 0.7
	process_material.scale_max = 1.3
	burst.process_material = process_material
	var particle_mesh := SphereMesh.new()
	particle_mesh.radius = 0.085
	particle_mesh.height = 0.17
	particle_mesh.radial_segments = 5
	particle_mesh.rings = 3
	var particle_material := StandardMaterial3D.new()
	particle_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	particle_material.albedo_color = Color("f26950") if team == "Red" else Color("5ea9fa")
	burst.mesh = particle_mesh
	burst.material_override = particle_material
	add_child(burst)
	burst.emitting = true
	get_tree().create_timer(1.0).timeout.connect(burst.queue_free)

func _nearest_enemy(unit: TDMUnit) -> TDMUnit:
	var nearest: TDMUnit = null
	var nearest_distance := INF
	for other in units:
		if other == unit or not is_instance_valid(other) or other.health <= 0 or other.team == unit.team:
			continue
		var distance := unit.global_position.distance_squared_to(other.global_position)
		if distance < nearest_distance:
			nearest_distance = distance
			nearest = other
	return nearest

func _on_unit_eliminated(victim: TDMUnit, killer: TDMUnit) -> void:
	victim.deaths += 1
	_spawn_death_effect(victim.global_position, victim.team)
	_play_tone(death_sfx, 185.0, 0.22, 0.65)
	victim.set_alive(false)
	killer.kills += 1
	for helper in victim.hit_by:
		if helper != killer and is_instance_valid(helper) and helper.team == killer.team:
			helper.assists += 1
	if killer.team == "Red": red_score += 1
	else: blue_score += 1
	feed_text = killer.display_name + " eliminated " + victim.display_name
	feed_time = 3.0
	if victim == player:
		player_respawn_left = 3.0
	else:
		bot_respawn_times[victim] = 3.0
	if red_score >= KILL_TARGET: _end_round("Red")
	elif blue_score >= KILL_TARGET: _end_round("Blue")

func _respawn_player() -> void:
	if player and is_instance_valid(player):
		player.health = 100.0
		player.hit_by.clear()
		player.set_alive(true)
		player.position = Vector3(-45, 0, random.randf_range(-18, 18))
		player.velocity = Vector3.ZERO
		player_respawn_left = -1.0

func _end_round(winner: String) -> void:
	round_live = false
	firing = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	end_title.text = winner + (" TEAM WINS!" if winner != "Draw" else " — DRAW")
	end_subtitle.text = "RED  %d     —     BLUE  %d" % [red_score, blue_score]
	end_overlay.visible = true

func _restart_round() -> void:
	red_score = 0
	blue_score = 0
	time_left = ROUND_LENGTH
	round_live = true
	start_overlay.visible = false
	end_overlay.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	for unit in units:
		if is_instance_valid(unit):
			unit.health = 100.0
			unit.kills = 0
			unit.deaths = 0
			unit.assists = 0
			unit.hit_by.clear()
			unit.set_alive(true)
			unit.position = Vector3(-45 if unit.team == "Red" else 43, 0, random.randf_range(-20, 20))
			unit.velocity = Vector3.ZERO
	player_respawn_left = -1.0
	bot_respawn_times.clear()
	bot_fire_times.clear()
	for bot in bots:
		bot_fire_times[bot] = random.randf_range(0.2, 1.8)

func _start_match() -> void:
	_start_match_state()

func _start_match_state() -> void:
	start_overlay.visible = false
	end_overlay.visible = false
	round_live = true
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _build_hud() -> void:
	var canvas := CanvasLayer.new()
	add_child(canvas)
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(root)
	hud_red_score = _label(root, Vector2(150, 58), Vector2(420, 14), "RED  0", 26, Color("ff6a62"), true)
	hud_timer = _label(root, Vector2(150, 58), Vector2(565, 14), "10:00", 25, Color.WHITE, true)
	hud_blue_score = _label(root, Vector2(150, 58), Vector2(710, 14), "0  BLUE", 26, Color("70aaff"), true)
	for score_label in [hud_red_score, hud_timer, hud_blue_score]:
		score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud_status = _label(root, Vector2(520, 30), Vector2(380, 75), "5v5 TEAM DEATHMATCH  •  FIRST TO 40", 15, Color(0.84, 0.9, 0.94))
	hud_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud_ammo = _label(root, Vector2(250, 70), Vector2(1000, 625), "AR-4\n30 / 120  •  R reload", 18, Color.WHITE, true)
	hud_health = _label(root, Vector2(235, 42), Vector2(25, 645), "HEALTH  100", 18, Color.WHITE, true)
	hud_feed = _label(root, Vector2(500, 42), Vector2(390, 122), "", 19, Color(1.0, 0.81, 0.66), true)
	hud_feed.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud_board = _label(root, Vector2(480, 340), Vector2(400, 185), "", 16, Color.WHITE, true)
	hud_board.visible = false
	var crosshair := _label(root, Vector2(24, 24), Vector2(628, 345), "+", 22, Color.WHITE)
	crosshair.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	crosshair.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var hint := _label(root, Vector2(820, 28), Vector2(230, 682), "WASD move   Shift sprint   Space jump   1-3 weapons   R reload   Tab scoreboard   Esc mouse", 12, Color(0.72, 0.79, 0.83))
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

func _label(parent: Control, size: Vector2, position: Vector2, text: String, font_size: int, color: Color, boxed: bool = false) -> Label:
	var label := Label.new()
	label.position = position
	label.size = size
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	label.add_theme_constant_override("shadow_offset_x", 2)
	label.add_theme_constant_override("shadow_offset_y", 2)
	if boxed:
		var style := StyleBoxFlat.new()
		style.bg_color = Color(0.035, 0.055, 0.07, 0.82)
		style.corner_radius_top_left = 9
		style.corner_radius_top_right = 9
		style.corner_radius_bottom_left = 9
		style.corner_radius_bottom_right = 9
		style.content_margin_left = 12
		style.content_margin_right = 12
		style.content_margin_top = 7
		style.content_margin_bottom = 7
		label.add_theme_stylebox_override("normal", style)
	parent.add_child(label)
	return label

func _make_overlay(title_text: String, subtitle_text: String, button_text: String, action: Callable) -> Control:
	var overlay := Control.new()
	overlay.name = title_text.replace(" ", "") + "Overlay"
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(overlay)
	var shade := ColorRect.new()
	shade.color = Color(0.015, 0.025, 0.04, 0.78)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(shade)
	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -250
	panel.offset_right = 250
	panel.offset_top = -190
	panel.offset_bottom = 190
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color(0.055, 0.08, 0.105, 0.98)
	panel_style.border_color = Color(0.24, 0.36, 0.43)
	panel_style.set_border_width_all(2)
	panel_style.set_corner_radius_all(16)
	panel_style.content_margin_left = 30
	panel_style.content_margin_right = 30
	panel_style.content_margin_top = 24
	panel_style.content_margin_bottom = 24
	panel.add_theme_stylebox_override("panel", panel_style)
	overlay.add_child(panel)
	var content := VBoxContainer.new()
	content.name = "Content"
	content.add_theme_constant_override("separation", 20)
	panel.add_child(content)
	var title := Label.new()
	title.name = "Title"
	title.text = title_text
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 42)
	title.add_theme_color_override("font_color", Color("e9f2f5"))
	content.add_child(title)
	var subtitle := Label.new()
	subtitle.name = "Subtitle"
	subtitle.text = subtitle_text
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.add_theme_font_size_override("font_size", 19)
	subtitle.add_theme_color_override("font_color", Color("a9bdc7"))
	content.add_child(subtitle)
	var button := Button.new()
	button.text = button_text
	button.custom_minimum_size = Vector2(220, 52)
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	button.add_theme_font_size_override("font_size", 19)
	button.pressed.connect(action)
	content.add_child(button)
	var note := Label.new()
	note.text = "WASD move  •  Shift sprint  •  Space jump\nMouse aim and fire  •  R reload  •  1–3 change weapon"
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.add_theme_font_size_override("font_size", 14)
	note.add_theme_color_override("font_color", Color("8196a2"))
	content.add_child(note)
	return overlay

func _update_hud() -> void:
	if not hud_red_score: return
	hud_red_score.text = "RED  %d" % red_score
	hud_blue_score.text = "%d  BLUE" % blue_score
	hud_timer.text = "%02d:%02d" % [int(time_left) / 60, int(time_left) % 60]
	if round_live:
		hud_status.text = "5v5 TEAM DEATHMATCH  •  FIRST TO 40"
	if player and player.health > 0:
		hud_health.text = "HEALTH  %d" % int(player.health)
	else:
		hud_health.text = "RESPAWNING…"
	var gun: Dictionary = WEAPONS[current_weapon]
	hud_ammo.text = "%s%s\n%d / %d  •  R reload" % [gun.name, "  •  RELOADING" if reloading else "", ammo[current_weapon], reserves[current_weapon]]
	hud_feed.text = feed_text
	var rows := ["PLAYER                   K     D     A    TEAM"]
	for unit in units:
		if is_instance_valid(unit):
			rows.append("%-20s %2d    %2d    %2d   %s" % [unit.display_name, unit.kills, unit.deaths, unit.assists, unit.team])
	rows[0] = "PLAYER                   K    D    A   TEAM"
	hud_board.text = "\n".join(rows)
