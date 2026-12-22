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
var camera: Camera3D
var units: Array[TDMUnit] = []
var bots: Array[TDMUnit] = []
var red_score := 0
var blue_score := 0
var time_left := ROUND_LENGTH
var round_live := true
var yaw := 0.0
var pitch := -0.12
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
var hud_score: Label
var hud_status: Label
var hud_ammo: Label
var hud_health: Label
var hud_feed: Label
var hud_board: Label
var feed_text := ""
var feed_time := 0.0
var random := RandomNumberGenerator.new()

func _ready() -> void:
	random.randomize()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_build_world()
	_build_hud()
	_spawn_teams()
	_update_hud()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and player:
		yaw -= event.relative.x * 0.0025
		pitch = clampf(pitch - event.relative.y * 0.0022, -0.7, 0.48)
		player.rotation.y = yaw
		camera.rotation.x = pitch
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		firing = event.pressed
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
	elif event is InputEventKey and not event.pressed and event.keycode == KEY_TAB:
		hud_board.visible = false

func _physics_process(delta: float) -> void:
	if not round_live:
		return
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
	if player and is_instance_valid(player) and player.health > 0:
		var camera_offset := Vector3(0.0, 2.9, 6.2).rotated(Vector3.UP, yaw)
		camera.global_position = player.global_position + camera_offset
		camera.look_at(player.global_position + Vector3(0, 1.7, 0), Vector3.UP)
		camera.rotate_object_local(Vector3.RIGHT, pitch)

func _build_world() -> void:
	var world_environment := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.055, 0.075, 0.09)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.52, 0.57, 0.63)
	environment.ambient_light_energy = 0.7
	world_environment.environment = environment
	add_child(world_environment)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52, -32, 0)
	sun.light_energy = 1.4
	sun.shadow_enabled = true
	add_child(sun)
	_add_box("ArenaFloor", Vector3(110, 1, 76), Vector3(0, -0.5, 0), Color(0.23, 0.27, 0.28), true)
	var wall := Color(0.15, 0.19, 0.21)
	_add_box("BackWall", Vector3(110, 10, 2), Vector3(0, 5, -38), wall, true)
	_add_box("FrontWall", Vector3(110, 10, 2), Vector3(0, 5, 38), wall, true)
	_add_box("LeftWall", Vector3(2, 10, 76), Vector3(-55, 5, 0), wall, true)
	_add_box("RightWall", Vector3(2, 10, 76), Vector3(55, 5, 0), wall, true)
	var covers := [
		[Vector3(13, 5, 2), Vector3(-25, 2.5, -14)], [Vector3(13, 5, 2), Vector3(25, 2.5, 14)],
		[Vector3(2, 5, 13), Vector3(-10, 2.5, 0)], [Vector3(2, 5, 13), Vector3(10, 2.5, 0)],
		[Vector3(9, 2.2, 5), Vector3(-40, 1.1, 14)], [Vector3(9, 2.2, 5), Vector3(40, 1.1, -14)],
		[Vector3(11, 3.4, 2), Vector3(0, 1.7, -27)], [Vector3(11, 3.4, 2), Vector3(0, 1.7, 27)],
		[Vector3(5, 4.4, 5), Vector3(-37, 2.2, -24)], [Vector3(5, 4.4, 5), Vector3(37, 2.2, 24)],
	]
	for i in range(covers.size()):
		var spec: Array = covers[i]
		_add_box("Container" if i % 3 == 0 else "Cover", spec[0], spec[1], Color(0.45, 0.29, 0.16) if i % 3 == 0 else Color(0.31, 0.36, 0.37), true)
	camera = Camera3D.new()
	camera.current = true
	add_child(camera)

func _add_box(label: String, size: Vector3, pos: Vector3, color: Color, collider: bool) -> void:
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

func _spawn_teams() -> void:
	player = _create_unit("Red", true, "You", Vector3(-45, 0, 0))
	for i in range(4):
		var angle := TAU * float(i) / 4.0
		_create_unit("Red", false, "Red Ally %d" % (i + 1), Vector3(-42 + cos(angle) * 5.0, 0, sin(angle) * 14.0))
	for i in range(5):
		var z := -24.0 + float(i) * 12.0
		_create_unit("Blue", false, "Blue Bot %d" % (i + 1), Vector3(43, 0, z))

func _create_unit(team: String, human: bool, label: String, pos: Vector3) -> TDMUnit:
	var unit = UnitScene.new()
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
	var speed := 8.0 if Input.is_key_pressed(KEY_SHIFT) else 5.4
	var move_dir := right * input_dir.x + forward * -input_dir.y
	player.velocity.x = move_dir.x * speed
	player.velocity.z = move_dir.z * speed
	if not player.is_on_floor(): player.velocity.y -= 22.0 * delta
	elif Input.is_key_pressed(KEY_SPACE): player.velocity.y = 8.0
	player.move_and_slide()

