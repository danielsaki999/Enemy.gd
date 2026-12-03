class_name Enemy
extends CharacterBody2D
## Shared enemy behavior: states, detection, vision tracking,
## hybrid pathfinding, and death.
## Specific enemy types can override behavior functions in subclasses.


# ----------------------------- #
# ENUMS
# ----------------------------- #

enum State {
	IDLE,
	PATROL,
	ALERT,
	CHASE,
	FLEE,
	SEARCH,
	SHOOT,
	PULLED,
	STUNNED,
	DEAD
}

enum BehaviorType {
	CHASER,
	COWARD,
	TURRET
}


# ----------------------------- #
# MOVEMENT
# ----------------------------- #

@export_group("Movement")

@export_range(0.0, 1000.0, 0.1) var speed: float = 180.0
@export_range(0.0, 1000.0, 0.1) var acceleration: float = 900.0
@export_range(0.0, 1000.0, 0.1) var friction: float = 1200.0
@export_range(0.0, 1000.0, 0.1) var rotation_turn_speed: float = 12.0


# ----------------------------- #
# DETECTION
# ----------------------------- #

@export_group("Detection")

@export var detection_enabled: bool = true

@onready var DetectionArea: Area2D = %"DetectionArea (Area2D)"
@onready var VisionRay: RayCast2D = %"VisionRay (RayCast2D)"

var player: Node2D = null

var last_seen_global_position: Vector2 = Vector2.ZERO
var has_last_seen_position: bool = false


# ----------------------------- #
# STATE
# ----------------------------- #

signal state_changed(old_state: State, new_state: State)

var old_state: State
var current_state: State = State.IDLE

@export_category("AI / Behavior")

@export_group("Behavior Type")
@export var behavior_type: BehaviorType


# ----------------------------- #
# PATROL
# ----------------------------- #

@export_group("Patrol")

@export var patrol_path: Path2D
@export var patrol_speed: float = 50.0


# ----------------------------- #
# CHASE / NAVIGATION
# ----------------------------- #

@export_group("Chase")

@onready var navAgent: NavigationAgent2D = %NavigationAgent2D if behavior_type == BehaviorType.CHASER or behavior_type == BehaviorType.COWARD else null

## How frequently direct chase progress is checked.
@export_range(0.05, 2.0, 0.05) var chase_check_interval: float = 0.35

## Minimum distance the enemy must close during a progress check.
@export_range(0.0, 100.0, 0.1) var minimum_chase_progress: float = 3.0

## How long the enemy must fail to make progress before using navigation.
@export_range(0.1, 5.0, 0.1) var stuck_duration: float = 0.8

## Distance from the search destination at which searching ends.
@export_range(1.0, 100.0, 1.0) var search_arrival_distance: float = 12.0

var using_navigation: bool = false

var chase_check_timer: float = 0.0
var chase_stuck_timer: float = 0.0
var chase_distance_at_check: float = 0.0


# ----------------------------- #
# TELEKINESIS
# ----------------------------- #

@export_group("Telekinesis")

## Distance at which the pull is considered complete.
@export_range(1.0, 30.0, 1.0) var pull_arrival_distance: float = 8.0

## Maximum time allowed for a pull.
@export_range(0.1, 5.0, 0.1) var pull_max_duration: float = 1.5

## How quickly the pull destination swings toward where the player is aiming.
@export_range(1.0, 40.0, 0.5) var pull_aim_turn_speed: float = 14.0

## Aiming closer to the player than this (in pixels) keeps the last direction.
@export_range(1.0, 50.0, 1.0) var pull_aim_deadzone: float = 8.0

var pull_owner: Node2D = null
var pull_direction: Vector2 = Vector2.RIGHT
var pull_target_position: Vector2 = Vector2.ZERO

var pull_distance: float = 100.0
var pull_speed: float = 850.0
var pull_deceleration: float = 1800.0
var pull_stun_duration: float = 0.7

var pull_elapsed: float = 0.0
var pull_return_state: State = State.IDLE

var stun_timer: float = 0.0


# ----------------------------- #
# INITIALIZATION
# ----------------------------- #

func _ready() -> void:
	pass


# ----------------------------- #
# PHYSICS
# ----------------------------- #

func _physics_process(delta: float) -> void:
	if current_state == State.DEAD:
		return

	update_detection()
	_process_state(delta)

	if current_state == State.DEAD:
		return

	move_and_slide()


