// Rules and state for Drive the Truck. No browser imports: tested natively.
package game

import "core:math"

// The trip is one long, empty divided highway, driven in real time. Distance is in metres along the
// road; speed in metres per second. The truck stays on the road: the player sets the cruise speed and
// picks one of two lanes, and the road's curves and hills come by themselves.
MILE :: 1609.344
MPH :: 0.44704 // metres per second in one mile per hour
TRIP_MILES :: 400
TRIP :: f64(TRIP_MILES) * MILE

MAX_MPH :: 65 // the truck's governor, and the posted limit
MPH_STEP :: 5
ACCEL :: 0.6 // m/s², loaded: about 50 seconds from a standstill to 65
BRAKE :: 1.5 // m/s², easing down to the cruise speed
DOCK_BRAKE :: 0.5 // m/s²: the gentlest stop that still ends at the dock
LANE_W :: 3.6
LANE_SPEED :: 1.2 // m/s sideways while changing lanes, at most
LANE_FORCE :: 1.0 // m/s² sideways: a lane change eases in and out
LANE_PER_SPEED :: 0.2 // and never more than this share of the road speed
LANE_MIN_SPEED :: 2.0 // no lane changes below this
BLINK_SECONDS :: 0.4
SAVE_SECONDS :: 2.0
CARD_DELAY :: 1.5
BOXES :: 24 // the load from Load the Truck

// The body on its springs: heave in metres, pitch and roll in radians. Firm, so a knock is over in about one sway.
SPRING :: 7.0 // radians a second
DAMPING :: 0.6
SQUAT :: 0.012 // radians of nose-up for each m/s² of push
LEAN :: 0.010 // radians of roll for each m/s² sideways

// Backing in, at the end of the trip.
YARD_SPEED :: 2.7 // m/s through the yard: about 6 mph
BACK_MPH :: 3
BACK_ACCEL :: 0.35
BACK_BRAKE :: 0.12 // m/s²: easing up to the dock
TOUCH_SPEED :: 0.2 // m/s against the bumpers
BEEP_SECONDS :: 1.0
KEEP_RIGHT :: 350.0 // metres before the end: the yard is entered from the right lane

Phase :: enum u8 {
	Title,
	Drive,
	Arrived, // stopped at the dock
}

Command :: enum u8 {
	Faster,
	Slower,
	Lane_Left,
	Lane_Right,
	Action,
}

// Order matches SOUNDS in web/index.html.
Sound :: enum u8 {
	Click, // the cruise speed changed
	Tick, // the turn signal
	Horn,
	Hiss, // air brakes, at the dock
	Chime, // delivered
	Beep, // backing up
	Bump, // the trailer meets the dock
}

Game :: struct {
	phase:      Phase,
	dist:       f64, // metres rolled on this trip: past TRIP, those are in reverse, and DONE is the dock
	speed:      f32, // m/s
	set_mph:    int, // cruise speed, or the speed in reverse
	lane:       int, // 0 left, 1 right
	lane_x:     f32, // metres right of the carriageway's centre
	lane_v:     f32,
	heave, heave_v: f32,
	pitch, pitch_v: f32, // nose up
	roll, roll_v: f32, // leaning right
	beep_t:     f32,
	elapsed:    f64, // seconds on this trip, counted only while the page runs
	trips:      int, // loads delivered
	blink_t:    f32,
	save_t:     f32,
	arrived_t:  f32,
	save_due:   bool,
	sounds:     [16]Sound,
	sound_count: int,
}

lane_centre :: proc(lane: int) -> f32 {
	return LANE_W * (f32(lane) - 0.5)
}

new_game :: proc() -> Game {
	g := Game{}
	g.lane = 1
	g.lane_x = lane_centre(1)
	return g
}

// Restores a saved trip. The truck is parked in the right lane; the player sets off again.
load :: proc(g: ^Game, dist, elapsed: f64, trips: int) {
	g.dist = clamp(dist, 0, DONE)
	g.elapsed = max(elapsed, 0)
	g.trips = max(trips, 0)
	g.speed, g.set_mph = 0, 0
	g.lane, g.lane_x, g.lane_v = 1, lane_centre(1), 0
	g.heave, g.heave_v, g.pitch, g.pitch_v, g.roll, g.roll_v = 0, 0, 0, 0, 0, 0
	if g.dist >= DONE { 	// saved at the dock: that load counts, and the next trip starts
		g.trips += 1
		g.dist, g.elapsed = 0, 0
	}
}

next_trip :: proc(g: ^Game) {
	trips := g.trips
	g^ = new_game()
	g.trips = trips
	g.phase = .Drive
	g.save_due = true
}

