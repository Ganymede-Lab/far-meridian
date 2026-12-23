class_name VerletParticle
extends RefCounted
## Direct 1:1 GDScript port of Ganymede-Lab/Verlet (Velocity Verlet symplectic integrator).
## Preserves orbital energy over long simulations without artificial spiral drift.

var position: Vector2
var velocity: Vector2
var acceleration: Vector2
var mass: float


func _init(x: float = 0.0, y: float = 0.0, vx: float = 0.0, vy: float = 0.0, p_mass: float = 1.0) -> void:
	position = Vector2(x, y)
	velocity = Vector2(vx, vy)
	mass = p_mass
	acceleration = Vector2.ZERO


## Half peek: r_new = r + v*dt + 0.5*a*dt^2
func update_position(dt: float) -> void:
	position = position + (velocity * dt) + (acceleration * 0.5 * (dt * dt))


## Catch up: v_new = v + 0.5*(a + a_new)*dt
func update_velocity(new_acceleration: Vector2, dt: float) -> void:
	velocity = velocity + ((acceleration + new_acceleration) * 0.5 * dt)
	acceleration = new_acceleration


## Full symplectic step given an acceleration callable: func(pos: Vector2) -> Vector2
func step_with_accel(dt: float, accel_fn: Callable) -> void:
	update_position(dt)
	var new_accel: Vector2 = accel_fn.call(position)
	update_velocity(new_accel, dt)


func duplicate_particle() -> VerletParticle:
	var copy := VerletParticle.new(position.x, position.y, velocity.x, velocity.y, mass)
	copy.acceleration = acceleration
	return copy

