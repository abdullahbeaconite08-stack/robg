extends Node3D

# ROBG: one-file Godot 4 Team Deathmatch prototype.
# The match rules are RED vs BLUE, five players on each team, first to 40.

const MATCH_SECONDS := 600.0
const SCORE_TO_WIN := 40
const GRID_STEP := 2.0
const GRID_SIZE := 40
const GUNS := [
	{"name": "AR-4 RIFLE", "damage": 24.0, "mag": 30, "reserve": 120, "rate": 0.12, "range": 125.0, "reload": 2.0},
	{"name": "VECTOR SMG", "damage": 16.0, "mag": 36, "reserve": 144, "rate": 0.075, "range": 82.0, "reload": 1.8},
	{"name": "MARKSMAN", "damage": 62.0, "mag": 8, "reserve": 48, "rate": 0.7, "range": 175.0, "reload": 2.4},
]

@export_range(0.0005, 0.008, 0.0001) var mouse_sensitivity := 0.0022

var player: CharacterBody3D
var camera: Camera3D
var viewmodel: Node3D
var view_muzzle_light: OmniLight3D
var view_muzzle_flash: MeshInstance3D
var units: Array[CharacterBody3D] = []
var bots: Array[CharacterBody3D] = []
var state: Dictionary = {}
var nav_obstacles: Array[Rect2] = []
var cover_spots: Array[Vector3] = []

var red_score := 0
var blue_score := 0
var time_left := MATCH_SECONDS
var match_live := false
var match_over := false
var yaw_goal := 0.0
var yaw_now := 0.0
var pitch_goal := -0.04
var pitch_now := -0.04
var recoil := 0.0
var screen_shake := 0.0
var game_clock := 0.0
var footstep_timer := 0.0
var fire_timer := 0.0
var reloading := false
var reload_timer := 0.0
var selected_gun := 0
var magazines := [30, 36, 8]
var reserve_ammo := [120, 144, 48]
var firing := false
var jump_request := false
var is_crouched := false
var player_respawn_timer := -1.0
var hitmarker_timer := 0.0
var hurt_flash_timer := 0.0
var kill_feed: Array[Dictionary] = []
var rng := RandomNumberGenerator.new()

var hud_root: Control
var red_label: Label
var blue_label: Label
var timer_label: Label
var health_bar: ProgressBar
var health_label: Label
var ammo_label: Label
var feed_label: Label
var board_label: Label
var crosshair: Label
var hurt_flash: ColorRect
var start_menu: Control
var end_menu: Control
var end_title: Label
var end_score: Label
var shoot_sfx: AudioStreamPlayer
var hit_sfx: AudioStreamPlayer
var death_sfx: AudioStreamPlayer
var footstep_sfx: AudioStreamPlayer
var jump_sfx: AudioStreamPlayer
var win_sfx: AudioStreamPlayer

func _ready() -> void:
	rng.randomize()
	_build_map()
	_build_hud()
	_build_sounds()
	_build_teams()
	_attach_player_camera()
	start_menu = _make_menu("ROBG", "5v5 TEAM DEATHMATCH  •  RED vs BLUE  •  FIRST TO 40", "PLAY", _start_match, true)
	end_menu = _make_menu("MATCH OVER", "", "PLAY AGAIN", _restart_match, false)
	end_title = end_menu.get_node("Card/Stack/Title") as Label
	end_score = end_menu.get_node("Card/Stack/Subtitle") as Label
	end_menu.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_update_hud()

func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and match_live and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		yaw_goal -= event.relative.x * mouse_sensitivity
		pitch_goal = clampf(pitch_goal - event.relative.y * mouse_sensitivity, -1.18, 1.08)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		firing = event.pressed and match_live and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
		if firing:
			_fire_player()
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_ESCAPE:
				if match_live:
					Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED
			KEY_SPACE:
				if match_live: jump_request = true
			KEY_C:
				if match_live: _set_crouched(not is_crouched)
			KEY_R:
				if match_live: _begin_reload()
			KEY_1:
				if match_live: _choose_gun(0)
			KEY_2:
				if match_live: _choose_gun(1)
			KEY_3:
				if match_live: _choose_gun(2)
			KEY_TAB:
				if match_live: board_label.visible = true
			KEY_ENTER:
				if match_over: _restart_match()
	elif event is InputEventKey and not event.pressed and event.keycode == KEY_TAB:
		board_label.visible = false

func _physics_process(delta: float) -> void:
	if not match_live:
		return
	game_clock += delta
	time_left = maxf(0.0, time_left - delta)
	if time_left <= 0.0:
		_end_game("RED" if red_score > blue_score else "BLUE" if blue_score > red_score else "DRAW")
		return
	if fire_timer > 0.0:
		fire_timer -= delta
	if reloading:
		reload_timer -= delta
		if reload_timer <= 0.0:
			_finish_reload()
	_move_player(delta)
	_update_bots(delta)
	_animate_dead_units(delta)
	if firing and fire_timer <= 0.0:
		_fire_player()
	if player_respawn_timer >= 0.0:
		player_respawn_timer -= delta
		if player_respawn_timer < 0.0:
			_respawn_unit(player)
	for index in range(kill_feed.size() - 1, -1, -1):
		kill_feed[index].time -= delta
		if kill_feed[index].time <= 0.0:
			kill_feed.remove_at(index)
	if hitmarker_timer > 0.0:
		hitmarker_timer -= delta
	if hurt_flash_timer > 0.0:
		hurt_flash_timer -= delta
		hurt_flash.color.a = 0.25 * clampf(hurt_flash_timer / 0.24, 0.0, 1.0)
	_update_hud()

func _process(delta: float) -> void:
	if not player or not is_instance_valid(player) or not camera:
		return
	var smooth := 1.0 - exp(-delta * 14.0)
	yaw_now = lerp_angle(yaw_now, yaw_goal, smooth)
	pitch_now = lerpf(pitch_now, pitch_goal + recoil, smooth)
	recoil = move_toward(recoil, 0.0, delta * 0.22)
	player.rotation.y = yaw_now
	var flat_velocity := Vector3(player.velocity.x, 0, player.velocity.z)
	var walking := match_live and flat_velocity.length() > 0.35
	var bob_height := 0.035 if walking else 0.0
	if Input.is_key_pressed(KEY_SHIFT) and not is_crouched and walking:
		bob_height = 0.055
	var bob := sin(game_clock * (12.0 if bob_height > 0.04 else 8.0)) * bob_height
	var strafe_amount := flat_velocity.dot(player.global_transform.basis.x)
	var tilt := clampf(-strafe_amount * 0.007, -0.055, 0.055)
	var head_height := 1.05 if is_crouched else 1.62
	camera.position = camera.position.lerp(Vector3(0, head_height + bob, 0), smooth)
	camera.rotation = Vector3(pitch_now, 0, tilt)
	if viewmodel:
		viewmodel.position.z = lerpf(viewmodel.position.z, -0.62, 1.0 - exp(-delta * 15.0))
		viewmodel.position.y = lerpf(viewmodel.position.y, -0.28 + bob * 0.5, smooth)
	if screen_shake > 0.0:
		camera.rotation.x += rng.randf_range(-screen_shake, screen_shake)
		screen_shake = move_toward(screen_shake, 0.0, delta * 0.28)
	_update_crosshair()

