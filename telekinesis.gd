class_name Telekinesis
extends Node
## Pulls the enemy closest to the crosshair to the front of the player.
## The enemy is carried in the player's frame of motion, so the player
## never has to stop moving for the pull to land in front of them.


# ----------------------------- #
# SETTINGS
# ----------------------------- #

@export_group("Pull")

@export_range(0.0, 1000.0, 10.0) var pull_range: float = 400.0

## Distance between the player and enemy when the pull finishes.
@export_range(20.0, 300.0, 5.0) var pull_distance: float = 100.0

## Maximum speed of the enemy RELATIVE to the player.
## The player's own velocity is added on top of this.
@export_range(50.0, 2000.0, 10.0) var pull_speed: float = 850.0

## How strongly enemies slow down near the destination.
@export_range(100.0, 5000.0, 50.0) var pull_deceleration: float = 1800.0


@export_group("Stun")

## How long the enemy stays stunned after being pulled.
@export_range(0.1, 5.0, 0.1) var stun_duration: float = 0.7


@export_group("Cooldown")

@export_range(0.0, 10.0, 0.1) var pull_cooldown: float = 1.5


# ----------------------------- #
# REFERENCES
# ----------------------------- #

@onready var player: Player = owner as Player

var _cooldown_left: float = 0.0


# ----------------------------- #
# PHYSICS
# ----------------------------- #

func _physics_process(delta: float) -> void:
	_cooldown_left = maxf(_cooldown_left - delta, 0.0)

	if _cooldown_left > 0.0:
		return

	if Input.is_action_just_pressed("telekinesis"):
		_try_pull()


# ----------------------------- #
# PULL
# ----------------------------- #

func _try_pull() -> void:
	var mouse_position: Vector2 = player.get_global_mouse_position()

	# Initial aim direction. The enemy keeps following the live aim
	# direction while it is being pulled.
	var direction: Vector2 = (mouse_position - player.global_position).normalized()

	if direction.is_zero_approx():
		direction = Vector2.RIGHT

	# Try enemies from closest-to-crosshair outward. If the best one can't
	# be pulled (e.g. a wall is in the way), fall back to the next one.
	for enemy in _get_candidates(mouse_position):
		if enemy.start_pull(player, direction, pull_distance, pull_speed, pull_deceleration, stun_duration):
			_cooldown_left = pull_cooldown
			return


# ----------------------------- #
# TARGET SELECTION
# ----------------------------- #

## Returns pullable enemies in range, sorted by distance to the crosshair.
func _get_candidates(mouse_position: Vector2) -> Array[Enemy]:
	var candidates: Array[Enemy] = []

	for node in get_tree().get_nodes_in_group("Enemy"):
		var enemy: Enemy = node as Enemy

		if enemy == null or not is_instance_valid(enemy):
			continue

		if not enemy.can_be_pulled():
			continue

		# Maximum ability range is measured from the player.
		if player.global_position.distance_to(enemy.global_position) > pull_range:
			continue

		candidates.append(enemy)

	# Closest to the crosshair first.
	candidates.sort_custom(
		func(a: Enemy, b: Enemy) -> bool:
			return a.global_position.distance_squared_to(mouse_position) \
				< b.global_position.distance_squared_to(mouse_position)
	)

	return candidates
