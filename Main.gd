extends Node3D

# ROBG: procedural Godot 4 Team Deathmatch game.
# The match rules are RED vs BLUE, five players on each team, first to 40.

const MATCH_SECONDS := 600.0
const SCORE_TO_WIN := 40
const GRID_STEP := 2.0
const GRID_SIZE := 45
const ARENA_HALF := 45.0
const GUNS := [
	{"name": "AK RIFLE", "damage": 29.0, "mag": 30, "reserve": 120, "rate": 0.14, "range": 140.0, "reload": 2.15, "recoil": 0.028},
	{"name": "COMPACT SMG", "damage": 18.0, "mag": 25, "reserve": 125, "rate": 0.085, "range": 88.0, "reload": 1.55, "recoil": 0.016},
]

@export_range(0.0005, 0.008, 0.0001) var mouse_sensitivity := 0.0022

var player: CharacterBody3D
var camera: Camera3D
var camera_pivot: Node3D
var spring_arm: SpringArm3D
var viewmodel: Node3D
var view_muzzle_light: OmniLight3D
var view_muzzle_flash: MeshInstance3D
var weapon_ak: Node3D
var weapon_smg: Node3D
var units: Array[CharacterBody3D] = []
var bots: Array[CharacterBody3D] = []
var state: Dictionary = {}
var nav_obstacles: Array[Rect2] = []
var cover_spots: Array[Vector3] = []
var explosive_barrels: Dictionary = {}
var surface_noise_texture: ImageTexture

var red_score := 0
var blue_score := 0
var time_left := MATCH_SECONDS
var match_live := false
var match_over := false
var paused := false
var camera_mode := 0 # 0 = first person, 1 = third person
var start_camera_mode := 0
var aiming := false
var camera_tag_timer := 0.0
var yaw_goal := 0.0
var yaw_now := 0.0
var pitch_goal := -0.04
var pitch_now := -0.04
var recoil := 0.0
var screen_shake := 0.0
var game_clock := 0.0
var player_last_damage_time := -999.0
var footstep_timer := 0.0
var fire_timer := 0.0
var reloading := false
var reload_timer := 0.0
var selected_gun := 0
var magazines := [30, 25]
var reserve_ammo := [120, 125]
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
var pause_menu: Control
var end_title: Label
var end_score: Label
var camera_choice_button: Button
var shoot_sfx: AudioStreamPlayer
var hit_sfx: AudioStreamPlayer
var death_sfx: AudioStreamPlayer
var footstep_sfx: AudioStreamPlayer
var jump_sfx: AudioStreamPlayer
var win_sfx: AudioStreamPlayer
var graphics_preset := 1 # 0 Low, 1 Medium, 2 High

func _ready() -> void:
	rng.randomize()
	_setup_input_map()
	surface_noise_texture = _make_surface_noise_texture()
	_build_map()
	_build_hud()
	_build_sounds()
	_build_teams()
	_attach_player_camera()
	start_menu = _make_menu("ROBG", "5v5 TEAM DEATHMATCH  •  RED vs BLUE  •  FIRST TO 40", "PLAY", _start_match, true)
	pause_menu = _make_menu("PAUSED", "MATCH PAUSED", "RESUME", _resume_match, false)
	end_menu = _make_menu("MATCH OVER", "", "PLAY AGAIN", _restart_match, false)
	end_title = end_menu.get_node("Card/Stack/Title") as Label
	end_score = end_menu.get_node("Card/Stack/Subtitle") as Label
	end_menu.visible = false
	pause_menu.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_update_hud()

func _setup_input_map() -> void:
	# Build actions in code so the project can be opened without manual setup.
	for action in ["move_left", "move_right", "move_forward", "move_back", "sprint"]:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
	_bind_physical_key("move_left", KEY_A)
	_bind_physical_key("move_right", KEY_D)
	_bind_physical_key("move_forward", KEY_W)
	_bind_physical_key("move_back", KEY_S)
	_bind_physical_key("sprint", KEY_SHIFT)

func _bind_physical_key(action: String, key: Key) -> void:
	for existing in InputMap.action_get_events(action):
		if existing is InputEventKey and existing.physical_keycode == key:
			return
	var binding := InputEventKey.new()
	binding.physical_keycode = key
	InputMap.action_add_event(action, binding)

func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and match_live and not paused and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var sensitivity_scale := 0.62 if aiming else 1.0
		yaw_goal -= event.relative.x * mouse_sensitivity * sensitivity_scale
		pitch_goal = clampf(pitch_goal - event.relative.y * mouse_sensitivity * sensitivity_scale, deg_to_rad(-85.0), deg_to_rad(85.0))
	# Mouse buttons and keyboard actions are checked independently so holding ADS,
	# firing and moving never suppresses another input stream.
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		aiming = event.pressed and match_live and not paused
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		firing = event.pressed and match_live and not paused
		if firing:
			_fire_player()
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE and match_live:
			_toggle_pause()
		if event.keycode == KEY_V and match_live and not paused:
			_set_camera_mode(1 - camera_mode)
		if event.keycode == KEY_SPACE and match_live:
			jump_request = true
		if event.keycode == KEY_C and match_live and not paused:
			_set_crouched(not is_crouched)
		if event.keycode == KEY_R and match_live and not paused:
			_begin_reload()
		if event.keycode == KEY_1 and match_live and not paused:
			_choose_gun(0)
		if event.keycode == KEY_2 and match_live and not paused:
			_choose_gun(1)
		if event.keycode == KEY_TAB and match_live:
			board_label.visible = true
		if event.keycode == KEY_ENTER and match_over:
			_restart_match()
	if event is InputEventKey and not event.pressed and event.keycode == KEY_TAB:
		board_label.visible = false