# PLAYER: smoothed WASD, sprint, jump, crouch, head bob, sway, and footsteps.
func _move_player(delta: float) -> void:
	var data: Dictionary = state[player]
	if data.dead:
		return
	var x := float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_A))
	var z := float(Input.is_key_pressed(KEY_S)) - float(Input.is_key_pressed(KEY_W))
	var wish := Vector3(x, 0, z).normalized().rotated(Vector3.UP, yaw_now)
	var sprinting := Input.is_key_pressed(KEY_SHIFT) and not is_crouched and wish.length_squared() > 0.0
	var speed := 3.0 if is_crouched else 8.0 if sprinting else 5.2
	var flat := Vector3(player.velocity.x, 0, player.velocity.z)
	flat = flat.move_toward(wish * speed, (25.0 if player.is_on_floor() else 7.0) * delta)
	player.velocity.x = flat.x
	player.velocity.z = flat.z
	if not player.is_on_floor():
		player.velocity.y -= 22.0 * delta
	elif jump_request and not is_crouched:
		player.velocity.y = 7.6
		_play_tone(jump_sfx, 280.0, 0.09, 0.4)
	jump_request = false
	player.move_and_slide()
	_animate_model(player, flat.length(), sprinting, delta)
	if player.is_on_floor() and flat.length() > 1.2:
		footstep_timer -= delta
		if footstep_timer <= 0.0:
			_play_tone(footstep_sfx, 82.0 if not sprinting else 105.0, 0.05, 0.22)
			footstep_timer = 0.55 if is_crouched else 0.31 if sprinting else 0.43

func _set_crouched(value: bool) -> void:
	is_crouched = value
	var capsule := state[player].capsule as CapsuleShape3D
	capsule.height = 1.3 if is_crouched else 1.85
	(state[player].collision as CollisionShape3D).position.y = capsule.height * 0.5

# BOTS: nearest-enemy decisions, low-health retreats, grid pathfinding, burst aim.
func _update_bots(delta: float) -> void:
	for bot in bots:
		if not is_instance_valid(bot):
			continue
		var data: Dictionary = state[bot]
		if data.dead:
			data.respawn -= delta
			if data.respawn <= 0.0:
				_respawn_unit(bot)
			continue
		var enemy := _nearest_enemy(bot)
		if not enemy:
			continue
		var distance := bot.global_position.distance_to(enemy.global_position)
		var visible := distance < 52.0 and _can_see(bot, enemy)
		var goal: Vector3 = enemy.global_position
		if data.health < 38.0:
			goal = _retreat_cover(bot)
		elif not visible and distance > 12.0:
			var cover := _pick_cover_goal(bot, enemy)
			if cover != Vector3.INF and bot.global_position.distance_to(cover) > 2.0:
				goal = cover
		var should_move: bool = not visible or distance > 11.0 or data.health < 38.0
		_move_bot(bot, goal if should_move else bot.global_position, delta)
		if visible:
			var aim := enemy.global_position - bot.global_position
			bot.rotation.y = lerp_angle(bot.rotation.y, atan2(-aim.x, -aim.z), 1.0 - exp(-delta * 8.0))
			if data.aim_target != enemy:
				data.aim_target = enemy
				data.aim_wait = 0.3
			else:
				data.aim_wait = maxf(0.0, data.aim_wait - delta)
			data.burst_pause = maxf(0.0, data.burst_pause - delta)
			data.shot_clock = maxf(0.0, data.shot_clock - delta)
			if data.aim_wait <= 0.0 and data.burst_pause <= 0.0 and data.shot_clock <= 0.0:
				if data.burst_left <= 0:
					data.burst_left = rng.randi_range(2, 4)
					data.burst_pause = rng.randf_range(0.35, 0.65)
				else:
					data.burst_left -= 1
					data.shot_clock = rng.randf_range(0.12, 0.2)
					if rng.randf() > 0.2:
						_damage_unit(enemy, rng.randf_range(8.0, 14.0), bot)
					_play_tone(shoot_sfx, rng.randf_range(105.0, 155.0), 0.045, 0.12)
					_spawn_bot_muzzle(bot)
		else:
			data.aim_target = null
			data.aim_wait = 0.3
		_animate_model(bot, Vector2(bot.velocity.x, bot.velocity.z).length(), false, delta)

func _move_bot(bot: CharacterBody3D, goal: Vector3, delta: float) -> void:
	var data: Dictionary = state[bot]
	data.path_clock = maxf(0.0, data.path_clock - delta)
	if data.path_clock <= 0.0 or data.path_goal.distance_to(goal) > 3.5:
		data.path_goal = goal
		data.path = _find_path(bot.global_position, goal)
		data.path_index = 0
		data.path_clock = 0.55
	var path: Array = data.path
	while data.path_index < path.size() and bot.global_position.distance_to(path[data.path_index]) < 1.15:
		data.path_index += 1
	var direction := Vector3.ZERO
	if data.path_index < path.size():
		direction = path[data.path_index] - bot.global_position
		direction.y = 0.0
		if direction.length_squared() > 0.01:
			direction = direction.normalized()
	var flat := Vector3(bot.velocity.x, 0, bot.velocity.z)
	flat = flat.move_toward(direction * 3.5, 11.0 * delta)
	bot.velocity.x = flat.x
	bot.velocity.z = flat.z
	if not bot.is_on_floor():
		bot.velocity.y -= 22.0 * delta
	else:
		bot.velocity.y = 0.0
	bot.move_and_slide()
	if flat.length() > 0.2:
		bot.rotation.y = lerp_angle(bot.rotation.y, atan2(-direction.x, -direction.z), 1.0 - exp(-delta * 7.0))

func _find_path(from_pos: Vector3, to_pos: Vector3) -> Array[Vector3]:
	var start := _nearest_open_cell(_cell_for(from_pos))
	var goal := _nearest_open_cell(_cell_for(to_pos))
	var result: Array[Vector3] = []
	if start == goal:
		return result
	var queue: Array[Vector2i] = [start]
	var came_from: Dictionary = {start: start}
	var read_index := 0
	var directions := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]
	while read_index < queue.size():
		var current: Vector2i = queue[read_index]
		read_index += 1
		if current == goal:
			break
		for offset in directions:
			var step: Vector2i = offset
			var next_cell := current + step
			if came_from.has(next_cell) or not _cell_is_open(next_cell):
				continue
			if step.x != 0 and step.y != 0:
				if not _cell_is_open(current + Vector2i(step.x, 0)) or not _cell_is_open(current + Vector2i(0, step.y)):
					continue
			came_from[next_cell] = current
			queue.append(next_cell)
	if not came_from.has(goal):
		return result
	var cell := goal
	while cell != start:
		result.push_front(_world_for_cell(cell))
		cell = came_from[cell]
	return result