func _fire_weapon() -> void:
	var gun: Dictionary = WEAPONS[current_weapon]
	if ammo[current_weapon] <= 0:
		_start_reload()
		return
	ammo[current_weapon] -= 1
	fire_cooldown = gun.rate
	var origin := camera.global_position
	var direction := -camera.global_transform.basis.z
	var query := PhysicsRayQueryParameters3D.create(origin, origin + direction * gun.range)
	query.exclude = [player.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		var target = hit.collider
		if target in units:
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
	var active_bots := bots.duplicate()
	for bot in active_bots:
		if not is_instance_valid(bot): continue
		if bot.health <= 0: continue
		var target: TDMUnit = _nearest_enemy(bot)
		if target == null: continue
		var difference: Vector3 = target.global_position - bot.global_position
		var distance := difference.length()
		if distance > 11.0:
			var direction := Vector3(difference.x, 0, difference.z).normalized()
			bot.velocity.x = direction.x * 3.2
			bot.velocity.z = direction.z * 3.2
			if not bot.is_on_floor(): bot.velocity.y -= 22.0 * delta
			bot.move_and_slide()
		var remaining: float = bot_fire_times.get(bot, 1.0) - delta
		if remaining <= 0:
			bot_fire_times[bot] = random.randf_range(0.8, 1.5)
			if distance < 42.0 and random.randf() < 0.63:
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
				bot_respawn_times.erase(bot)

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
	hud_status.text = winner + (" TEAM WINS!" if winner != "Draw" else " — DRAW") + "    Press Enter to restart"

func _restart_round() -> void:
	red_score = 0
	blue_score = 0
	time_left = ROUND_LENGTH
	round_live = true
	for unit in units:
		if is_instance_valid(unit):
			unit.health = 100.0
			unit.kills = 0
			unit.deaths = 0
			unit.assists = 0
			unit.hit_by.clear()
			unit.set_alive(true)
			unit.position = Vector3(-45 if unit.team == "Red" else 43, 0, random.randf_range(-20, 20))
	player_respawn_left = -1.0
	bot_respawn_times.clear()

func _build_hud() -> void:
	var canvas := CanvasLayer.new()
	add_child(canvas)
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	canvas.add_child(root)
	hud_score = _label(root, Vector2(430, 42), Vector2(425, 15), "RED  0       10:00       0  BLUE", 21, Color.WHITE)
	hud_status = _label(root, Vector2(520, 34), Vector2(380, 62), "5v5 TEAM DEATHMATCH  •  FIRST TO 40", 16, Color(0.84, 0.9, 0.94))
	hud_ammo = _label(root, Vector2(270, 65), Vector2(990, 625), "AR-4\n30 / 120  •  R reload", 19, Color.WHITE)
	hud_health = _label(root, Vector2(250, 36), Vector2(25, 650), "HEALTH  100", 18, Color.WHITE)
	hud_feed = _label(root, Vector2(460, 42), Vector2(410, 108), "", 16, Color(1.0, 0.75, 0.55))
	hud_board = _label(root, Vector2(480, 340), Vector2(400, 190), "", 16, Color.WHITE)
	hud_board.visible = false
	var crosshair := _label(root, Vector2(24, 24), Vector2(628, 345), "+", 22, Color.WHITE)
	crosshair.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	crosshair.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var hint := _label(root, Vector2(620, 28), Vector2(330, 682), "WASD move   Shift sprint   Space jump   1-3 weapons   R reload   Tab scoreboard   Esc mouse", 13, Color(0.72, 0.79, 0.83))
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

func _label(parent: Control, size: Vector2, position: Vector2, text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.position = position
	label.size = size
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	label.add_theme_constant_override("shadow_offset_x", 2)
	label.add_theme_constant_override("shadow_offset_y", 2)
	parent.add_child(label)
	return label

func _update_hud() -> void:
	if not hud_score: return
	hud_score.text = "RED  %d       %02d:%02d       %d  BLUE" % [red_score, int(time_left) / 60, int(time_left) % 60, blue_score]
	if round_live:
		hud_status.text = "5v5 TEAM DEATHMATCH  •  FIRST TO 40"
	if player and player.health > 0:
		hud_health.text = "HEALTH  %d" % int(player.health)
	else:
		hud_health.text = "RESPAWNING…"
	var gun: Dictionary = WEAPONS[current_weapon]
	hud_ammo.text = "%s%s\n%d / %d  •  R reload" % [gun.name, "  •  RELOADING" if reloading else "", ammo[current_weapon], reserves[current_weapon]]
	hud_feed.text = feed_text
	var rows := ["PLAYER                     K    TEAM"]
	for unit in units:
		if is_instance_valid(unit):
			rows.append("%-20s %2d    %2d    %2d   %s" % [unit.display_name, unit.kills, unit.deaths, unit.assists, unit.team])
	rows[0] = "PLAYER                   K    D    A   TEAM"
	hud_board.text = "\n".join(rows)