# ----------------------------- #
# STATE PROCESSING
# ----------------------------- #

func _process_state(delta: float) -> void:
	match current_state:
		State.IDLE:
			idle(delta)

		State.PATROL:
			patrol(delta)

		State.ALERT:
			alert(delta)

		State.CHASE:
			chase(delta)

		State.FLEE:
			flee(delta)

		State.SEARCH:
			search(delta)

		State.SHOOT:
			shoot(delta)

		State.PULLED:
			pulled(delta)

		State.STUNNED:
			stunned(delta)

		State.DEAD:
			pass


# ----------------------------- #
# STATE TRANSITION
# ----------------------------- #

func change_state(new_state: State) -> void:
	if current_state == State.DEAD:
		return

	if current_state == new_state:
		return

	old_state = current_state
	current_state = new_state

	# Reset chase calculations when entering chase.
	if new_state == State.CHASE:
		using_navigation = false
		chase_check_timer = 0.0
		chase_stuck_timer = 0.0

		if is_instance_valid(player):
			chase_distance_at_check = global_position.distance_to(player.global_position)

	state_changed.emit(old_state, new_state)


# ----------------------------- #
# MOVEMENT HELPERS
# ----------------------------- #

func accelerate_toward(direction: Vector2, speed_scale: float, delta: float) -> void:
	var target_velocity: Vector2 = direction.normalized() * speed * speed_scale

	velocity = velocity.move_toward(target_velocity, delta * acceleration)


func decelerate(delta: float) -> void:
	velocity = velocity.move_toward(Vector2.ZERO, delta * friction)


func rotate_to(direction: Vector2, delta: float) -> void:
	if direction.is_zero_approx():
		return

	rotation = lerp_angle(rotation, direction.angle() - PI / 2, clampf(delta * rotation_turn_speed, 0.0, 1.0))


func get_direction_to_target(target_position: Vector2) -> Vector2:
	return global_position.direction_to(target_position)


# ----------------------------- #
# DETECTION
# ----------------------------- #

func update_detection() -> void:
	if !detection_enabled:
		player = null
		return

	var detected_player: Node2D = null

	# First, look for a player inside the detection area.
	for body in DetectionArea.get_overlapping_bodies():
		if body is Node2D and body.is_in_group("Player"):
			if can_see_player(body):
				detected_player = body
				break

	# Player is visible inside the detection area.
	if is_instance_valid(detected_player):
		player = detected_player
		update_last_seen_position(player)
		react_to_player()
		return

	# Player might have left the detection area.
	# Keep the reference and check the vision ray anyway.
	if is_instance_valid(player):
		if can_see_player(player):
			# The ray still sees the player, even outside detection range.
			update_last_seen_position(player)
			react_to_player()
		else:
			# The ray hit an obstacle or no longer sees the player.
			lose_sight_of_player()

	else:
		player = null


func can_see_player(body: Node2D) -> bool:
	if !is_instance_valid(body):
		return false

	if !body.is_in_group("Player") or !detection_enabled:
		return false

	# Aim the ray directly at the player's current global position.
	VisionRay.target_position = VisionRay.to_local(body.global_position)

	# Immediately update the ray instead of waiting for another physics frame.
	VisionRay.force_raycast_update()

	if !VisionRay.is_colliding():
		return false

	var collider: Object = VisionRay.get_collider()

	# Check whether the ray hit the player or one of its children.
	return collider == body or (collider is Node and body.is_ancestor_of(collider))


func update_last_seen_position(body: Node2D) -> void:
	last_seen_global_position = body.global_position
	has_last_seen_position = true


func lose_sight_of_player() -> void:
	if current_state in [State.CHASE, State.FLEE, State.SHOOT]:
		change_state(State.SEARCH)


func _on_detection_area_body_exited(body: Node2D) -> void:
	# IMPORTANT:
	# Do not clear the player reference here.
	# The vision ray must continue tracking the player outside the area.

	if body == player:
		pass


# ----------------------------- #
# PLAYER REACTION
# ----------------------------- #

func react_to_player() -> void:
	if current_state in [State.PULLED, State.STUNNED, State.DEAD]:
		return

	match behavior_type:
		BehaviorType.CHASER:
			change_state(State.CHASE)

		BehaviorType.COWARD:
			change_state(State.FLEE)

		BehaviorType.TURRET:
			change_state(State.SHOOT)