func _cell_for(position: Vector3) -> Vector2i:
	return Vector2i(clampi(int(floor((position.x + 40.0) / GRID_STEP)), 0, GRID_SIZE - 1), clampi(int(floor((position.z + 40.0) / GRID_STEP)), 0, GRID_SIZE - 1))

func _world_for_cell(cell: Vector2i) -> Vector3:
	return Vector3(-40.0 + (cell.x + 0.5) * GRID_STEP, 0, -40.0 + (cell.y + 0.5) * GRID_STEP)

func _nearest_open_cell(origin: Vector2i) -> Vector2i:
	if _cell_is_open(origin):
		return origin
	for radius in range(1, 8):
		for x in range(-radius, radius + 1):
			for z in range(-radius, radius + 1):
				var cell := origin + Vector2i(x, z)
				if _cell_is_open(cell):
					return cell
	return origin

func _cell_is_open(cell: Vector2i) -> bool:
	if cell.x < 1 or cell.y < 1 or cell.x >= GRID_SIZE - 1 or cell.y >= GRID_SIZE - 1:
		return false
	var pos := _world_for_cell(cell)
	var point := Vector2(pos.x, pos.z)
	for obstacle in nav_obstacles:
		if obstacle.has_point(point):
			return false
	return true

func _nearest_enemy(unit: CharacterBody3D) -> CharacterBody3D:
	var best: CharacterBody3D = null
	var best_distance := INF
	for other in units:
		if other == unit or not is_instance_valid(other) or state[other].dead or state[other].team == state[unit].team:
			continue
		var distance := unit.global_position.distance_squared_to(other.global_position)
		if distance < best_distance:
			best_distance = distance
			best = other
	return best