emit :: proc(g: ^Game, s: Sound) {
	if g.sound_count < len(g.sounds) {
		g.sounds[g.sound_count] = s
		g.sound_count += 1
	}
}

take_sounds :: proc(g: ^Game) -> []Sound {
	n := g.sound_count
	g.sound_count = 0
	return g.sounds[:n]
}

remaining :: proc(g: ^Game) -> f64 {return max(TRIP - g.dist, 0)}

// Stopped past the door, or already rolling back to it.
backing :: proc(g: ^Game) -> bool {return g.dist >= TRIP}

to_dock :: proc(g: ^Game) -> f64 {return DONE - g.dist}

changing_lanes :: proc(g: ^Game) -> bool {return g.lane_x != lane_centre(g.lane)}

press :: proc(g: ^Game, cmd: Command) {
	switch g.phase {
	case .Title:
		if cmd == .Action {
			g.phase = .Drive
			g.save_due = true
		}
	case .Drive:
		cmd := cmd
		top, step := MAX_MPH, MPH_STEP
		if backing(g) { // in reverse, Down is the way the truck goes
			top, step = BACK_MPH, 1
			if cmd == .Faster {cmd = .Slower} else if cmd == .Slower {cmd = .Faster}
		}
		switch cmd {
		case .Faster:
			if g.set_mph < top {
				g.set_mph += step
				emit(g, .Click)
			}
		case .Slower:
			if g.set_mph > 0 {
				g.set_mph -= step
				emit(g, .Click)
			}
		case .Lane_Left, .Lane_Right:
			want := 0 if cmd == .Lane_Left else 1
			if want != g.lane && g.speed >= LANE_MIN_SPEED && remaining(g) > KEEP_RIGHT {
				g.lane = want
				g.blink_t = 0
				emit(g, .Tick)
			}
		case .Action:
			emit(g, .Horn)
		}
	case .Arrived:
		if cmd == .Action && g.arrived_t >= CARD_DELAY {
			g.trips += 1
			next_trip(g)
		}
	}
}

update :: proc(g: ^Game, dt: f32) {
	switch g.phase {
	case .Title:
		return
	case .Arrived:
		g.arrived_t += dt
		bounce(g, 0, 0, 0, dt)
		return
	case .Drive:
	}
	g.elapsed += f64(dt)

	if backing(g) {
		back_up(g, dt)
		if g.phase != .Drive {return}
	} else {
		drive_on(g, dt)
	}

	g.save_t += dt
	if g.save_t >= SAVE_SECONDS {
		g.save_t = 0
		g.save_due = true
	}
}

drive_on :: proc(g: ^Game, dt: f32) {
	// Speed: ease toward the cruise speed, down to a walk for the yard, and to a stop past the door.
	target := f32(g.set_mph) * MPH
	to_turn := max(TURN_IN - g.dist, 0)
	target = min(target, f32(math.sqrt(YARD_SPEED * YARD_SPEED + 2 * DOCK_BRAKE * to_turn)))
	target = min(target, f32(math.sqrt(2 * DOCK_BRAKE * remaining(g))))
	was_speed, was := g.speed, g.dist
	if g.speed < target {
		g.speed = min(g.speed + ACCEL * dt, target)
	} else if g.speed > target {
		g.speed = max(g.speed - BRAKE * dt, target)
	}
	g.dist = min(g.dist + f64(g.speed * dt), TRIP)

	// Lanes.
	if remaining(g) < KEEP_RIGHT && g.lane == 0 {
		g.lane = 1
		g.blink_t = 0
		emit(g, .Tick)
	}
	was_v := g.lane_v
	slide(&g.lane_x, &g.lane_v, lane_centre(g.lane), min(LANE_SPEED, g.speed * LANE_PER_SPEED), LANE_FORCE, dt)
	if changing_lanes(g) {
		g.blink_t += dt
		if g.blink_t >= BLINK_SECONDS {
			g.blink_t -= BLINK_SECONDS
			emit(g, .Tick)
		}
	}

	bend := g.speed * g.speed * f32(steering(g.dist))
	bounce(g, (g.speed - was_speed) / dt, (g.lane_v - was_v) / dt + bend, (surface(g.dist) - surface(was)) / dt, dt)

	// Past the door and all but stopped: into reverse.
	if remaining(g) < 0.02 {
		g.dist = TRIP
		g.speed, g.set_mph, g.beep_t = 0, 0, 0
		g.save_due = true
		emit(g, .Hiss)
	}
}

