class_name TDMUnit
extends CharacterBody3D

signal eliminated(unit: TDMUnit, killer: TDMUnit)

var team: String = "Red"
var human: bool = false
var display_name: String = "Bot"
var health: float = 100.0
var kills: int = 0
var deaths: int = 0
var assists: int = 0
var hit_by: Dictionary = {}
var capsule_collision: CollisionShape3D
var visual_root: Node3D
var torso_pivot: Node3D
var left_arm_pivot: Node3D
var right_arm_pivot: Node3D
var left_leg_pivot: Node3D
var right_leg_pivot: Node3D
var muzzle_marker: Marker3D

func configure(team_name: String, is_human: bool, label: String) -> void:
	team = team_name
	human = is_human
	display_name = label

func _ready() -> void:
	capsule_collision = CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.52
	capsule.height = 2.65
	capsule_collision.shape = capsule
	capsule_collision.position.y = 1.32
	add_child(capsule_collision)
	_build_character()

func _build_character() -> void:
	var team_color := Color("d6453e") if team == "Red" else Color("3478d4")
	var dark_team := team_color.darkened(0.24)
	var gear := Color("303942")
	var skin := Color("d9a77b")
	visual_root = Node3D.new()
	visual_root.name = "CharacterModel"
	add_child(visual_root)

	# Torso, armor plate, belt, and small pouches give the blocky avatar more depth.
	torso_pivot = Node3D.new()
	torso_pivot.position.y = 1.54
	visual_root.add_child(torso_pivot)
	_add_box(torso_pivot, "Jacket", Vector3(0.86, 1.05, 0.48), Vector3.ZERO, team_color)
	_add_box(torso_pivot, "ChestPlate", Vector3(0.62, 0.54, 0.12), Vector3(0, 0.1, -0.29), gear)
	_add_box(torso_pivot, "PlateStripe", Vector3(0.42, 0.055, 0.025), Vector3(0, 0.25, -0.36), team_color.lightened(0.35))
	_add_box(torso_pivot, "Belt", Vector3(0.9, 0.16, 0.51), Vector3(0, -0.43, 0), Color("20262b"))
	_add_box(torso_pivot, "LeftPouch", Vector3(0.17, 0.22, 0.15), Vector3(-0.25, -0.24, -0.29), dark_team)
	_add_box(torso_pivot, "RightPouch", Vector3(0.17, 0.22, 0.15), Vector3(0.25, -0.24, -0.29), dark_team)

	# Each limb has its own pivot, so a short gait animation can swing it cleanly.
	left_arm_pivot = _make_limb_pivot(Vector3(-0.58, 1.89, 0), "LeftArmPivot")
	visual_root.add_child(left_arm_pivot)
	_add_box(left_arm_pivot, "Sleeve", Vector3(0.29, 0.79, 0.34), Vector3(0, -0.34, 0), dark_team)
	_add_box(left_arm_pivot, "Glove", Vector3(0.3, 0.24, 0.35), Vector3(0, -0.76, -0.015), gear)
	_add_box(left_arm_pivot, "ShoulderPad", Vector3(0.39, 0.28, 0.4), Vector3(0, -0.03, 0), team_color)

	right_arm_pivot = _make_limb_pivot(Vector3(0.58, 1.89, 0), "RightArmPivot")
	visual_root.add_child(right_arm_pivot)
	_add_box(right_arm_pivot, "Sleeve", Vector3(0.29, 0.79, 0.34), Vector3(0, -0.34, 0), dark_team)
	_add_box(right_arm_pivot, "Glove", Vector3(0.3, 0.24, 0.35), Vector3(0, -0.76, -0.015), gear)
	_add_box(right_arm_pivot, "ShoulderPad", Vector3(0.39, 0.28, 0.4), Vector3(0, -0.03, 0), team_color)

	# Compact low-poly rifle is visible in the character's hands.
	_add_box(right_arm_pivot, "RifleReceiver", Vector3(0.2, 0.2, 0.78), Vector3(0.04, -0.55, -0.34), Color("171d22"))
	_add_box(right_arm_pivot, "RifleStock", Vector3(0.22, 0.18, 0.28), Vector3(0.04, -0.55, 0.16), Color("353d42"))
	_add_box(right_arm_pivot, "RifleSight", Vector3(0.09, 0.12, 0.12), Vector3(0.04, -0.39, -0.4), Color("0c1115"))
	muzzle_marker = Marker3D.new()
	muzzle_marker.name = "Muzzle"
	muzzle_marker.position = Vector3(0.04, -0.55, -0.78)
	right_arm_pivot.add_child(muzzle_marker)

	left_leg_pivot = _make_limb_pivot(Vector3(-0.23, 0.96, 0), "LeftLegPivot")
	visual_root.add_child(left_leg_pivot)
	_add_box(left_leg_pivot, "Pants", Vector3(0.34, 0.82, 0.39), Vector3(0, -0.35, 0), Color("303943"))
	_add_box(left_leg_pivot, "KneeGuard", Vector3(0.37, 0.24, 0.14), Vector3(0, -0.49, -0.22), gear)
	_add_box(left_leg_pivot, "Boot", Vector3(0.38, 0.22, 0.5), Vector3(0, -0.78, -0.06), Color("191f24"))

	right_leg_pivot = _make_limb_pivot(Vector3(0.23, 0.96, 0), "RightLegPivot")
	visual_root.add_child(right_leg_pivot)
	_add_box(right_leg_pivot, "Pants", Vector3(0.34, 0.82, 0.39), Vector3(0, -0.35, 0), Color("303943"))
	_add_box(right_leg_pivot, "KneeGuard", Vector3(0.37, 0.24, 0.14), Vector3(0, -0.49, -0.22), gear)
	_add_box(right_leg_pivot, "Boot", Vector3(0.38, 0.22, 0.5), Vector3(0, -0.78, -0.06), Color("191f24"))

	# Angular head, face mask, and helmet keep the simple silhouette readable at range.
	_add_box(visual_root, "Neck", Vector3(0.32, 0.18, 0.31), Vector3(0, 2.12, 0), skin)
	var head := MeshInstance3D.new()
	var head_mesh := SphereMesh.new()
	head_mesh.radius = 0.39
	head_mesh.height = 0.72
	head_mesh.radial_segments = 8
	head_mesh.rings = 5
	head.mesh = head_mesh
	head.position = Vector3(0, 2.48, 0)
	head.material_override = _material(skin)
	visual_root.add_child(head)
	_add_box(visual_root, "FaceMask", Vector3(0.48, 0.24, 0.38), Vector3(0, 2.36, -0.13), gear)
	_add_box(visual_root, "Helmet", Vector3(0.82, 0.25, 0.78), Vector3(0, 2.82, 0), Color("252e33"))
	_add_box(visual_root, "HelmetTeamMark", Vector3(0.32, 0.08, 0.05), Vector3(0, 2.85, -0.405), team_color)
	_add_box(visual_root, "Backpack", Vector3(0.56, 0.62, 0.24), Vector3(0, 1.59, 0.34), gear)