func _can_see(shooter: CharacterBody3D, target: CharacterBody3D) -> bool:
	var from := shooter.global_position + Vector3(0, 1.45, 0)
	var to := target.global_position + Vector3(0, 1.35, 0)
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.exclude = [shooter.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return not hit.is_empty() and hit.collider == target

func _retreat_cover(bot: CharacterBody3D) -> Vector3:
	var home_x := -33.0 if state[bot].team == "RED" else 33.0
	var best := Vector3(home_x, 0, 0)
	var best_distance := INF
	for cover in cover_spots:
		if signf(cover.x) != signf(home_x):
			continue
		var distance := bot.global_position.distance_squared_to(cover)
		if distance < best_distance:
			best_distance = distance
			best = cover
	return best

func _pick_cover_goal(bot: CharacterBody3D, enemy: CharacterBody3D) -> Vector3:
	var best := Vector3.INF
	var best_cost := INF
	for cover in cover_spots:
		var bot_distance := bot.global_position.distance_to(cover)
		var enemy_distance := enemy.global_position.distance_to(cover)
		if bot_distance > 26.0 or enemy_distance > enemy.global_position.distance_to(bot.global_position) + 2.0:
			continue
		var cost := bot_distance + enemy_distance * 0.3
		if cost < best_cost:
			best_cost = cost
			best = cover
	return best

func _damage_unit(victim: CharacterBody3D, amount: float, attacker: CharacterBody3D) -> void:
	if not state.has(victim) or state[victim].dead or state[victim].team == state[attacker].team:
		return
	var data: Dictionary = state[victim]
	data.health = maxf(0.0, data.health - amount)
	data.hit_by[attacker] = game_clock
	if victim == player:
		hurt_flash_timer = 0.24
		hurt_flash.color.a = 0.25
	if data.health <= 0.0:
		_eliminate(victim, attacker)

# COMBAT: first-person rifle, raycast, reload, hit marker, recoil, and effects.
func _fire_player() -> void:
	if not match_live or fire_timer > 0.0 or reloading or state[player].dead:
		return
	var gun: Dictionary = GUNS[selected_gun]
	if magazines[selected_gun] <= 0:
		_begin_reload()
		return
	magazines[selected_gun] -= 1
	fire_timer = gun.rate
	recoil = minf(recoil + 0.024, 0.16)
	screen_shake = 0.035
	viewmodel.position.z = -0.48
	view_muzzle_light.visible = true
	view_muzzle_flash.visible = true
	get_tree().create_timer(0.045).timeout.connect(func():
		if is_instance_valid(view_muzzle_light): view_muzzle_light.visible = false
		if is_instance_valid(view_muzzle_flash): view_muzzle_flash.visible = false
	)
	_play_tone(shoot_sfx, rng.randf_range(95.0, 138.0), 0.07, 0.62)
	var origin := camera.global_position
	var direction := -camera.global_transform.basis.z
	var query := PhysicsRayQueryParameters3D.create(origin, origin + direction * gun.range)
	query.exclude = [player.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		_spawn_impact(hit.position)
		var target := hit.collider as CharacterBody3D
		if target != null and state.has(target) and state[target].team == "BLUE":
			hitmarker_timer = 0.16
			_play_tone(hit_sfx, 610.0, 0.065, 0.48)
			_damage_unit(target, gun.damage, player)

func _begin_reload() -> void:
	if reloading or magazines[selected_gun] >= GUNS[selected_gun].mag or reserve_ammo[selected_gun] <= 0:
		return
	reloading = true
	reload_timer = GUNS[selected_gun].reload

func _finish_reload() -> void:
	var needed: int = GUNS[selected_gun].mag - magazines[selected_gun]
	var loaded: int = mini(needed, reserve_ammo[selected_gun])
	magazines[selected_gun] += loaded
	reserve_ammo[selected_gun] -= loaded
	reloading = false

func _choose_gun(index: int) -> void:
	selected_gun = clampi(index, 0, GUNS.size() - 1)
	reloading = false

func _eliminate(victim: CharacterBody3D, killer: CharacterBody3D) -> void:
	var dead_data: Dictionary = state[victim]
	var killer_data: Dictionary = state[killer]
	dead_data.dead = true
	dead_data.deaths += 1
	dead_data.death_angle = -1.48 if rng.randf() < 0.5 else 1.48
	(dead_data.collision as CollisionShape3D).set_deferred("disabled", true)
	killer_data.kills += 1
	for helper in dead_data.hit_by:
		if helper != killer and is_instance_valid(helper) and state.has(helper) and state[helper].team == killer_data.team:
			if game_clock - float(dead_data.hit_by[helper]) < 8.0:
				state[helper].assists += 1
	if killer_data.team == "RED":
		red_score += 1
	else:
		blue_score += 1
	_add_feed("%s eliminated %s" % [killer_data.name, dead_data.name])
	_spawn_death_burst(victim.global_position + Vector3(0, 1.0, 0), dead_data.team)
	_play_tone(death_sfx, 165.0, 0.24, 0.58)
	if victim == player:
		player_respawn_timer = 3.0
	else:
		dead_data.respawn = 3.0
	if red_score >= SCORE_TO_WIN:
		_end_game("RED")
	elif blue_score >= SCORE_TO_WIN:
		_end_game("BLUE")

func _team_spawn(team: String, z_offset: float) -> Vector3:
	return Vector3(-34.0 if team == "RED" else 34.0, 0.0, z_offset)

func _respawn_unit(unit: CharacterBody3D) -> void:
	if not is_instance_valid(unit):
		return
	var data: Dictionary = state[unit]
	data.health = 100.0
	data.dead = false
	data.hit_by.clear()
	data.path.clear()
	data.respawn = -1.0
	unit.rotation = Vector3.ZERO
	unit.velocity = Vector3.ZERO
	unit.position = _team_spawn(data.team, rng.randf_range(-10.0, 10.0))
	(data.capsule as CapsuleShape3D).height = 1.85
	(data.collision as CollisionShape3D).position.y = 0.925
	(data.collision as CollisionShape3D).set_deferred("disabled", false)
	if unit == player:
		is_crouched = false
		player_respawn_timer = -1.0

func _animate_dead_units(delta: float) -> void:
	for unit in units:
		if is_instance_valid(unit) and state[unit].dead:
			unit.rotation.z = lerpf(unit.rotation.z, state[unit].death_angle, 1.0 - exp(-delta * 5.0))

func _add_feed(text: String) -> void:
	kill_feed.push_front({"text": text, "time": 3.0})
	while kill_feed.size() > 5:
		kill_feed.pop_back()

func _spawn_bot_muzzle(unit: CharacterBody3D) -> void:
	var flash := MeshInstance3D.new()
	var flash_mesh := SphereMesh.new()
	flash_mesh.radius = 0.09
	flash_mesh.height = 0.18
	flash_mesh.radial_segments = 6
	flash_mesh.rings = 3
	flash.mesh = flash_mesh
	flash.scale = Vector3(1.0, 0.8, 1.8)
	flash.position = unit.global_position + Vector3(0, 1.35, 0) - unit.global_transform.basis.z * 0.72
	flash.material_override = _make_material(Color("ffcc72") if state[unit].team == "RED" else Color("a8d9ff"), true)
	add_child(flash)
	get_tree().create_timer(0.055).timeout.connect(flash.queue_free)
	var flare := OmniLight3D.new()
	flare.position = unit.global_position + Vector3(0, 1.35, 0) - unit.global_transform.basis.z * 0.6
	flare.light_color = Color("ff9b52") if state[unit].team == "RED" else Color("62b6ff")
	flare.light_energy = 2.0
	flare.omni_range = 3.0
	add_child(flare)
	get_tree().create_timer(0.05).timeout.connect(flare.queue_free)

func _spawn_impact(position: Vector3) -> void:
	var particles := CPUParticles3D.new()
	particles.position = position
	particles.amount = 12
	particles.lifetime = 0.28
	particles.one_shot = true
	particles.explosiveness = 1.0
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3.UP
	process.spread = 180.0
	process.initial_velocity_min = 1.0
	process.initial_velocity_max = 3.2
	process.gravity = Vector3(0, -2.0, 0)
	particles.process_material = process
	var sphere := SphereMesh.new()
	sphere.radius = 0.045
	sphere.height = 0.09
	sphere.radial_segments = 5
	sphere.rings = 3
	particles.mesh = sphere
	particles.material_override = _make_material(Color("ffd47e"), true)
	add_child(particles)
	particles.emitting = true
	get_tree().create_timer(0.5).timeout.connect(particles.queue_free)

func _spawn_death_burst(position: Vector3, team: String) -> void:
	var particles := CPUParticles3D.new()
	particles.position = position
	particles.amount = 26
	particles.lifetime = 0.55
	particles.one_shot = true
	particles.explosiveness = 1.0
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3.UP
	process.spread = 180.0
	process.initial_velocity_min = 1.8
	process.initial_velocity_max = 4.4
	process.gravity = Vector3(0, -4.0, 0)
	particles.process_material = process
	var sphere := SphereMesh.new()
	sphere.radius = 0.07
	sphere.height = 0.14
	sphere.radial_segments = 5
	sphere.rings = 3
	particles.mesh = sphere
	particles.material_override = _make_material(Color("ff6255") if team == "RED" else Color("67aaff"), true)
	add_child(particles)
	particles.emitting = true
	get_tree().create_timer(0.9).timeout.connect(particles.queue_free)

# MAP: 80x80 arena with a code-drawn grid, 2 buildings, center tower, barriers.
func _build_map() -> void:
	var ground := _add_box("GridGround", Vector3(80, 1, 80), Vector3(0, -0.5, 0), Color.WHITE, true, false)
	var ground_material := _make_material(Color.WHITE)
	ground_material.albedo_texture = _make_grid_texture()
	ground_material.uv1_scale = Vector3(5, 5, 1)
	ground.material_override = ground_material
	_add_box("NorthBoundary", Vector3(80, 8, 1.2), Vector3(0, 4, -40), Color("53636b"))
	_add_box("SouthBoundary", Vector3(80, 8, 1.2), Vector3(0, 4, 40), Color("53636b"))
	_add_box("WestBoundary", Vector3(1.2, 8, 80), Vector3(-40, 4, 0), Color("53636b"))
	_add_box("EastBoundary", Vector3(1.2, 8, 80), Vector3(40, 4, 0), Color("53636b"))
	_add_box("RedBaseLine", Vector3(0.9, 0.04, 26), Vector3(-34, 0.03, 0), Color("c9413b"), false)
	_add_box("BlueBaseLine", Vector3(0.9, 0.04, 26), Vector3(34, 0.03, 0), Color("3477d2"), false)
	_add_box("CenterLine", Vector3(0.12, 0.04, 72), Vector3(0, 0.04, 0), Color("d3c77d"), false)
	var crate_specs := [
		[Vector3(5, 3, 5), Vector3(-20, 1.5, -19)], [Vector3(5, 3, 5), Vector3(-20, 1.5, 19)],
		[Vector3(5, 3, 5), Vector3(20, 1.5, -19)], [Vector3(5, 3, 5), Vector3(20, 1.5, 19)],
		[Vector3(7, 2.6, 3), Vector3(-8, 1.3, -15)], [Vector3(7, 2.6, 3), Vector3(8, 1.3, 15)],
		[Vector3(3, 3.2, 8), Vector3(-30, 1.6, 0)], [Vector3(3, 3.2, 8), Vector3(30, 1.6, 0)],
		[Vector3(6, 2, 4), Vector3(-9, 1, 28)], [Vector3(6, 2, 4), Vector3(9, 1, -28)],
	]
	for index in range(crate_specs.size()):
		var spec: Array = crate_specs[index]
		var block: Vector3 = spec[0]
		var point: Vector3 = spec[1]
		_add_box("Crate_%02d" % index, block, point, Color("98704b") if index % 2 == 0 else Color("64747a"))
		cover_spots.append(point + Vector3(0, 0, 4.5 if point.z < 0 else -4.5))
	_add_building(Vector3(-23, 0, 0))
	_add_building(Vector3(23, 0, 0))
	_add_tower()
	for side in [-1, 1]:
		for z in [-20, 20]:
			_add_box("SideBarrier", Vector3(10, 2.5, 1.2), Vector3(float(side) * 32, 1.25, z), Color("6d7b7e"))
			cover_spots.append(Vector3(float(side) * 32, 0, z - 5 if z > 0 else z + 5))
	_build_clouds()

func _make_grid_texture() -> ImageTexture:
	var image := Image.create(128, 128, false, Image.FORMAT_RGBA8)
	image.fill(Color("3b484b"))
	for y in range(128):
		for x in range(128):
			if y % 16 == 0 or x % 16 == 0:
				image.set_pixel(x, y, Color("687779"))
			elif (int(x / 16) + int(y / 16)) % 2 == 0:
				image.set_pixel(x, y, Color("414e51"))
	return ImageTexture.create_from_image(image)

func _add_box(label: String, size: Vector3, position: Vector3, color: Color, collider: bool = true, block_path: bool = true) -> MeshInstance3D:
	var mesh_node := MeshInstance3D.new()
	mesh_node.name = label
	var box := BoxMesh.new()
	box.size = size
	mesh_node.mesh = box
	mesh_node.position = position
	mesh_node.material_override = _make_material(color)
	add_child(mesh_node)
	if collider:
		var body := StaticBody3D.new()
		body.name = label + "Body"
		body.position = position
		var shape_node := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = size
		shape_node.shape = shape
		body.add_child(shape_node)
		add_child(body)
		if block_path:
			nav_obstacles.append(Rect2(Vector2(position.x - size.x * 0.5 - 0.45, position.z - size.z * 0.5 - 0.45), Vector2(size.x + 0.9, size.z + 0.9)))
	return mesh_node

func _add_building(center: Vector3) -> void:
	var width := 12.0
	var depth := 10.0
	var height := 4.0
	var wall := Color("56676e")
	_add_box("BuildingBack", Vector3(width, height, 0.65), center + Vector3(0, height * 0.5, -depth * 0.5), wall)
	_add_box("BuildingLeft", Vector3(0.65, height, depth), center + Vector3(-width * 0.5, height * 0.5, 0), wall)
	_add_box("BuildingRight", Vector3(0.65, height, depth), center + Vector3(width * 0.5, height * 0.5, 0), wall)
	_add_box("BuildingFrontLeft", Vector3(width * 0.34, height, 0.65), center + Vector3(-width * 0.33, height * 0.5, depth * 0.5), wall)
	_add_box("BuildingFrontRight", Vector3(width * 0.34, height, 0.65), center + Vector3(width * 0.33, height * 0.5, depth * 0.5), wall)
	_add_box("BuildingRoof", Vector3(width + 0.6, 0.45, depth + 0.6), center + Vector3(0, height + 0.22, 0), Color("35444a"))
	_add_box("BuildingSign", Vector3(2.4, 0.6, 0.12), center + Vector3(0, 3.2, depth * 0.5 + 0.4), Color("ad8952"), false)
	cover_spots.append(center + Vector3(0, 0, depth * 0.5 + 3.0))

func _add_tower() -> void:
	for x in [-3.8, 3.8]:
		for z in [-3.8, 3.8]:
			_add_box("TowerPost", Vector3(0.8, 5.5, 0.8), Vector3(x, 2.75, z), Color("586970"))
	_add_box("TowerDeck", Vector3(9, 0.65, 9), Vector3(0, 5.7, 0), Color("46575e"))
	_add_box("TowerRearRail", Vector3(9, 1, 0.35), Vector3(0, 6.55, -4.2), Color("879295"))
	_add_box("TowerLeftRail", Vector3(0.35, 1, 8.5), Vector3(-4.2, 6.55, 0), Color("879295"))
	_add_box("TowerRightRail", Vector3(0.35, 1, 8.5), Vector3(4.2, 6.55, 0), Color("879295"))
	for step in range(6):
		_add_box("TowerStep", Vector3(3.6, 0.35, 1), Vector3(0, 0.2 + step * 0.55, 5 + step * 0.75), Color("65777c"))
	cover_spots.append_array([Vector3(-6.5, 0, 0), Vector3(6.5, 0, 0), Vector3(0, 0, -6.5), Vector3(0, 0, 8.5)])

func _build_clouds() -> void:
	for cloud_index in range(9):
		var center := Vector3(rng.randf_range(-34, 34), rng.randf_range(24, 30), rng.randf_range(-34, 34))
		for puff in range(4):
			var cloud := MeshInstance3D.new()
			var sphere := SphereMesh.new()
			sphere.radius = rng.randf_range(1.8, 3.1)
			sphere.height = sphere.radius * 0.7
			sphere.radial_segments = 7
			sphere.rings = 4
			cloud.mesh = sphere
			cloud.position = center + Vector3((puff - 1.5) * 2.1, rng.randf_range(-0.4, 0.4), rng.randf_range(-0.5, 0.5))
			var material := _make_material(Color(0.82, 0.88, 0.92, 0.78))
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			cloud.material_override = material
			add_child(cloud)

func _build_teams() -> void:
	player = _create_unit("RED", true, "Red Player", Vector3(-34, 0, 0))
	for index in range(4):
		_create_unit("RED", false, "Red Bot %d" % (index + 1), Vector3(-34, 0, -10 + index * 6.5))
	for index in range(5):
		_create_unit("BLUE", false, "Blue Bot %d" % (index + 1), Vector3(34, 0, -13 + index * 6.5))

func _create_unit(team: String, human: bool, display_name: String, position: Vector3) -> CharacterBody3D:
	var unit := CharacterBody3D.new()
	unit.name = display_name.replace(" ", "")
	unit.position = position
	unit.collision_layer = 2
	unit.collision_mask = 1
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.38
	capsule.height = 1.85
	var collision := CollisionShape3D.new()
	collision.shape = capsule
	collision.position.y = 0.925
	unit.add_child(collision)
	var model := _build_character(unit, team, display_name)
	add_child(unit)
	state[unit] = {
		"team": team, "name": display_name, "human": human, "health": 100.0,
		"kills": 0, "deaths": 0, "assists": 0, "dead": false,
		"collision": collision, "capsule": capsule, "model": model.root,
		"limbs": model.limbs, "tag": model.tag, "hit_by": {},
		"respawn": -1.0, "path": [], "path_index": 0,
		"path_goal": Vector3(99999, 0, 99999), "path_clock": 0.0,
		"aim_target": null, "aim_wait": 0.3, "burst_left": 0,
		"burst_pause": 0.0, "shot_clock": 0.0, "death_angle": 1.4,
	}
	units.append(unit)
	if human:
		model.root.visible = false
		model.tag.visible = false
	else:
		bots.append(unit)
	return unit

func _build_character(unit: CharacterBody3D, team: String, display_name: String) -> Dictionary:
	var team_color := Color("c9413b") if team == "RED" else Color("3477d2")
	var skin_colors := [Color("d8a27b"), Color("9e684a"), Color("efc49a"), Color("bd8060")]
	var skin_index: int = abs(hash(display_name)) % skin_colors.size()
	var skin: Color = skin_colors[skin_index]
	var root := Node3D.new()
	root.name = "LowPolyCharacter"
	unit.add_child(root)
	var torso := Node3D.new()
	torso.position.y = 1.08
	root.add_child(torso)
	_add_capsule_part(torso, Vector3(0.66, 0.74, 0.38), Vector3.ZERO, team_color, "TeamShirt")
	_add_model_box(torso, Vector3(0.42, 0.32, 0.08), Vector3(0, 0.12, -0.23), Color("303940"), "ChestVest")
	_add_model_box(torso, Vector3(0.56, 0.12, 0.39), Vector3(0, -0.33, 0), Color("151b20"), "Belt")
	_add_model_box(torso, Vector3(0.15, 0.18, 0.1), Vector3(-0.19, -0.2, -0.24), Color("b99455"), "LeftPouch")
	_add_model_box(torso, Vector3(0.15, 0.18, 0.1), Vector3(0.19, -0.2, -0.24), Color("b99455"), "RightPouch")
	var limbs := {"torso": torso}
	for side in [-1, 1]:
		var arm := Node3D.new()
		arm.position = Vector3(float(side) * 0.43, 1.35, 0)
		root.add_child(arm)
		_add_capsule_part(arm, Vector3(0.23, 0.67, 0.27), Vector3(0, -0.28, 0), team_color.darkened(0.12), "Sleeve")
		_add_capsule_part(arm, Vector3(0.25, 0.19, 0.27), Vector3(0, -0.68, -0.01), skin.darkened(0.12), "Glove")
		_add_capsule_part(arm, Vector3(0.29, 0.2, 0.31), Vector3(0, -0.02, 0), team_color.lightened(0.08), "ShoulderPad")
		limbs["arm_left" if side < 0 else "arm_right"] = arm
		var leg := Node3D.new()
		leg.position = Vector3(float(side) * 0.18, 0.75, 0)
		root.add_child(leg)
		_add_capsule_part(leg, Vector3(0.28, 0.68, 0.32), Vector3(0, -0.32, 0), Color("303840"), "DarkPants")
		_add_model_box(leg, Vector3(0.3, 0.2, 0.4), Vector3(0, -0.66, -0.04), Color("171d21"), "Boot")
		limbs["leg_left" if side < 0 else "leg_right"] = leg
	var head := MeshInstance3D.new()
	var head_mesh := SphereMesh.new()
	head_mesh.radius = 0.28
	head_mesh.height = 0.53
	head_mesh.radial_segments = 8
	head_mesh.rings = 5
	head.mesh = head_mesh
	head.position = Vector3(0, 1.76, 0)
	head.material_override = _make_material(skin)
	root.add_child(head)
	var helmet := MeshInstance3D.new()
	var helmet_mesh := CylinderMesh.new()
	helmet_mesh.top_radius = 0.29
	helmet_mesh.bottom_radius = 0.32
	helmet_mesh.height = 0.19
	helmet_mesh.radial_segments = 7
	helmet.mesh = helmet_mesh
	helmet.position.y = 2.0
	helmet.material_override = _make_material(Color("252d33"))
	root.add_child(helmet)
	_add_model_box(root, Vector3(0.38, 0.16, 0.31), Vector3(0, 1.64, -0.12), Color("262e34"), "FaceMask")
	_add_model_box(root, Vector3(0.48, 0.56, 0.22), Vector3(0, 1.12, 0.27), Color("303940"), "Backpack")
	var gun := Node3D.new()
	gun.position = Vector3(0.42, 1.15, -0.23)
	root.add_child(gun)
	_add_model_box(gun, Vector3(0.14, 0.14, 0.62), Vector3(0, 0, -0.24), Color("11171c"), "RifleBody")
	_add_model_box(gun, Vector3(0.11, 0.1, 0.3), Vector3(0, -0.03, 0.18), Color("353d42"), "RifleStock")
	var tag := Label3D.new()
	tag.text = display_name
	tag.position.y = 2.38
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	tag.fixed_size = true
	tag.font_size = 30
	tag.outline_size = 6
	tag.modulate = team_color.lightened(0.4)
	tag.no_depth_test = true
	unit.add_child(tag)
	return {"root": root, "limbs": limbs, "tag": tag}

func _add_model_box(parent: Node3D, size: Vector3, position: Vector3, color: Color, label: String) -> MeshInstance3D:
	var mesh_node := MeshInstance3D.new()
	mesh_node.name = label
	var box := BoxMesh.new()
	box.size = size
	mesh_node.mesh = box
	mesh_node.position = position
	mesh_node.material_override = _make_material(color)
	parent.add_child(mesh_node)
	return mesh_node

func _add_capsule_part(parent: Node3D, size: Vector3, position: Vector3, color: Color, label: String) -> MeshInstance3D:
	var mesh_node := MeshInstance3D.new()
	mesh_node.name = label
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.5
	capsule.height = 1.5
	capsule.radial_segments = 7
	capsule.rings = 3
	mesh_node.mesh = capsule
	mesh_node.scale = Vector3(size.x, size.y / capsule.height, size.z)
	mesh_node.position = position
	mesh_node.material_override = _make_material(color)
	parent.add_child(mesh_node)
	return mesh_node

func _make_material(color: Color, unshaded: bool = false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.82
	if unshaded:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return material

func _animate_model(unit: CharacterBody3D, speed: float, sprinting: bool, delta: float) -> void:
	var data: Dictionary = state[unit]
	var limbs: Dictionary = data.limbs
	if data.dead:
		return
	var moving := speed > 0.35
	var pace := 11.5 if sprinting else 7.5
	var swing := sin(game_clock * pace) * (0.72 if sprinting else 0.46) if moving else 0.0
	var blend := 1.0 - exp(-delta * 12.0)
	limbs.leg_left.rotation.x = lerpf(limbs.leg_left.rotation.x, swing, blend)
	limbs.leg_right.rotation.x = lerpf(limbs.leg_right.rotation.x, -swing, blend)
	limbs.arm_left.rotation.x = lerpf(limbs.arm_left.rotation.x, -swing * 0.55, blend)
	limbs.arm_right.rotation.x = lerpf(limbs.arm_right.rotation.x, -0.28 if data.human else swing * 0.55, blend)
	limbs.torso.rotation.x = lerpf(limbs.torso.rotation.x, -0.1 if sprinting and moving else 0.0, blend)
	limbs.torso.position.y = 1.08 + (absf(sin(game_clock * pace * 2.0)) * 0.04 if moving else 0.0)

func _attach_player_camera() -> void:
	camera = $Camera3D as Camera3D
	camera.reparent(player, false)
	camera.position = Vector3(0, 1.62, 0)
	camera.current = true
	camera.near = 0.04
	_build_viewmodel()

func _build_viewmodel() -> void:
	viewmodel = Node3D.new()
	viewmodel.name = "FirstPersonRifle"
	viewmodel.position = Vector3(0.32, -0.28, -0.62)
	camera.add_child(viewmodel)
	_add_view_box(Vector3(0.16, 0.18, 0.66), Vector3(0, 0, -0.25), Color("20272c"), "Receiver")
	_add_view_box(Vector3(0.11, 0.12, 0.38), Vector3(0, -0.02, -0.67), Color("11171b"), "Barrel")
	_add_view_box(Vector3(0.2, 0.15, 0.23), Vector3(0, -0.04, 0.22), Color("414b50"), "Stock")
	_add_view_box(Vector3(0.1, 0.16, 0.12), Vector3(0, 0.13, -0.25), Color("0c1216"), "Sight")
	_add_view_box(Vector3(0.14, 0.28, 0.16), Vector3(0, -0.23, -0.02), Color("30383d"), "Magazine")
	_add_view_box(Vector3(0.27, 0.22, 0.35), Vector3(-0.23, 0.05, -0.02), Color("c99a76"), "LeftGlove")
	_add_view_box(Vector3(0.24, 0.2, 0.31), Vector3(0.2, -0.08, 0.18), Color("c99a76"), "RightGlove")
	view_muzzle_light = OmniLight3D.new()
	view_muzzle_light.position = Vector3(0, 0, -0.88)
	view_muzzle_light.light_color = Color("ffaf62")
	view_muzzle_light.light_energy = 3.0
	view_muzzle_light.omni_range = 4.0
	view_muzzle_light.visible = false
	viewmodel.add_child(view_muzzle_light)
	view_muzzle_flash = MeshInstance3D.new()
	view_muzzle_flash.name = "MuzzleFlash"
	var flash_mesh := SphereMesh.new()
	flash_mesh.radius = 0.075
	flash_mesh.height = 0.15
	flash_mesh.radial_segments = 6
	flash_mesh.rings = 3
	view_muzzle_flash.mesh = flash_mesh
	view_muzzle_flash.position = Vector3(0, 0, -0.98)
	view_muzzle_flash.scale = Vector3(1.0, 0.8, 1.7)
	view_muzzle_flash.material_override = _make_material(Color("ffd27c"), true)
	view_muzzle_flash.visible = false
	viewmodel.add_child(view_muzzle_flash)

func _add_view_box(size: Vector3, position: Vector3, color: Color, label: String) -> void:
	var mesh_node := MeshInstance3D.new()
	mesh_node.name = label
	var box := BoxMesh.new()
	box.size = size
	mesh_node.mesh = box
	mesh_node.position = position
	mesh_node.material_override = _make_material(color)
	viewmodel.add_child(mesh_node)

# SOUND: short procedural tones, so no audio files or addons are needed.
func _build_sounds() -> void:
	shoot_sfx = _make_audio("Shoot")
	hit_sfx = _make_audio("Hit")
	death_sfx = _make_audio("Death")
	footstep_sfx = _make_audio("Footsteps")
	jump_sfx = _make_audio("Jump")
	win_sfx = _make_audio("Win")

func _make_audio(label: String) -> AudioStreamPlayer:
	var audio := AudioStreamPlayer.new()
	audio.name = label
	add_child(audio)
	return audio

func _play_tone(audio: AudioStreamPlayer, frequency: float, duration: float, volume: float) -> void:
	if not audio:
		return
	var stream := AudioStreamGenerator.new()
	stream.mix_rate = 22050
	stream.buffer_length = maxf(0.12, duration + 0.04)
	audio.stream = stream
	audio.volume_db = linear_to_db(volume)
	audio.play()
	var playback := audio.get_stream_playback() as AudioStreamGeneratorPlayback
	if not playback:
		return
	var buffer := PackedVector2Array()
	var count := int(stream.mix_rate * duration)
	for frame in range(count):
		var fade := minf(1.0, float(count - frame) / (stream.mix_rate * 0.018))
		var tone := sin(TAU * frequency * float(frame) / stream.mix_rate) * fade
		if frequency < 120.0:
			tone *= rng.randf_range(0.75, 1.0)
		buffer.append(Vector2(tone, tone))
	playback.push_buffer(buffer)

# HUD: score, health, ammo, kill feed, scoreboard, and start/end screens.
func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	hud_root = Control.new()
	hud_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(hud_root)
	red_label = _hud_label(Vector2(175, 56), Vector2(395, 14), "RED  0", 26, Color("ff6259"), true)
	var dash := _hud_label(Vector2(32, 56), Vector2(624, 14), "-", 25, Color.WHITE, true)
	blue_label = _hud_label(Vector2(175, 56), Vector2(710, 14), "0  BLUE", 26, Color("73aaff"), true)
	timer_label = _hud_label(Vector2(120, 56), Vector2(580, 14), "10:00", 21, Color("dce7eb"), true)
	for label in [red_label, dash, blue_label, timer_label]:
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var match_note := _hud_label(Vector2(420, 25), Vector2(430, 73), "5v5 TDM  •  FIRST TO 40", 14, Color("cad5d9"))
	match_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	health_bar = ProgressBar.new()
	health_bar.position = Vector2(22, 630)
	health_bar.size = Vector2(250, 22)
	health_bar.min_value = 0
	health_bar.max_value = 100
	health_bar.show_percentage = false
	health_bar.add_theme_stylebox_override("background", _panel_style(Color(0.04, 0.06, 0.075, 0.86), 7))
	health_bar.add_theme_stylebox_override("fill", _panel_style(Color("4db879"), 7))
	hud_root.add_child(health_bar)
	health_label = _hud_label(Vector2(250, 28), Vector2(22, 656), "HEALTH  100", 15, Color.WHITE)
	ammo_label = _hud_label(Vector2(260, 72), Vector2(995, 620), "AR-4 RIFLE\n30 / 120  •  R RELOAD", 16, Color.WHITE, true)
	feed_label = _hud_label(Vector2(350, 148), Vector2(908, 92), "", 14, Color("edf3f5"), true)
	crosshair = _hud_label(Vector2(34, 34), Vector2(623, 342), "+", 25, Color.WHITE)
	crosshair.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	crosshair.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var hints := _hud_label(Vector2(900, 22), Vector2(190, 690), "WASD MOVE  •  SHIFT SPRINT  •  SPACE JUMP  •  C CROUCH  •  1–3 GUNS  •  R RELOAD", 11, Color("c4d0d4"))
	hints.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hurt_flash = ColorRect.new()
	hurt_flash.color = Color(0.9, 0.03, 0.025, 0.0)
	hurt_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hurt_flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud_root.add_child(hurt_flash)
	board_label = _hud_label(Vector2(450, 330), Vector2(415, 190), "", 15, Color.WHITE, true)
	board_label.name = "Scoreboard"
	board_label.visible = false

func _hud_label(size: Vector2, position: Vector2, text: String, font_size: int, color: Color, boxed: bool = false) -> Label:
	var label := Label.new()
	label.size = size
	label.position = position
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	label.add_theme_constant_override("shadow_offset_x", 2)
	label.add_theme_constant_override("shadow_offset_y", 2)
	if boxed:
		label.add_theme_stylebox_override("normal", _panel_style(Color(0.035, 0.055, 0.07, 0.86), 9))
	hud_root.add_child(label)
	return label

func _panel_style(color: Color, radius: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(radius)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 5
	style.content_margin_bottom = 5
	return style

func _make_menu(title_text: String, subtitle_text: String, button_text: String, callback: Callable, add_sensitivity: bool) -> Control:
	var overlay := Control.new()
	overlay.name = title_text.replace(" ", "") + "Menu"
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var shade := ColorRect.new()
	shade.color = Color(0.015, 0.025, 0.04, 0.84)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(shade)
	var card := PanelContainer.new()
	card.name = "Card"
	card.anchor_left = 0.5
	card.anchor_right = 0.5
	card.anchor_top = 0.5
	card.anchor_bottom = 0.5
	card.offset_left = -265
	card.offset_right = 265
	card.offset_top = -210
	card.offset_bottom = 210
	card.add_theme_stylebox_override("panel", _panel_style(Color(0.055, 0.08, 0.105, 0.98), 16))
	overlay.add_child(card)
	var stack := VBoxContainer.new()
	stack.name = "Stack"
	stack.add_theme_constant_override("separation", 16)
	card.add_child(stack)
	var title := Label.new()
	title.name = "Title"
	title.text = title_text
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 44)
	title.add_theme_color_override("font_color", Color("edf4f6"))
	stack.add_child(title)
	var subtitle := Label.new()
	subtitle.name = "Subtitle"
	subtitle.text = subtitle_text
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.add_theme_font_size_override("font_size", 16)
	subtitle.add_theme_color_override("font_color", Color("b8c8cf"))
	stack.add_child(subtitle)
	if add_sensitivity:
		var sensitivity_title := Label.new()
		sensitivity_title.text = "MOUSE SENSITIVITY"
		sensitivity_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		sensitivity_title.add_theme_font_size_override("font_size", 13)
		stack.add_child(sensitivity_title)
		var slider := HSlider.new()
		slider.min_value = 0.0008
		slider.max_value = 0.006
		slider.step = 0.0001
		slider.value = mouse_sensitivity
		slider.custom_minimum_size = Vector2(300, 24)
		slider.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		slider.value_changed.connect(func(value: float): mouse_sensitivity = value)
		stack.add_child(slider)
		var controls := Label.new()
		controls.text = "WASD move  •  Shift sprint  •  Space jump  •  C crouch\nMouse aim and left-click fire  •  R reload  •  1–3 change weapon"
		controls.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		controls.add_theme_font_size_override("font_size", 13)
		controls.add_theme_color_override("font_color", Color("9aadb6"))
		stack.add_child(controls)
	var button := Button.new()
	button.text = button_text
	button.custom_minimum_size = Vector2(220, 50)
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	button.add_theme_font_size_override("font_size", 19)
	button.pressed.connect(callback)
	stack.add_child(button)
	hud_root.add_child(overlay)
	return overlay

func _update_hud() -> void:
	if not red_label:
		return
	red_label.text = "RED  %d" % red_score
	blue_label.text = "%d  BLUE" % blue_score
	timer_label.text = "%02d:%02d" % [int(time_left) / 60, int(time_left) % 60]
	var player_state: Dictionary = state[player]
	health_bar.value = player_state.health
	health_label.text = "HEALTH  %d" % int(player_state.health)
	var gun: Dictionary = GUNS[selected_gun]
	ammo_label.text = "%s%s\n%d / %d  •  R RELOAD" % [gun.name, "  •  RELOADING" if reloading else "", magazines[selected_gun], reserve_ammo[selected_gun]]
	var lines: Array[String] = []
	for entry in kill_feed:
		lines.append(entry.text)
	feed_label.text = "\n".join(lines)
	var oldest := 3.0
	for entry in kill_feed:
		oldest = minf(oldest, entry.time)
	feed_label.modulate.a = clampf(oldest / 0.45, 0.0, 1.0) if not kill_feed.is_empty() else 1.0
	var rows := ["PLAYER                  K     D     A    TEAM"]
	for unit in units:
		var data: Dictionary = state[unit]
		rows.append("%-20s %2d    %2d    %2d    %s" % [data.name, data.kills, data.deaths, data.assists, data.team])
	board_label.text = "\n".join(rows)

func _update_crosshair() -> void:
	if not match_live or state[player].dead:
		crosshair.text = "+"
		crosshair.add_theme_color_override("font_color", Color.WHITE)
		return
	var origin := camera.global_position
	var direction := -camera.global_transform.basis.z
	var query := PhysicsRayQueryParameters3D.create(origin, origin + direction * GUNS[selected_gun].range)
	query.exclude = [player.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	var enemy: bool = not hit.is_empty() and state.has(hit.collider) and state[hit.collider].team == "BLUE" and not state[hit.collider].dead
	if hitmarker_timer > 0.0:
		crosshair.text = "×"
		crosshair.add_theme_color_override("font_color", Color("ffd56a"))
	elif enemy:
		crosshair.text = "•"
		crosshair.add_theme_color_override("font_color", Color("ff4d49"))
	else:
		crosshair.text = "+"
		crosshair.add_theme_color_override("font_color", Color.WHITE)

func _start_match() -> void:
	start_menu.visible = false
	match_over = false
	match_live = true
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _end_game(winner: String) -> void:
	if match_over:
		return
	match_live = false
	match_over = true
	firing = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	end_title.text = winner + (" WINS!" if winner != "DRAW" else "")
	end_score.text = "RED  %d   -   %d  BLUE" % [red_score, blue_score]
	end_menu.visible = true
	_play_tone(win_sfx, 520.0, 0.3, 0.6)

func _restart_match() -> void:
	red_score = 0
	blue_score = 0
	time_left = MATCH_SECONDS
	game_clock = 0.0
	match_over = false
	match_live = true
	firing = false
	start_menu.visible = false
	end_menu.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	for unit in units:
		var data: Dictionary = state[unit]
		data.health = 100.0
		data.kills = 0
		data.deaths = 0
		data.assists = 0
		data.dead = false
		data.hit_by.clear()
		data.path.clear()
		data.respawn = -1.0
		unit.rotation = Vector3.ZERO
		unit.velocity = Vector3.ZERO
		unit.position = _team_spawn(data.team, rng.randf_range(-10.0, 10.0))
		(data.collision as CollisionShape3D).set_deferred("disabled", false)
	player_respawn_timer = -1.0
	kill_feed.clear()
	magazines = [30, 36, 8]
	reserve_ammo = [120, 144, 48]
	selected_gun = 0
	reloading = false