func _physics_process(delta: float) -> void:
	if not match_live or paused:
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
	var player_data: Dictionary = state[player]
	if not player_data.dead and game_clock - player_last_damage_time >= 5.0 and player_data.health < 100.0:
		player_data.health = minf(100.0, player_data.health + 14.0 * delta)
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
	if Input.is_action_pressed("sprint") and not is_crouched and walking:
		bob_height = 0.055
	var bob := sin(game_clock * (12.0 if bob_height > 0.04 else 8.0)) * bob_height
	var strafe_amount := flat_velocity.dot(player.global_transform.basis.x)
	var tilt := clampf(-strafe_amount * 0.007, -0.055, 0.055)
	var head_height := 1.05 if is_crouched else 1.62
	# A pitch-only pivot plus SpringArm keeps the camera upright and pushes it
	# forward on collision instead of letting the third-person view enter walls.
	if camera_pivot and spring_arm:
		camera_pivot.position.y = lerpf(camera_pivot.position.y, head_height + bob, smooth)
		camera_pivot.rotation = Vector3(pitch_now, 0.0, 0.0)
		var third_person := camera_mode == 1
		var target_arm := 2.25 if aiming else 3.2
		spring_arm.spring_length = lerpf(spring_arm.spring_length, target_arm if third_person else 0.0, smooth)
		spring_arm.position.x = lerpf(spring_arm.position.x, 0.82 if third_person else 0.0, smooth)
		# The arm extends along local -Z. Turn it around in third person so it
		# sits behind the player, then compensate on the camera to keep aiming forward.
		spring_arm.rotation.y = PI if third_person else 0.0
		camera.position = camera.position.lerp(Vector3.ZERO, smooth)
		camera.rotation = Vector3(0.0, PI if third_person else 0.0, 0.0)
	camera.fov = lerpf(camera.fov, 55.0 if aiming else 75.0, 1.0 - exp(-delta * 11.0))
	if viewmodel:
		var target_view_position := Vector3(0.02, -0.12, -0.42) if aiming else Vector3(0.32, -0.28 + bob * 0.5, -0.62)
		viewmodel.position = viewmodel.position.lerp(target_view_position, 1.0 - exp(-delta * 13.0))
	if screen_shake > 0.0:
		camera.rotation.x += rng.randf_range(-screen_shake, screen_shake)
		screen_shake = move_toward(screen_shake, 0.0, delta * 0.28)
	camera_tag_timer -= delta
	if camera_tag_timer <= 0.0:
		_update_name_tags()
		camera_tag_timer = 0.2
	_update_crosshair()

# PLAYER: smoothed WASD, sprint, jump, crouch, head bob, sway, and footsteps.
func _move_player(delta: float) -> void:
	var data: Dictionary = state[player]
	if data.dead:
		return
	var move_input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var wish := Vector3(move_input.x, 0, move_input.y).normalized().rotated(Vector3.UP, yaw_now)
	var sprinting := Input.is_action_pressed("sprint") and not is_crouched and wish.length_squared() > 0.0
	var speed := 3.0 if is_crouched else 8.0 if sprinting else 5.2
	if aiming:
		speed *= 0.68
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
	var model := state[player].model as Node3D
	model.scale.y = 0.78 if is_crouched else 1.0
	model.position.y = -0.18 if is_crouched else 0.0

# BOTS: nearest-enemy decisions, low-health retreats, grid pathfinding, burst aim.
func _update_bots(delta: float) -> void:
	for bot in bots:
		if not is_instance_valid(bot):
			continue
		var data: Dictionary = state[bot]
		if data.bot_reload > 0.0:
			data.bot_reload = maxf(0.0, data.bot_reload - delta)
			if data.bot_reload <= 0.0:
				data.bot_ammo = 30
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
			if data.bot_ammo <= 0 and data.bot_reload <= 0.0:
				data.bot_reload = rng.randf_range(1.4, 2.1)
				data.burst_left = 0
			if data.aim_wait <= 0.0 and data.burst_pause <= 0.0 and data.shot_clock <= 0.0 and data.bot_reload <= 0.0:
				if data.burst_left <= 0:
					data.burst_left = rng.randi_range(2, 4)
					data.burst_pause = rng.randf_range(0.35, 0.65)
				else:
					data.burst_left -= 1
					data.bot_ammo -= 1
					data.shot_clock = rng.randf_range(0.12, 0.2)
					_fire_bot(bot, enemy)
					_play_tone(shoot_sfx, rng.randf_range(105.0, 155.0), 0.045, 0.12)
					_spawn_bot_muzzle(bot)
		else:
			data.aim_target = null
			data.aim_wait = 0.3
		_animate_model(bot, Vector2(bot.velocity.x, bot.velocity.z).length(), false, delta)

