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

func configure(team_name: String, is_human: bool, label: String) -> void:
	team = team_name
	human = is_human
	display_name = label

func _ready() -> void:
	capsule_collision = CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.55
	capsule.height = 2.6
	capsule_collision.shape = capsule
	capsule_collision.position.y = 1.3
	add_child(capsule_collision)
	var suit := Color(0.76, 0.16, 0.13) if team == "Red" else Color(0.12, 0.32, 0.78)
	_add_block("Torso", Vector3(0.95, 1.15, 0.52), Vector3(0, 1.55, 0), suit)
	_add_block("Head", Vector3(0.78, 0.78, 0.78), Vector3(0, 2.52, 0), Color(0.91, 0.72, 0.55))
	_add_block("Helmet", Vector3(0.86, 0.28, 0.86), Vector3(0, 2.91, 0), Color(0.16, 0.2, 0.21))
	_add_block("LeftArm", Vector3(0.3, 0.92, 0.36), Vector3(-0.68, 1.52, 0), suit.darkened(0.12))
	_add_block("RightArm", Vector3(0.3, 0.92, 0.36), Vector3(0.68, 1.52, 0), suit.darkened(0.12))
	_add_block("LeftLeg", Vector3(0.36, 0.9, 0.42), Vector3(-0.25, 0.51, 0), Color(0.18, 0.2, 0.22))
	_add_block("RightLeg", Vector3(0.36, 0.9, 0.42), Vector3(0.25, 0.51, 0), Color(0.18, 0.2, 0.22))

func _add_block(label: String, size: Vector3, offset: Vector3, color: Color) -> void:
	var mesh_node := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh_node.mesh = mesh
	mesh_node.position = offset
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.78
	mesh_node.material_override = material
	mesh_node.name = label
	add_child(mesh_node)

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

