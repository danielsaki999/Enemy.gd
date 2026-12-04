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

## How long line-of-sight can be blocked before switching from active pursuit to SEARCH.
@export_range(0.0, 2.0, 0.05) var lose_sight_grace_time: float = 0.35

@onready var DetectionArea: Area2D = %"DetectionArea (Area2D)"
@onready var VisionRay: RayCast2D = %"VisionRay (RayCast2D)"

var player: Node2D = null

var last_seen_global_position: Vector2 = Vector2.ZERO
var has_last_seen_position: bool = false
var sight_lost_timer: float = 0.0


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

	update_detection(delta)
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

	if new_state == State.CHASE:
		using_navigation = false
		sight_lost_timer = 0.0
		chase_check_timer = 0.0
		chase_stuck_timer = 0.0

		if is_instance_valid(player):
			chase_distance_at_check = global_position.distance_to(player.global_position)

	elif new_state == State.SEARCH:
		sight_lost_timer = 0.0

	state_changed.emit(old_state, new_state)


# ----------------------------- #
# MOVEMENT HELPERS
# ----------------------------- #

func accelerate_toward(direction: Vector2, speed_scale: float, delta: float) -> void:
	if direction.is_zero_approx():
		decelerate(delta)
		return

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


func _move_along_nav_agent(target_pos: Vector2, delta: float) -> bool:
	if not is_instance_valid(navAgent):
		return false

	navAgent.target_position = target_pos

	if navAgent.is_navigation_finished():
		return false

	var current_path: PackedVector2Array = navAgent.get_current_navigation_path()
	if current_path.is_empty():
		return false

	var next_position: Vector2 = navAgent.get_next_path_position()
	var direction: Vector2 = global_position.direction_to(next_position)

	if direction.is_zero_approx():
		return false

	accelerate_toward(direction, 1.0, delta)
	rotate_to(direction, delta)
	return true


# ----------------------------- #
# DETECTION
# ----------------------------- #

func update_detection(delta: float) -> void:
	if !detection_enabled:
		player = null
		sight_lost_timer = 0.0
		return

	var detected_player: Node2D = null

	for body in DetectionArea.get_overlapping_bodies():
		if body is Node2D and body.is_in_group("Player"):
			if can_see_player(body):
				detected_player = body
				break

	if is_instance_valid(detected_player):
		player = detected_player
		sight_lost_timer = 0.0
		update_last_seen_position(player)
		react_to_player()
		return

	# Player might be temporarily behind a corner or outside DetectionArea.
	if is_instance_valid(player):
		if can_see_player(player):
			sight_lost_timer = 0.0
			update_last_seen_position(player)
			react_to_player()
		elif current_state in [State.CHASE, State.FLEE, State.SHOOT]:
			sight_lost_timer += delta
			if sight_lost_timer >= lose_sight_grace_time:
				lose_sight_of_player()
		else:
			player = null
	else:
		sight_lost_timer = 0.0
		player = null


func can_see_player(body: Node2D) -> bool:
	if !is_instance_valid(body):
		return false

	if !body.is_in_group("Player") or !detection_enabled:
		return false

	VisionRay.target_position = VisionRay.to_local(body.global_position)
	VisionRay.force_raycast_update()

	if !VisionRay.is_colliding():
		return false

	var collider: Object = VisionRay.get_collider()
	return collider == body or (collider is Node and body.is_ancestor_of(collider))


func update_last_seen_position(body: Node2D) -> void:
	last_seen_global_position = body.global_position
	has_last_seen_position = true


func lose_sight_of_player() -> void:
	if current_state in [State.CHASE, State.FLEE, State.SHOOT]:
		change_state(State.SEARCH)


func _on_detection_area_body_exited(body: Node2D) -> void:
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


func patrol(_delta: float) -> void:
	pass


func alert(_delta: float) -> void:
	pass


# ----------------------------- #
# CHASE
# ----------------------------- #

func chase(delta: float) -> void:
	if !is_instance_valid(player):
		change_state(State.SEARCH)
		return

	var has_line_of_sight: bool = can_see_player(player)

	if has_line_of_sight:
		update_last_seen_position(player)
		if using_navigation and chase_stuck_timer == 0.0:
			using_navigation = false
	else:
		# Briefly blocked by a corner: route with navigation toward last seen spot
		# before committing to SEARCH.
		using_navigation = true

	if !using_navigation and has_line_of_sight:
		var direction: Vector2 = get_direction_to_target(player.global_position)
		rotate_to(direction, delta)
		accelerate_toward(direction, 1.0, delta)
		check_chase_progress(delta)
		return

	navigation_chase(delta)