# ----------------------------- #
# BEHAVIOR FUNCTIONS
# ----------------------------- #

func idle(delta: float) -> void:
	decelerate(delta)


func patrol(delta: float) -> void:
	pass


func alert(delta: float) -> void:
	pass


# ----------------------------- #
# CHASE
# ----------------------------- #

func chase(delta: float) -> void:
	if !is_instance_valid(player):
		change_state(State.SEARCH)
		return

	# Always check visibility before pursuing.
	if !can_see_player(player):
		lose_sight_of_player()
		return

	# Keep the last visible position updated.
	update_last_seen_position(player)

	var direction: Vector2 = get_direction_to_target(player.global_position)

	rotate_to(direction, delta)

	# MAIN PATHFINDING:
	# Move directly toward the player.
	if !using_navigation:
		accelerate_toward(direction, 1.0, delta)

		check_chase_progress(delta)
		return

	# BACKUP PATHFINDING:
	# Use Godot's NavigationAgent2D after getting stuck.
	navigation_chase(delta)


func check_chase_progress(delta: float) -> void:
	if !navAgent:
		return

	chase_check_timer += delta

	if chase_check_timer < chase_check_interval:
		return

	var current_distance: float = global_position.distance_to(player.global_position)

	var progress: float = chase_distance_at_check - current_distance

	if progress < minimum_chase_progress:
		chase_stuck_timer += chase_check_timer
	else:
		chase_stuck_timer = 0.0

	chase_distance_at_check = current_distance
	chase_check_timer = 0.0

	# Enemy has been stuck for long enough.
	if chase_stuck_timer >= stuck_duration:
		using_navigation = true
		chase_stuck_timer = 0.0

		navAgent.target_position = player.global_position


func navigation_chase(delta: float) -> void:
	if !is_instance_valid(player):
		change_state(State.SEARCH)
		return

	if !navAgent:
		return

	# Update the navigation destination.
	navAgent.target_position = player.global_position

	if navAgent.is_navigation_finished():
		decelerate(delta)
		return

	var next_position: Vector2 = navAgent.get_next_path_position()

	var direction: Vector2 = global_position.direction_to(next_position)

	accelerate_toward(direction, 1.0, delta)
	rotate_to(direction, delta)


# ----------------------------- #
# FLEE
# ----------------------------- #

func flee(delta: float) -> void:
	if !is_instance_valid(player):
		change_state(State.SEARCH)
		return

	if !can_see_player(player):
		lose_sight_of_player()
		return

	update_last_seen_position(player)

	var direction: Vector2 = -get_direction_to_target(player.global_position)

	navigation_flee(delta)
	rotate_to(direction, delta)


func navigation_flee(delta: float) -> void:
	if !is_instance_valid(player):
		change_state(State.SEARCH)
		return

	if !navAgent:
		return

	# Update the navigation destination.
	navAgent.target_position = -player.global_position

	if navAgent.is_navigation_finished():
		decelerate(delta)
		return

	var next_position: Vector2 = navAgent.get_next_path_position()

	var direction: Vector2 = global_position.direction_to(next_position)

	accelerate_toward(direction, 1.0, delta)
	rotate_to(direction, delta)


# ----------------------------- #
# SEARCH
# ----------------------------- #

func search(delta: float) -> void:
	if !has_last_seen_position:
		decelerate(delta)
		player = null
		change_state(State.IDLE)
		return

	if !navAgent:
		return

	# Use Godot navigation to reach the last known position.
	navAgent.target_position = last_seen_global_position

	var distance_to_last_seen: float = global_position.distance_to(last_seen_global_position)

	# Reached the last known position.
	if (distance_to_last_seen <= search_arrival_distance or navAgent.is_navigation_finished()):
		decelerate(delta)

		has_last_seen_position = false
		player = null

		change_state(State.IDLE)
		return

	var next_position: Vector2 = navAgent.get_next_path_position()

	var direction: Vector2 = global_position.direction_to(next_position)

	accelerate_toward(direction, 1.0, delta)
	rotate_to(direction, delta)


# ----------------------------- #
# SHOOT
# ----------------------------- #

func shoot(delta: float) -> void:
	decelerate(delta)

	if !is_instance_valid(player):
		change_state(State.SEARCH)
		return

	if !can_see_player(player):
		lose_sight_of_player()
		return

	update_last_seen_position(player)

	var direction: Vector2 = get_direction_to_target(player.global_position)

	rotate_to(direction, delta)

	# Implement actual shooting in a turret subclass.