// The truck steers itself back to the door, as it steers itself down the road.
back_up :: proc(g: ^Game, dt: f32) {
	target := min(f32(g.set_mph) * MPH, max(f32(math.sqrt(2 * BACK_BRAKE * max(to_dock(g), 0))), TOUCH_SPEED))
	was := g.speed
	g.speed = toward(g.speed, target, BACK_ACCEL * dt)
	g.dist += f64(g.speed * dt)
	bounce(g, -(g.speed - was) / dt, g.speed * g.speed * f32(steering(g.dist)), 0, dt)
	if g.speed > 0 {
		g.beep_t -= dt
		if g.beep_t <= 0 {
			g.beep_t += BEEP_SECONDS
			emit(g, .Beep)
		}
	} else {
		g.beep_t = 0
	}
	if g.dist < DONE {return}
	g.dist = DONE
	g.speed, g.set_mph = 0, 0
	g.pitch_v -= 0.06
	g.heave_v += 0.08
	g.phase = .Arrived
	g.arrived_t = 0
	g.save_due = true
	emit(g, .Bump)
	emit(g, .Hiss)
	emit(g, .Chime)
}

toward :: proc(x, want, step: f32) -> f32 {
	if abs(want - x) <= step {return want}
	return x + (step if want > x else -step)
}

// Moves x to want by speeding up and slowing down, never faster than top nor harder than force.
slide :: proc(x, v: ^f32, want, top, force, dt: f32) {
	d := want - x^
	if abs(d) < 0.01 && abs(v^) < 0.08 {
		x^, v^ = want, 0
		return
	}
	aim := min(math.sqrt(1.3 * force * abs(d)), 3 * abs(d), top)
	if d < 0 {aim = -aim}
	v^ = clamp(v^ + clamp((aim - v^) * 8, -force, force) * dt, -top, top)
	x^ += v^ * dt
}

// The springs: the road lifts the wheels, the engine lifts the nose, and turning leans the body outward.
bounce :: proc(g: ^Game, push, side, lift, dt: f32) {
	spring :: proc(x, v: ^f32, rest, drive, dt: f32) {
		v^ += (SPRING * SPRING * (rest - x^) - 2 * DAMPING * SPRING * v^) * dt + drive
		x^ += v^ * dt
	}
	spring(&g.heave, &g.heave_v, 0, -lift * SPRING * dt, dt)
	spring(&g.pitch, &g.pitch_v, SQUAT * push, -lift * 0.3 * dt, dt)
	spring(&g.roll, &g.roll_v, -LEAN * side, 0, dt)
}

// --- The road --------------------------------------------------------------------------------
// Closed forms of distance s, so any stretch can be drawn without walking the whole trip.

CURVES := [3][3]f64{{0.0005, 1500, 0.3}, {0.0003, 620, 1.9}, {0.0002, 4100, 4.0}} // curvature (1/m), length (m), phase
HILLS := [3][3]f64{{20, 1900, 0.0}, {8, 700, 1.1}, {2, 260, 2.3}} // height (m), length (m), phase

// Short of the yard the road straightens and levels out: 0 where it is still itself, 1 where it is flat.
EASE_FROM :: YARD - 500.0
EASE_TO :: YARD - 100.0

ease :: proc(s: f64) -> f64 {
	t := clamp((s - EASE_FROM) / (EASE_TO - EASE_FROM), 0, 1)
	return t * t * (3 - 2 * t)
}

blend :: proc(raw: proc(s: f64) -> f64, s: f64) -> f64 {
	if s <= EASE_FROM {return raw(s)}
	w := ease(s)
	return raw(s) * (1 - w) + raw((EASE_FROM + EASE_TO) / 2) * w
}

// Heading in radians (0 straight ahead at the start, positive to the right): the integral of the curvature.
heading :: proc(s: f64) -> f64 {
	return blend(proc(s: f64) -> f64 {
			h: f64
			for c in CURVES {h += c[0] * c[1] * math.sin(s / c[1] + c[2])}
			return h
		}, s)
}

elevation :: proc(s: f64) -> f64 {
	return blend(proc(s: f64) -> f64 {
			y: f64
			for c in HILLS {y += c[0] * math.sin(s / c[1] + c[2])}
			return y
		}, s)
}

curvature :: proc(s: f64) -> f64 {
	if s > EASE_FROM {return heading(s + 0.5) - heading(s - 0.5)}
	k: f64
	for c in CURVES {k += c[0] * math.cos(s / c[1] + c[2])}
	return k
}

grade :: proc(s: f64) -> f64 {
	if s > EASE_FROM {return elevation(s + 0.5) - elevation(s - 0.5)}
	d: f64
	for c in HILLS {d += c[0] / c[1] * math.cos(s / c[1] + c[2])}
	return d
}

// The surface under the wheels: a few long, shallow waves.
WAVES := [3][3]f64{{0.007, 3.7, 0.0}, {0.004, 1.9, 1.7}, {0.010, 7.1, 0.6}} // height, length, phase