func check_chase_progress(delta: float) -> void:
	if !is_instance_valid(navAgent):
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

	if chase_stuck_timer >= stuck_duration:
		using_navigation = true
		chase_stuck_timer = 0.0
		navAgent.target_position = player.global_position


func navigation_chase(delta: float) -> void:
	if !is_instance_valid(player):
		change_state(State.SEARCH)
		return

	var nav_goal: Vector2 = player.global_position if can_see_player(player) else last_seen_global_position
	if !_move_along_nav_agent(nav_goal, delta):
		var direction: Vector2 = get_direction_to_target(nav_goal)
		rotate_to(direction, delta)
		accelerate_toward(direction, 1.0, delta)


# ----------------------------- #
# FLEE
# ----------------------------- #

func flee(delta: float) -> void:
	if !is_instance_valid(player):
		change_state(State.SEARCH)
		return

	if !can_see_player(player) and sight_lost_timer >= lose_sight_grace_time:
		lose_sight_of_player()
		return

	if can_see_player(player):
		update_last_seen_position(player)

	var flee_dir: Vector2 = -get_direction_to_target(player.global_position)
	navigation_flee(delta, flee_dir)
	rotate_to(flee_dir, delta)


func navigation_flee(delta: float, flee_dir: Vector2) -> void:
	if !is_instance_valid(player):
		change_state(State.SEARCH)
		return

	var flee_target: Vector2 = global_position + flee_dir.normalized() * 120.0
	if !_move_along_nav_agent(flee_target, delta):
		accelerate_toward(flee_dir, 1.0, delta)


# ----------------------------- #
# SEARCH
# ----------------------------- #

func search(delta: float) -> void:
	if !has_last_seen_position:
		decelerate(delta)
		player = null
		change_state(State.IDLE)
		return

	var distance_to_last_seen: float = global_position.distance_to(last_seen_global_position)

	if distance_to_last_seen <= search_arrival_distance:
		decelerate(delta)
		has_last_seen_position = false
		player = null
		change_state(State.IDLE)
		return

	if is_instance_valid(navAgent):
		if _move_along_nav_agent(last_seen_global_position, delta):
			return

	var direction: Vector2 = get_direction_to_target(last_seen_global_position)
	rotate_to(direction, delta)
	accelerate_toward(direction, 1.0, delta)


# ----------------------------- #
# SHOOT
# ----------------------------- #

func shoot(delta: float) -> void:
	decelerate(delta)

	if !is_instance_valid(player):
		change_state(State.SEARCH)
		return

	if !can_see_player(player) and sight_lost_timer >= lose_sight_grace_time:
		lose_sight_of_player()
		return

	if can_see_player(player):
		update_last_seen_position(player)

	var direction: Vector2 = get_direction_to_target(player.global_position)
	rotate_to(direction, delta)


# ----------------------------- #
# SPECIAL STATES
# ----------------------------- #

func knife(_delta: float) -> void:
	pass


func pulled(delta: float) -> void:
	pull_elapsed += delta

	var owner_velocity: Vector2 = Vector2.ZERO

	if is_instance_valid(pull_owner):
		if pull_owner is CharacterBody2D:
			owner_velocity = (pull_owner as CharacterBody2D).velocity

		_update_pull_direction(delta)
		pull_target_position = (pull_owner.global_position + pull_direction * pull_distance)

	var distance: float = global_position.distance_to(pull_target_position)

	if (distance <= pull_arrival_distance or pull_elapsed >= pull_max_duration):
		velocity = owner_velocity
		pull_owner = null

		stun_timer = pull_stun_duration
		change_state(State.STUNNED)
		return

	var direction: Vector2 = global_position.direction_to(pull_target_position)
	var approach_speed: float = minf(sqrt(2.0 * pull_deceleration * distance), pull_speed)

	velocity = owner_velocity + direction * approach_speed
	rotate_to(direction, delta)


func _update_pull_direction(delta: float) -> void:
	var aim: Vector2 = pull_owner.get_global_mouse_position() - pull_owner.global_position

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

	if next_state in [State.PULLED, State.STUNNED, State.DEAD]:
		next_state = State.IDLE

	change_state(next_state)


# ----------------------------- #
# TELEKINESIS
# ----------------------------- #

func can_be_pulled() -> bool:
	return current_state not in [State.DEAD, State.PULLED, State.STUNNED]


func start_pull(puller: Node2D, direction: Vector2, distance: float, max_speed: float, deceleration: float, stun_time: float) -> bool:
	if not can_be_pulled():
		return false

	if not is_instance_valid(puller):
		return false

	if !can_see_player(puller):
		return false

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