# ----------------------------- #
# SPECIAL STATES
# ----------------------------- #

func knife(delta: float) -> void:
	pass


## The pull is solved in the puller's frame of reference:
## the destination is a point in front of the puller (following their live aim),
## and the enemy's velocity is the puller's velocity plus an approach velocity.
## Because of that, the puller can keep running at any speed and the enemy
## still lands in front of them instead of trailing behind.
func pulled(delta: float) -> void:
	pull_elapsed += delta

	var owner_velocity: Vector2 = Vector2.ZERO

	if is_instance_valid(pull_owner):
		if pull_owner is CharacterBody2D:
			owner_velocity = (pull_owner as CharacterBody2D).velocity

		_update_pull_direction(delta)

		# Destination is always re-computed from the player's CURRENT position
		# and CURRENT aim, so it moves with the player.
		pull_target_position = (pull_owner.global_position + pull_direction * pull_distance)

	var distance: float = global_position.distance_to(pull_target_position)

	# Finish the pull when close enough or when the timeout expires.
	if (distance <= pull_arrival_distance or pull_elapsed >= pull_max_duration):
		# Keep the player's momentum so the enemy doesn't snap to a halt
		# and fall behind a moving player. The stun friction slows it down.
		velocity = owner_velocity
		pull_owner = null

		stun_timer = pull_stun_duration
		change_state(State.STUNNED)
		return

	var direction: Vector2 = global_position.direction_to(pull_target_position)

	# Approach speed relative to the player, slowing near the destination.
	var approach_speed: float = minf(sqrt(2.0 * pull_deceleration * distance), pull_speed)

	# Carry the enemy with the player, then add the approach on top.
	velocity = owner_velocity + direction * approach_speed

	rotate_to(direction, delta)


## Smoothly turns the pull direction toward where the puller is aiming now.
func _update_pull_direction(delta: float) -> void:
	var aim: Vector2 = pull_owner.get_global_mouse_position() - pull_owner.global_position

	# Mouse is basically on top of the player: keep the previous direction.
	if aim.length() < pull_aim_deadzone:
		return

	var weight: float = clampf(delta * pull_aim_turn_speed, 0.0, 1.0)

	pull_direction = Vector2.from_angle(lerp_angle(pull_direction.angle(), aim.angle(), weight))


func stunned(delta: float) -> void:
	decelerate(delta)

	stun_timer -= delta
	$Sprite2D.material.set_shader_parameter("active", true)

	if stun_timer <= 0.0:
		_recover_from_stun()
		$Sprite2D.material.set_shader_parameter("active", false)


func _recover_from_stun() -> void:
	var next_state: State = pull_return_state

	# Never return into a state that would lock the enemy again.
	if next_state in [State.PULLED, State.STUNNED, State.DEAD]:
		next_state = State.IDLE

	change_state(next_state)


# ----------------------------- #
# TELEKINESIS
# ----------------------------- #

func can_be_pulled() -> bool:
	return current_state not in [State.DEAD, State.PULLED, State.STUNNED]


## Returns true if the pull started, false if it was refused.
func start_pull(puller: Node2D, direction: Vector2, distance: float, max_speed: float, deceleration: float, stun_time: float) -> bool:

	if not can_be_pulled():
		return false

	if not is_instance_valid(puller):
		return false

	# Needs a clear line to the puller (no pulling through walls).
	if !can_see_player(puller):
		return false

	# Remember the state before being pulled.
	pull_return_state = current_state

	pull_owner = puller
	pull_direction = direction.normalized()

	if pull_direction.is_zero_approx():
		pull_direction = Vector2.RIGHT

	pull_distance = distance
	pull_speed = max_speed
	pull_deceleration = deceleration
	pull_stun_duration = stun_time

	pull_elapsed = 0.0

	# Calculate the initial destination.
	pull_target_position = (puller.global_position + pull_direction * pull_distance)

	velocity = Vector2.ZERO

	change_state(State.PULLED)
	return true


# ----------------------------- #
# DEATH
# ----------------------------- #

func die() -> void:
	if current_state == State.DEAD:
		return

	change_state(State.DEAD)

	detection_enabled = false
	player = null
	velocity = Vector2.ZERO

	queue_free()