surface :: proc(s: f64) -> f32 {
	y: f64
	for w in WAVES {y += w[0] * math.sin(s / w[1] + w[2])}
	return f32(y)
}

// Overpasses: one in each stretch of OVERPASS_EVERY metres, at a spot that varies by stretch.
OVERPASS_EVERY :: 9600.0
OVERPASS_DEPTH :: 9.0

overpass_at :: proc(n: int) -> f64 {
	return f64(n) * OVERPASS_EVERY + 1200 + f64((n * 37) % 11) * 600
}

// --- The yard --------------------------------------------------------------------------------
// The road ends at YARD, in a flat yard. x is metres right of the carriageway's centre, z metres past YARD. The
// warehouse stands on the left with its doors facing the yard. The truck rolls past its door, swings right, stops
// at TRIP, and backs in to its left. The path back is the path a truck leaving the dock would take, run backwards:
// wheels that roll without slipping trace the same line either way.

YARD :: 643674.0 // a whole number of the renderer's 3 m road samples
CAB_AHEAD :: 3.5 // the driver's eyes, from the tractor's rear axle, where the trailer hangs
TRAILER_WHEELS :: 9.5 // the trailer's axle, back from the hitch
TRAILER_BACK :: 12.5 // its doors
TRAILER_FRONT :: 0.9

RAMP :: 4.0 // metres to turn the wheel all the way
SWING :: 0.70 // radians to the right before stopping
IN_CURVE :: 1.0 / 16
IN_TURN :: SWING / IN_CURVE + RAMP
IN_LENGTH :: IN_TURN + 16.0
OUT_LEAD :: 4.0 // straight out of the dock
OUT_CURVE :: 1.0 / 13
OUT_TURN :: (math.PI / 2 - SWING) / OUT_CURVE + RAMP
OUT_LENGTH :: OUT_LEAD + OUT_TURN + 14.0

TURN_IN :: TRIP - IN_LENGTH
DONE :: TRIP + OUT_LENGTH

Pose :: struct {
	x, z:    f64, // the tractor's rear axle
	yaw:     f64, // the tractor's heading, positive to the right of the road's
	trailer: f64, // the trailer's
}

// How far the wheel is over, 0 to 1, l metres into a turn: over, held, and back.
wheel_over :: proc(l, turn: f64) -> f64 {
	return clamp(min(l, turn - l) / RAMP, 0, 1)
}

curve_in :: proc(l: f64) -> f64 {return IN_CURVE * wheel_over(l, IN_TURN)}
curve_out :: proc(l: f64) -> f64 {return -OUT_CURVE * wheel_over(l - OUT_LEAD, OUT_TURN)}

// Rolls forward l metres along a curve; the trailer follows its hitch.
roll_along :: proc(from: Pose, l: f64, curve: proc(l: f64) -> f64) -> Pose {
	p := from
	for at := 0.0; at < l; at += 0.1 {
		ds := min(0.1, l - at)
		p.yaw += curve(at + ds / 2) * ds
		p.x += math.sin(p.yaw) * ds
		p.z += math.cos(p.yaw) * ds
		p.trailer += math.sin(p.yaw - p.trailer) / TRAILER_WHEELS * ds
	}
	return p
}

AT_DOCK :: Pose{0, 0, math.PI / 2, math.PI / 2} // before the dock's own place is known

// The truck in the yard, dist metres into the trip.
yard_pose :: proc(dist: f64) -> Pose {
	start := Pose{f64(LANE_W) / 2, dist - YARD - CAB_AHEAD, 0, 0}
	if dist <= TURN_IN {return start}
	start.z = TURN_IN - YARD - CAB_AHEAD
	stop := roll_along(start, IN_LENGTH, curve_in)
	out := roll_along(AT_DOCK, OUT_LENGTH, curve_out)
	if dist < TRIP {
		p := roll_along(start, dist - TURN_IN, curve_in)
		// The last few degrees that the trailer needs to be where the way back starts.
		t := clamp((dist - TURN_IN - IN_TURN) / (IN_LENGTH - IN_TURN), 0, 1)
		p.trailer += (out.trailer - stop.trailer) * t * t * (3 - 2 * t)
		return p
	}
	p := roll_along(AT_DOCK, max(DONE - dist, 0), curve_out)
	p.x += stop.x - out.x
	p.z += stop.z - out.z
	return p
}

// The dock door: the wall's x and the door's z.
dock_at :: proc() -> (x, z: f64) {
	p := yard_pose(DONE)
	return p.x - TRAILER_BACK, p.z
}

// The curvature being steered: the road's, then the yard's.
steering :: proc(dist: f64) -> f64 {
	if dist < TURN_IN {return curvature(dist)}
	if dist < TRIP {return curve_in(dist - TURN_IN)}
	return curve_out(DONE - dist)
}