func _fire_bot(bot: CharacterBody3D, target: CharacterBody3D) -> void:
	var muzzle := bot.global_position + Vector3(0, 1.35, 0) - bot.global_transform.basis.z * 0.72
	var aim_point := target.global_position + Vector3(0, rng.randf_range(1.15, 1.72), 0)
	var aim_direction := (aim_point - muzzle).normalized()
	var miss := rng.randf_range(0.0, 0.12)
	aim_direction = (aim_direction + bot.global_transform.basis.x * miss + bot.global_transform.basis.y * rng.randf_range(-miss, miss)).normalized()
	var query := PhysicsRayQueryParameters3D.create(muzzle, muzzle + aim_direction * 90.0)
	query.exclude = [bot.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	var endpoint: Vector3 = hit.position if not hit.is_empty() else muzzle + aim_direction * 90.0
	_spawn_tracer(muzzle, endpoint, Color("d8c69a"))
	if not hit.is_empty():
		if explosive_barrels.has(hit.collider):
			_damage_explosive_barrel(hit.collider as StaticBody3D)
		var victim := hit.collider as CharacterBody3D
		if victim == target and state.has(victim):
			_damage_unit(victim, rng.randf_range(8.0, 14.0), bot)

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
	return Vector2i(clampi(int(floor((position.x + ARENA_HALF) / GRID_STEP)), 0, GRID_SIZE - 1), clampi(int(floor((position.z + ARENA_HALF) / GRID_STEP)), 0, GRID_SIZE - 1))

func _world_for_cell(cell: Vector2i) -> Vector3:
	return Vector3(-ARENA_HALF + (cell.x + 0.5) * GRID_STEP, 0, -ARENA_HALF + (cell.y + 0.5) * GRID_STEP)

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
	if shooter != player:
		var toward_target := (target.global_position - shooter.global_position).normalized()
		var facing := -shooter.global_transform.basis.z.normalized()
		if facing.dot(toward_target) < 0.18:
			return false
	var from := shooter.global_position + Vector3(0, 1.45, 0)
	var to := target.global_position + Vector3(0, 1.35, 0)
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.exclude = [shooter.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return not hit.is_empty() and hit.collider == target

func _update_name_tags() -> void:
	if not camera:
		return
	for unit in bots:
		if not is_instance_valid(unit) or not state.has(unit):
			continue
		var data: Dictionary = state[unit]
		var tag := data.tag as Label3D
		var visible_by_distance: bool = not data.dead and camera.global_position.distance_to(unit.global_position) < 25.0
		if not visible_by_distance:
			tag.visible = false
			continue
		var target_point := unit.global_position + Vector3(0, 1.72, 0)
		var query := PhysicsRayQueryParameters3D.create(camera.global_position, target_point)
		query.exclude = [player.get_rid()]
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		tag.visible = hit.is_empty() or hit.collider == unit
		tag.text = "%s  |  %d HP" % [data.name, int(data.health)]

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

func _damage_unit(victim: CharacterBody3D, amount: float, attacker: CharacterBody3D, friendly_fire: bool = false) -> void:
	if not state.has(victim) or state[victim].dead or (not friendly_fire and state[victim].team == state[attacker].team):
		return
	var data: Dictionary = state[victim]
	data.health = maxf(0.0, data.health - amount)
	data.hit_by[attacker] = game_clock
	if victim == player:
		player_last_damage_time = game_clock
		hurt_flash_timer = 0.24
		hurt_flash.color.a = 0.25
	if data.health <= 0.0:
		_eliminate(victim, attacker)

func _damage_explosive_barrel(barrel: StaticBody3D) -> void:
	if not explosive_barrels.has(barrel):
		return
	explosive_barrels[barrel] -= 1
	if explosive_barrels[barrel] > 0:
		return
	var blast_position := barrel.global_position + Vector3(0, 0.4, 0)
	explosive_barrels.erase(barrel)
	barrel.queue_free()
	_spawn_death_burst(blast_position, "RED")
	var flash_light := OmniLight3D.new()
	flash_light.position = blast_position
	flash_light.light_color = Color("ff713c")
	flash_light.light_energy = 5.0
	flash_light.omni_range = 8.0
	add_child(flash_light)
	get_tree().create_timer(0.16).timeout.connect(flash_light.queue_free)
	_play_tone(death_sfx, 75.0, 0.32, 0.9)
	for unit in units:
		if not is_instance_valid(unit) or state[unit].dead:
			continue
		var distance := unit.global_position.distance_to(blast_position)
		if distance < 6.5:
			var damage := 95.0 * (1.0 - distance / 7.0)
			_damage_unit(unit, maxf(8.0, damage), player, true)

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
	var recoil_scale := 0.55 if aiming else 1.0
	recoil = minf(recoil + float(gun.recoil) * recoil_scale, 0.2)
	screen_shake = 0.035
	viewmodel.position.z = -0.48
	view_muzzle_light.visible = true
	view_muzzle_flash.visible = true
	get_tree().create_timer(0.045).timeout.connect(func():
		if is_instance_valid(view_muzzle_light): view_muzzle_light.visible = false
		if is_instance_valid(view_muzzle_flash): view_muzzle_flash.visible = false
	)
	_play_tone(shoot_sfx, rng.randf_range(95.0, 138.0), 0.07, 0.62)
	_spawn_casings()
	var origin := camera.global_position
	var camera_basis := camera.global_transform.basis
	var spread := 0.0035 if aiming else 0.018
	var direction := (-camera_basis.z + camera_basis.x * rng.randf_range(-spread, spread) + camera_basis.y * rng.randf_range(-spread, spread)).normalized()
	var query := PhysicsRayQueryParameters3D.create(origin, origin + direction * gun.range)
	query.exclude = [player.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	var tracer_end: Vector3 = hit.position if not hit.is_empty() else origin + direction * gun.range
	var muzzle := camera.global_position + camera_basis.x * 0.31 - camera_basis.y * 0.25 - camera_basis.z * 1.1
	if camera_mode == 1:
		muzzle = player.global_position + player.global_transform.basis.x * 0.43 + Vector3.UP * 1.3 - player.global_transform.basis.z * 0.82
	_spawn_tracer(muzzle, tracer_end, Color("d6cba2"))
	if not hit.is_empty():
		_spawn_impact(hit.position)
		if explosive_barrels.has(hit.collider):
			_damage_explosive_barrel(hit.collider as StaticBody3D)
		var target := hit.collider as CharacterBody3D
		if target != null and state.has(target) and state[target].team == "BLUE":
			hitmarker_timer = 0.16
			_play_tone(hit_sfx, 610.0, 0.065, 0.48)
			var headshot: bool = hit.position.y >= target.global_position.y + 1.48
			_damage_unit(target, gun.damage * (1.7 if headshot else 1.0), player)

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
	if weapon_ak and weapon_smg:
		weapon_ak.visible = selected_gun == 0
		weapon_smg.visible = selected_gun == 1
	if selected_gun < magazines.size() and magazines[selected_gun] == 0:
		_begin_reload()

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
	var weapon_name: String = str(GUNS[selected_gun]["name"]) if killer == player else "AK RIFLE"
	_add_feed("%s eliminated %s  •  %s" % [killer_data.name, dead_data.name, weapon_name])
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
	return Vector3(-39.0 if team == "RED" else 39.0, 0.0, z_offset)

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
	(data.model as Node3D).scale = Vector3.ONE
	(data.model as Node3D).position = Vector3.ZERO
	if unit == player:
		is_crouched = false
		_set_camera_mode(camera_mode)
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
	particles.direction = Vector3.UP
	particles.spread = 180.0
	particles.initial_velocity_min = 1.0
	particles.initial_velocity_max = 3.2
	particles.gravity = Vector3(0, -2.0, 0)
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

func _spawn_tracer(from_position: Vector3, to_position: Vector3, color: Color) -> void:
	var length := from_position.distance_to(to_position)
	if length <= 0.2:
		return
	var tracer := MeshInstance3D.new()
	var line := BoxMesh.new()
	line.size = Vector3(0.018, 0.018, length)
	tracer.mesh = line
	tracer.position = (from_position + to_position) * 0.5
	tracer.material_override = _make_material(Color(color.r, color.g, color.b, 0.75), true)
	add_child(tracer)
	tracer.look_at(to_position, Vector3.UP)
	get_tree().create_timer(0.07).timeout.connect(tracer.queue_free)

func _spawn_casings() -> void:
	var casings := CPUParticles3D.new()
	casings.position = camera.global_position + camera.global_transform.basis.x * 0.28 - camera.global_transform.basis.z * 0.35
	casings.amount = 3
	casings.lifetime = 0.55
	casings.one_shot = true
	casings.explosiveness = 1.0
	casings.direction = camera.global_transform.basis.x + Vector3.UP * 0.6
	casings.spread = 24.0
	casings.initial_velocity_min = 0.7
	casings.initial_velocity_max = 1.6
	casings.gravity = Vector3(0, -9.8, 0)
	var casing_mesh := SphereMesh.new()
	casing_mesh.radius = 0.025
	casing_mesh.height = 0.05
	casing_mesh.radial_segments = 5
	casing_mesh.rings = 3
	casings.mesh = casing_mesh
	casings.material_override = _make_material(Color("a68a50"), true)
	add_child(casings)
	casings.emitting = true
	get_tree().create_timer(0.65).timeout.connect(casings.queue_free)

func _spawn_death_burst(position: Vector3, team: String) -> void:
	var particles := CPUParticles3D.new()
	particles.position = position
	particles.amount = 26
	particles.lifetime = 0.55
	particles.one_shot = true
	particles.explosiveness = 1.0
	particles.direction = Vector3.UP
	particles.spread = 180.0
	particles.initial_velocity_min = 1.8
	particles.initial_velocity_max = 4.4
	particles.gravity = Vector3(0, -4.0, 0)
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

# MAP: 90x90 warehouse yard with industrial structures, containers, cover and grid detail.
func _build_map() -> void:
	var ground := _add_box("GridGround", Vector3(90, 1, 90), Vector3(0, -0.5, 0), Color.WHITE, true, false)
	var ground_material := _make_material(Color.WHITE)
	ground_material.albedo_texture = _make_grid_texture()
	ground_material.uv1_scale = Vector3(5, 5, 1)
	ground_material.roughness = 0.94
	ground.material_override = ground_material
	# High-contrast team markings make the two halves readable from the spawn lanes.
	_add_box("RedLaneStripe", Vector3(0.28, 0.035, 28), Vector3(-35.5, 0.035, 0), Color("e04d48"), false, false)
	_add_box("BlueLaneStripe", Vector3(0.28, 0.035, 28), Vector3(35.5, 0.035, 0), Color("4b91ed"), false, false)
	_add_box("CenterSafetyStripeA", Vector3(0.22, 0.035, 18), Vector3(-1.1, 0.035, 0), Color("d8aa45"), false, false)
	_add_box("CenterSafetyStripeB", Vector3(0.22, 0.035, 18), Vector3(1.1, 0.035, 0), Color("d8aa45"), false, false)
	_add_box("NorthBoundary", Vector3(90, 8, 1.2), Vector3(0, 4, -45), Color("53636b"))
	_add_box("SouthBoundary", Vector3(90, 8, 1.2), Vector3(0, 4, 45), Color("53636b"))
	_add_box("WestBoundary", Vector3(1.2, 8, 90), Vector3(-45, 4, 0), Color("53636b"))
	_add_box("EastBoundary", Vector3(1.2, 8, 90), Vector3(45, 4, 0), Color("53636b"))
	_add_box("RedBaseLine", Vector3(0.9, 0.04, 26), Vector3(-39, 0.03, 0), Color("c9413b"), false)
	_add_box("BlueBaseLine", Vector3(0.9, 0.04, 26), Vector3(39, 0.03, 0), Color("3477d2"), false)
	_add_box("CenterLine", Vector3(0.12, 0.04, 72), Vector3(0, 0.04, 0), Color("d3c77d"), false)
	var crate_specs := [
		[Vector3(5, 3, 5), Vector3(-20, 1.5, -19)], [Vector3(5, 3, 5), Vector3(-20, 1.5, 19)],
		[Vector3(5, 3, 5), Vector3(20, 1.5, -19)], [Vector3(5, 3, 5), Vector3(20, 1.5, 19)],
		[Vector3(7, 2.6, 3), Vector3(-8, 1.3, -15)], [Vector3(7, 2.6, 3), Vector3(8, 1.3, 15)],
		[Vector3(3, 3.2, 8), Vector3(-30, 1.6, 14)], [Vector3(3, 3.2, 8), Vector3(30, 1.6, 0)],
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
	_add_shipping_container("RedCargo", Vector3(-12, 1.5, -27), Color("6b302d"), false)
	_add_shipping_container("BlueCargo", Vector3(13, 1.5, 26), Color("263e59"), false)
	_add_shipping_container("GreenCargo", Vector3(1, 1.5, -30), Color("435348"), true)
	_add_shipping_container("StackedCargo", Vector3(1, 4.55, -30), Color("354851"), false)
	# Add bold, lit team boards above the team-side buildings as clear landmarks.
	_add_team_sign("RED DEPOT", Vector3(-23, 4.7, 5.45), Color("cf3f3b"))
	_add_team_sign("BLUE DEPOT", Vector3(23, 4.7, 5.45), Color("3478d2"))
	_create_explosive_barrel(Vector3(-7, 0.62, 24))
	_create_explosive_barrel(Vector3(7, 0.62, -24))
	_add_warehouse_detail(Vector3(-23, 0, 0))
	_add_warehouse_detail(Vector3(23, 0, 0))
	_build_clouds()

func _add_team_sign(text_value: String, position: Vector3, team_color: Color) -> void:
	var board := _add_box(text_value.replace(" ", "") + "Board", Vector3(6.6, 0.95, 0.2), position, Color("17232c"), false, false)
	board.material_override = _make_material(team_color.darkened(0.28))
	var sign_label := Label3D.new()
	sign_label.name = text_value.replace(" ", "") + "Label"
	sign_label.text = text_value
	sign_label.position = position + Vector3(0, -0.02, -0.13)
	sign_label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	sign_label.font_size = 44
	sign_label.pixel_size = 0.012
	sign_label.modulate = Color("fff4dc")
	sign_label.outline_size = 8
	add_child(sign_label)

func _make_grid_texture() -> ImageTexture:
	var image := Image.create(128, 128, false, Image.FORMAT_RGBA8)
	var broad_noise := FastNoiseLite.new()
	broad_noise.seed = rng.randi()
	broad_noise.frequency = 0.045
	broad_noise.fractal_octaves = 3
	var grain_noise := FastNoiseLite.new()
	grain_noise.seed = broad_noise.seed + 41
	grain_noise.frequency = 0.28
	for y in range(128):
		for x in range(128):
			var broad := broad_noise.get_noise_2d(x, y)
			var grain := grain_noise.get_noise_2d(x, y)
			var value := clampf(0.31 + broad * 0.075 + grain * 0.028, 0.16, 0.48)
			if x % 32 == 0 or y % 32 == 0:
				value += 0.065
			if (x * 19 + y * 37) % 991 < 2:
				value *= 0.62
			image.set_pixel(x, y, Color(value * 0.94, value, value * 0.98))
	return ImageTexture.create_from_image(image)

func _make_surface_noise_texture() -> ImageTexture:
	var image := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	var noise := FastNoiseLite.new()
	noise.seed = rng.randi()
	noise.frequency = 0.22
	noise.fractal_octaves = 2
	for y in range(64):
		for x in range(64):
			var value := clampf(0.84 + noise.get_noise_2d(x, y) * 0.14, 0.6, 1.0)
			image.set_pixel(x, y, Color(value, value, value))
	return ImageTexture.create_from_image(image)

func _add_shipping_container(label: String, center: Vector3, paint: Color, open_front: bool) -> void:
	var width := 10.5
	var height := 3.0
	var depth := 3.0
	var steel := Color("303a3e")
	if open_front:
		_add_box(label + "Floor", Vector3(width, 0.18, depth), center + Vector3(0, -height * 0.5, 0), steel)
		_add_box(label + "Roof", Vector3(width, 0.18, depth), center + Vector3(0, height * 0.5, 0), paint.darkened(0.28))
		_add_box(label + "LeftWall", Vector3(0.18, height, depth), center + Vector3(-width * 0.5, 0, 0), paint)
		_add_box(label + "RightWall", Vector3(0.18, height, depth), center + Vector3(width * 0.5, 0, 0), paint)
		_add_box(label + "BackWall", Vector3(width, height, 0.18), center + Vector3(0, 0, -depth * 0.5), paint)
	else:
		_add_box(label + "Body", Vector3(width, height, depth), center, paint)
	for rib_index in range(1, 14):
		var rib_x := -width * 0.5 + float(rib_index) * width / 14.0
		for side in [-1.0, 1.0]:
			_add_box(label + "Rib", Vector3(0.075, height + 0.05, 0.1), center + Vector3(rib_x, 0, side * (depth * 0.5 + 0.055)), steel, false)
	for rib_index in range(1, 8):
		var rib_z := -depth * 0.5 + float(rib_index) * depth / 8.0
		for side in [-1.0, 1.0]:
			_add_box(label + "SideRib", Vector3(0.1, height + 0.04, 0.075), center + Vector3(side * (width * 0.5 + 0.055), 0, rib_z), steel, false)
	for side in [-1.0, 1.0]:
		for end in [-1.0, 1.0]:
			_add_box(label + "CornerPost", Vector3(0.22, height + 0.12, 0.22), center + Vector3(side * (width * 0.5 - 0.1), 0, end * (depth * 0.5 - 0.1)), steel, false)
	if open_front:
		cover_spots.append(center + Vector3(0, 0, depth * 0.5 + 2.0))
	else:
		for hinge_y in [-0.85, 0.0, 0.85]:
			_add_box(label + "DoorHinge", Vector3(0.1, 0.25, 0.1), center + Vector3(width * 0.46, hinge_y, depth * 0.5 + 0.07), Color("9a8e79"), false)

func _add_warehouse_detail(center: Vector3) -> void:
	for x_offset in [-5.4, 5.4]:
		_add_box("WarehouseBeam", Vector3(0.24, 4.2, 0.32), center + Vector3(x_offset, 2.05, 0), Color("39464a"), false)
	for z_offset in [-3.6, 3.6]:
		_add_box("RoofTruss", Vector3(11.7, 0.18, 0.22), center + Vector3(0, 3.85, z_offset), Color("49575b"), false)
	var lamp := OmniLight3D.new()
	lamp.position = center + Vector3(0, 3.2, 0)
	lamp.light_color = Color("ffd6a0")
	lamp.light_energy = 0.55
	lamp.omni_range = 7.0
	add_child(lamp)
	for crate_z in [-2.5, 2.5]:
		_add_box("WarehouseCrate", Vector3(1.5, 1.2, 1.3), center + Vector3(-3.2, 0.6, crate_z), Color("5b4a37"))

func _create_explosive_barrel(position: Vector3) -> void:
	var barrel := StaticBody3D.new()
	barrel.name = "ExplosiveBarrel"
	barrel.position = position
	barrel.collision_layer = 1
	barrel.collision_mask = 1
	var collider := CollisionShape3D.new()
	var cylinder_shape := CylinderShape3D.new()
	cylinder_shape.radius = 0.48
	cylinder_shape.height = 1.24
	collider.shape = cylinder_shape
	barrel.add_child(collider)
	add_child(barrel)
	var mesh := MeshInstance3D.new()
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = 0.46
	cylinder.bottom_radius = 0.46
	cylinder.height = 1.2
	cylinder.radial_segments = 12
	mesh.mesh = cylinder
	mesh.material_override = _make_material(Color("71372f"))
	barrel.add_child(mesh)
	var stripe := MeshInstance3D.new()
	var stripe_mesh := CylinderMesh.new()
	stripe_mesh.top_radius = 0.47
	stripe_mesh.bottom_radius = 0.47
	stripe_mesh.height = 0.22
	stripe_mesh.radial_segments = 12
	stripe.mesh = stripe_mesh
	stripe.position.y = 0.22
	stripe.material_override = _make_material(Color("b6493c"))
	barrel.add_child(stripe)
	explosive_barrels[barrel] = 2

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
			cloud.add_to_group("graphics_clouds")
			add_child(cloud)

func _build_teams() -> void:
	player = _create_unit("RED", true, "Red Player", Vector3(-39, 0, 0))
	# Face out from the red spawn toward mid-map instead of into a nearby teammate.
	yaw_now = -PI * 0.5
	yaw_goal = yaw_now
	player.rotation.y = yaw_now
	for index in range(4):
		_create_unit("RED", false, "Red Bot %d" % (index + 1), Vector3(-34, 0, -10 + index * 6.5))
	for index in range(5):
		_create_unit("BLUE", false, "Blue Bot %d" % (index + 1), Vector3(34, 0, -13 + index * 6.5))

func _create_unit(team: String, human: bool, display_name: String, position: Vector3) -> CharacterBody3D:
	var unit := CharacterBody3D.new()
	unit.name = display_name.replace(" ", "")
	unit.position = position
	unit.rotation.y = -PI * 0.5 if team == "RED" else PI * 0.5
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
		"bot_ammo": 30, "bot_reload": 0.0,
	}
	units.append(unit)
	if human:
		model.root.visible = false
		model.tag.visible = false
	else:
		bots.append(unit)
	return unit

func _build_character(unit: CharacterBody3D, team: String, display_name: String) -> Dictionary:
	var team_color := Color("7f292b") if team == "RED" else Color("24496b")
	var id_color := Color("db4b45") if team == "RED" else Color("4c91d3")
	var skin_colors := [Color("d8a27b"), Color("9e684a"), Color("efc49a"), Color("bd8060")]
	var skin_index: int = abs(hash(display_name)) % skin_colors.size()
	var skin: Color = skin_colors[skin_index]
	var hair_colors := [Color("27211d"), Color("514033"), Color("27282a"), Color("59402e")]
	var hair: Color = hair_colors[skin_index]
	var root := Node3D.new()
	root.name = "LowPolyCharacter"
	root.scale = Vector3(0.96 + float(skin_index) * 0.025, 0.98 + float(skin_index % 3) * 0.02, 1.0)
	unit.add_child(root)
	_add_capsule_part(root, Vector3(0.21, 0.24, 0.2), Vector3(0, 1.53, 0), skin, "Neck")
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
		_add_capsule_part(arm, Vector3(0.2, 0.38, 0.23), Vector3(0, -0.49, -0.015), team_color.darkened(0.2), "Forearm")
		_add_sphere_part(arm, 0.13, Vector3(0, -0.43, -0.02), team_color.darkened(0.08), "ElbowPad")
		_add_capsule_part(arm, Vector3(0.25, 0.19, 0.27), Vector3(0, -0.68, -0.01), skin.darkened(0.12), "Glove")
		_add_capsule_part(arm, Vector3(0.29, 0.2, 0.31), Vector3(0, -0.02, 0), id_color, "ShoulderPatch")
		limbs["arm_left" if side < 0 else "arm_right"] = arm
		var leg := Node3D.new()
		leg.position = Vector3(float(side) * 0.18, 0.75, 0)
		root.add_child(leg)
		_add_capsule_part(leg, Vector3(0.28, 0.68, 0.32), Vector3(0, -0.32, 0), Color("303840"), "DarkPants")
		_add_model_box(leg, Vector3(0.3, 0.2, 0.4), Vector3(0, -0.66, -0.04), Color("171d21"), "Boot")
		limbs["leg_left" if side < 0 else "leg_right"] = leg
	var head := MeshInstance3D.new()
	var head_mesh := SphereMesh.new()
	head_mesh.radius = 0.23
	head_mesh.height = 0.45
	head_mesh.radial_segments = 8
	head_mesh.rings = 5
	head.mesh = head_mesh
	head.position = Vector3(0, 1.76, 0)
	head.material_override = _make_material(skin)
	root.add_child(head)
	for side in [-1.0, 1.0]:
		_add_sphere_part(root, 0.052, Vector3(side * 0.218, 1.75, -0.005), skin, "Ear")
		_add_sphere_part(root, 0.038, Vector3(side * 0.078, 1.79, -0.204), Color("eee8dd"), "EyeWhite")
		_add_sphere_part(root, 0.016, Vector3(side * 0.078, 1.79, -0.232), Color("202326"), "Pupil")
		_add_model_box(root, Vector3(0.09, 0.02, 0.02), Vector3(side * 0.078, 1.85, -0.21), hair.darkened(0.15), "Eyebrow")
	_add_sphere_part(root, 0.03, Vector3(0, 1.72, -0.235), skin.darkened(0.07), "Nose")
	_add_model_box(root, Vector3(0.09, 0.016, 0.018), Vector3(0, 1.655, -0.205), Color("58332d"), "Mouth")
	_add_sphere_part(root, 0.2, Vector3(0, 1.96, 0.03), hair, "HairCap")
	_add_sphere_part(root, 0.085, Vector3(-0.17, 1.82, 0.02), hair, "HairSideLeft")
	_add_sphere_part(root, 0.085, Vector3(0.17, 1.82, 0.02), hair, "HairSideRight")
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
	_add_model_box(root, Vector3(0.4, 0.09, 0.11), Vector3(0, 1.57, -0.22), Color("262e34"), "LowerFaceNeckGuard")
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
	tag.fixed_size = false
	tag.pixel_size = 0.006
	tag.font_size = 13
	tag.outline_size = 2
	tag.modulate = team_color.lightened(0.4)
	tag.no_depth_test = false
	tag.visibility_range_end = 25.0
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

func _add_sphere_part(parent: Node3D, radius: float, position: Vector3, color: Color, label: String) -> MeshInstance3D:
	var mesh_node := MeshInstance3D.new()
	mesh_node.name = label
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 2.0
	sphere.radial_segments = 8
	sphere.rings = 4
	mesh_node.mesh = sphere
	mesh_node.position = position
	mesh_node.material_override = _make_material(color)
	parent.add_child(mesh_node)
	return mesh_node

func _make_material(color: Color, unshaded: bool = false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.88
	if surface_noise_texture and not unshaded and color.a >= 1.0:
		material.albedo_texture = surface_noise_texture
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
	camera_pivot = Node3D.new()
	camera_pivot.name = "CameraPivot"
	camera_pivot.position = Vector3(0, 1.62, 0)
	player.add_child(camera_pivot)
	spring_arm = SpringArm3D.new()
	spring_arm.name = "ShoulderSpringArm"
	spring_arm.spring_length = 0.0
	spring_arm.margin = 0.18
	spring_arm.collision_mask = 1
	camera_pivot.add_child(spring_arm)
	camera.reparent(spring_arm, false)
	camera.position = Vector3.ZERO
	camera.rotation = Vector3.ZERO
	camera.current = true
	camera.near = 0.04
	_build_viewmodel()

func _build_viewmodel() -> void:
	viewmodel = Node3D.new()
	viewmodel.name = "FirstPersonRifle"
	viewmodel.position = Vector3(0.32, -0.28, -0.62)
	camera.add_child(viewmodel)
	weapon_ak = Node3D.new()
	weapon_ak.name = "AKRifleModel"
	viewmodel.add_child(weapon_ak)
	_add_view_box(Vector3(0.16, 0.17, 0.52), Vector3(0, 0, -0.25), Color("20272c"), "AKReceiver", weapon_ak)
	_add_view_box(Vector3(0.13, 0.13, 0.25), Vector3(0, 0, 0.12), Color("29231f"), "AKStock", weapon_ak)
	_add_view_box(Vector3(0.12, 0.28, 0.15), Vector3(0, -0.22, -0.14), Color("2b211c"), "AKMagazine", weapon_ak)
	_add_view_box(Vector3(0.1, 0.2, 0.12), Vector3(0, -0.16, 0.0), Color("252a2d"), "AKGrip", weapon_ak)
	_add_view_cylinder(weapon_ak, 0.036, 0.66, Vector3(0, 0.005, -0.76), Color("11171b"), "AKBarrel")
	_add_view_box(Vector3(0.09, 0.07, 0.08), Vector3(0, 0.12, -0.42), Color("11171b"), "AKRearSight", weapon_ak)
	_add_view_box(Vector3(0.06, 0.1, 0.08), Vector3(0, 0.12, -0.98), Color("171c20"), "AKFrontSight", weapon_ak)
	weapon_smg = Node3D.new()
	weapon_smg.name = "CompactSMGModel"
	viewmodel.add_child(weapon_smg)
	_add_view_box(Vector3(0.14, 0.16, 0.38), Vector3(0, 0, -0.22), Color("1d262b"), "SMGReceiver", weapon_smg)
	_add_view_box(Vector3(0.12, 0.12, 0.18), Vector3(0, 0.02, 0.12), Color("252b2e"), "SMGStock", weapon_smg)
	_add_view_box(Vector3(0.12, 0.24, 0.13), Vector3(0, -0.21, -0.1), Color("292f32"), "SMGMagazine", weapon_smg)
	_add_view_box(Vector3(0.1, 0.18, 0.12), Vector3(0, -0.14, 0.0), Color("171d20"), "SMGGrip", weapon_smg)
	_add_view_cylinder(weapon_smg, 0.034, 0.38, Vector3(0, 0.0, -0.59), Color("11171b"), "SMGBarrel")
	_add_view_box(Vector3(0.1, 0.08, 0.08), Vector3(0, 0.11, -0.3), Color("13191d"), "SMGSight", weapon_smg)
	_add_view_box(Vector3(0.24, 0.2, 0.3), Vector3(-0.22, 0.04, -0.04), Color("47372e"), "LeftGlove", weapon_ak)
	_add_view_box(Vector3(0.22, 0.18, 0.26), Vector3(0.2, -0.08, 0.16), Color("47372e"), "RightGlove", weapon_ak)
	_add_view_box(Vector3(0.24, 0.2, 0.3), Vector3(-0.22, 0.04, -0.04), Color("47372e"), "LeftGlove", weapon_smg)
	_add_view_box(Vector3(0.22, 0.18, 0.26), Vector3(0.2, -0.08, 0.16), Color("47372e"), "RightGlove", weapon_smg)
	weapon_smg.visible = false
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

func _add_view_box(size: Vector3, position: Vector3, color: Color, label: String, parent: Node3D = null) -> void:
	var mesh_node := MeshInstance3D.new()
	mesh_node.name = label
	var box := BoxMesh.new()
	box.size = size
	mesh_node.mesh = box
	mesh_node.position = position
	var material := _make_material(color)
	material.metallic = 0.62 if color.r < 0.22 and color.g < 0.25 and color.b < 0.28 else 0.0
	material.roughness = 0.48
	mesh_node.material_override = material
	(parent if parent != null else viewmodel).add_child(mesh_node)

func _add_view_cylinder(parent: Node3D, radius: float, length: float, position: Vector3, color: Color, label: String) -> void:
	var mesh_node := MeshInstance3D.new()
	mesh_node.name = label
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = radius
	cylinder.bottom_radius = radius
	cylinder.height = length
	cylinder.radial_segments = 8
	mesh_node.mesh = cylinder
	mesh_node.position = position
	mesh_node.rotation.x = -PI * 0.5
	var material := _make_material(color)
	material.metallic = 0.75
	material.roughness = 0.35
	mesh_node.material_override = material
	parent.add_child(mesh_node)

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
	crosshair = _hud_label(Vector2(34, 34), Vector2(623, 343), "+", 25, Color.WHITE)
	crosshair.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	crosshair.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var hints := _hud_label(Vector2(1020, 22), Vector2(130, 690), "WASD MOVE  •  SHIFT SPRINT  •  SPACE JUMP  •  C CROUCH  •  V VIEW  •  RMB AIM  •  1–2 WEAPONS  •  R RELOAD", 11, Color("c4d0d4"))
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
	# Keep the live arena visible behind the menu so pause does not look like a black screen.
	shade.color = Color(0.015, 0.025, 0.04, 0.62)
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
	card.offset_top = -250 if title_text == "PAUSED" else -210
	card.offset_bottom = 250 if title_text == "PAUSED" else 210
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
		controls.text = "WASD move  •  Shift sprint  •  Space jump  •  C crouch\nV changes camera  •  Right mouse aims  •  Hold left mouse to fire\nR reload  •  1 AK (30)  •  2 SMG (25)  •  Esc pause"
		controls.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		controls.add_theme_font_size_override("font_size", 13)
		controls.add_theme_color_override("font_color", Color("9aadb6"))
		stack.add_child(controls)
		_add_graphics_selector(stack)
		camera_choice_button = Button.new()
		camera_choice_button.text = "START VIEW: FIRST PERSON"
		camera_choice_button.custom_minimum_size = Vector2(250, 38)
		camera_choice_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		camera_choice_button.pressed.connect(_cycle_start_camera_mode)
		stack.add_child(camera_choice_button)
	var button := Button.new()
	button.text = button_text
	button.custom_minimum_size = Vector2(220, 50)
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	button.add_theme_font_size_override("font_size", 19)
	button.pressed.connect(callback)
	stack.add_child(button)
	if title_text == "PAUSED":
		_add_graphics_selector(stack)
		var restart_button := Button.new()
		restart_button.text = "RESTART MATCH"
		restart_button.custom_minimum_size = Vector2(220, 38)
		restart_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		restart_button.pressed.connect(_restart_match)
		stack.add_child(restart_button)
		var menu_button := Button.new()
		menu_button.text = "MAIN MENU"
		menu_button.custom_minimum_size = Vector2(220, 38)
		menu_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		menu_button.pressed.connect(_return_to_menu)
		stack.add_child(menu_button)
		var quit_button := Button.new()
		quit_button.text = "QUIT GAME"
		quit_button.custom_minimum_size = Vector2(220, 38)
		quit_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		quit_button.pressed.connect(get_tree().quit)
		stack.add_child(quit_button)
	hud_root.add_child(overlay)
	return overlay

func _add_graphics_selector(parent: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 12)
	var label := Label.new()
	label.text = "GRAPHICS"
	label.add_theme_color_override("font_color", Color("b8c8cf"))
	row.add_child(label)
	var choices := OptionButton.new()
	choices.add_item("Low")
	choices.add_item("Medium")
	choices.add_item("High")
	choices.select(graphics_preset)
	choices.item_selected.connect(_apply_graphics_preset)
	row.add_child(choices)
	parent.add_child(row)

func _apply_graphics_preset(index: int) -> void:
	graphics_preset = clampi(index, 0, 2)
	var sunlight := get_node_or_null("Sun") as DirectionalLight3D
	if sunlight:
		sunlight.shadow_enabled = graphics_preset > 0
		sunlight.directional_shadow_max_distance = [48.0, 80.0, 110.0][graphics_preset]
		sunlight.shadow_bias = 0.045 if graphics_preset == 0 else 0.035
	get_viewport().msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X][graphics_preset]
	for cloud in get_tree().get_nodes_in_group("graphics_clouds"):
		cloud.visible = graphics_preset > 0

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
		crosshair.add_theme_font_size_override("font_size", 25)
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
		crosshair.add_theme_font_size_override("font_size", 27)
		crosshair.add_theme_color_override("font_color", Color("ffd56a"))
	elif enemy:
		crosshair.text = "•"
		crosshair.add_theme_font_size_override("font_size", 24)
		crosshair.add_theme_color_override("font_color", Color("ff4d49"))
	elif aiming:
		crosshair.text = "·"
		crosshair.add_theme_font_size_override("font_size", 15)
		crosshair.add_theme_color_override("font_color", Color("d8e6df"))
	else:
		crosshair.text = "+"
		var speed := Vector2(player.velocity.x, player.velocity.z).length()
		var spread_px := clampf(speed * 1.4 + recoil * 70.0 + (7.0 if not player.is_on_floor() else 0.0) - (3.0 if is_crouched else 0.0), 0.0, 20.0)
		crosshair.add_theme_font_size_override("font_size", int(21.0 + spread_px))
		crosshair.add_theme_color_override("font_color", Color.WHITE)

func _start_match() -> void:
	start_menu.visible = false
	match_over = false
	paused = false
	match_live = true
	_set_camera_mode(start_camera_mode)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _cycle_start_camera_mode() -> void:
	start_camera_mode = 1 - start_camera_mode
	if camera_choice_button:
		camera_choice_button.text = "START VIEW: THIRD PERSON" if start_camera_mode == 1 else "START VIEW: FIRST PERSON"

func _set_camera_mode(mode: int) -> void:
	camera_mode = clampi(mode, 0, 1)
	if player and state.has(player):
		(state[player].model as Node3D).visible = camera_mode == 1 and not state[player].dead
	if viewmodel:
		viewmodel.visible = camera_mode == 0
	aiming = false

func _toggle_pause() -> void:
	if match_over:
		return
	paused = not paused
	firing = false
	aiming = false
	pause_menu.visible = paused
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if paused else Input.MOUSE_MODE_CAPTURED

func _resume_match() -> void:
	if not paused:
		return
	paused = false
	pause_menu.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _return_to_menu() -> void:
	paused = false
	match_live = false
	firing = false
	start_menu.visible = true
	pause_menu.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _end_game(winner: String) -> void:
	if match_over:
		return
	match_live = false
	match_over = true
	paused = false
	pause_menu.visible = false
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
	paused = false
	match_live = true
	firing = false
	start_menu.visible = false
	pause_menu.visible = false
	end_menu.visible = false
	_set_camera_mode(camera_mode)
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
	magazines = [30, 25]
	reserve_ammo = [120, 125]
	selected_gun = 0
	reloading = false