func animate_visual(clock: float, planar_speed: float, sprinting: bool) -> void:
	if not visual_root:
		return
	var moving := planar_speed > 0.25
	var pace := 9.5 if sprinting else 6.2
	var swing := sin(clock * pace) * (0.72 if sprinting else 0.48) if moving else 0.0
	left_leg_pivot.rotation.x = lerpf(left_leg_pivot.rotation.x, swing, 0.28)
	right_leg_pivot.rotation.x = lerpf(right_leg_pivot.rotation.x, -swing, 0.28)
	left_arm_pivot.rotation.x = lerpf(left_arm_pivot.rotation.x, -swing * 0.7, 0.24)
	if human:
		right_arm_pivot.rotation.x = lerpf(right_arm_pivot.rotation.x, -0.32, 0.24)
	else:
		right_arm_pivot.rotation.x = lerpf(right_arm_pivot.rotation.x, swing * 0.7, 0.24)
	var bob := absf(sin(clock * pace * 2.0)) * (0.045 if moving else 0.0)
	torso_pivot.position.y = lerpf(torso_pivot.position.y, 1.54 + bob, 0.25)
	torso_pivot.rotation.x = lerpf(torso_pivot.rotation.x, -0.08 if sprinting and moving else 0.0, 0.16)

func apply_damage(amount: float, attacker: TDMUnit) -> void:
	if health <= 0 or attacker.team == team:
		return
	hit_by[attacker] = 1
	health = maxf(0.0, health - amount)
	if health <= 0:
		eliminated.emit(self, attacker)

func set_alive(alive: bool) -> void:
	visible = alive
	capsule_collision.set_deferred("disabled", not alive)

func _make_limb_pivot(pos: Vector3, label: String) -> Node3D:
	var pivot := Node3D.new()
	pivot.name = label
	pivot.position = pos
	return pivot

func _add_box(parent: Node3D, label: String, size: Vector3, offset: Vector3, color: Color) -> MeshInstance3D:
	var mesh_node := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh_node.mesh = box
	mesh_node.position = offset
	mesh_node.name = label
	mesh_node.material_override = _material(color)
	parent.add_child(mesh_node)
	return mesh_node

func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.82
	return material
