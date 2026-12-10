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
LANE_SPEED :: 1.2 // m/s sideways while changing lanes
LANE_MIN_SPEED :: 2.0 // no lane changes below this
BLINK_SECONDS :: 0.4
SAVE_SECONDS :: 2.0
CARD_DELAY :: 1.5
BOXES :: 24 // the load from Load the Truck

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
}

Game :: struct {
	phase:      Phase,
	dist:       f64, // metres from the start of this trip
	speed:      f32, // m/s
	set_mph:    int, // cruise speed
	lane:       int, // 0 left, 1 right
	lane_x:     f32, // metres right of the carriageway's centre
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
	g.dist = clamp(dist, 0, TRIP)
	g.elapsed = max(elapsed, 0)
	g.trips = max(trips, 0)
	g.speed, g.set_mph = 0, 0
	g.lane, g.lane_x = 1, lane_centre(1)
	if g.dist >= TRIP { 	// saved at the dock: that load counts, and the next trip starts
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

remaining :: proc(g: ^Game) -> f64 {return TRIP - g.dist}

changing_lanes :: proc(g: ^Game) -> bool {return g.lane_x != lane_centre(g.lane)}

press :: proc(g: ^Game, cmd: Command) {
	switch g.phase {
	case .Title:
		if cmd == .Action {
			g.phase = .Drive
			g.save_due = true
		}
	case .Drive:
		switch cmd {
		case .Faster:
			if g.set_mph < MAX_MPH {
				g.set_mph += MPH_STEP
				emit(g, .Click)
			}
		case .Slower:
			if g.set_mph > 0 {
				g.set_mph -= MPH_STEP
				emit(g, .Click)
			}
		case .Lane_Left, .Lane_Right:
			want := 0 if cmd == .Lane_Left else 1
			if want != g.lane && g.speed >= LANE_MIN_SPEED {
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
		return
	case .Drive:
	}
	g.elapsed += f64(dt)

	// Speed: ease toward the cruise speed, and near the end never faster than a gentle stop at the dock allows.
	target := f32(g.set_mph) * MPH
	cap := f32(math.sqrt(2 * DOCK_BRAKE * max(remaining(g), 0)))
	target = min(target, cap)
	if g.speed < target {
		g.speed = min(g.speed + ACCEL * dt, target)
	} else if g.speed > target {
		g.speed = max(g.speed - BRAKE * dt, target)
	}
	g.dist += f64(g.speed * dt)

	// Lanes.
	want := lane_centre(g.lane)
	if g.lane_x != want {
		step := LANE_SPEED * dt
		if abs(want - g.lane_x) <= step {
			g.lane_x = want
		} else {
			g.lane_x += step if want > g.lane_x else -step
		}
		g.blink_t += dt
		if g.blink_t >= BLINK_SECONDS {
			g.blink_t -= BLINK_SECONDS
			emit(g, .Tick)
		}
	}

	// The dock: the last metre counts as there once the truck has all but stopped.
	if remaining(g) < 1 && g.speed < 0.3 {
		g.dist = TRIP
		g.speed = 0
		g.set_mph = 0
		g.phase = .Arrived
		g.arrived_t = 0
		g.save_due = true
		emit(g, .Hiss)
		emit(g, .Chime)
		return
	}

	g.save_t += dt
	if g.save_t >= SAVE_SECONDS {
		g.save_t = 0
		g.save_due = true
	}
}

// --- The road --------------------------------------------------------------------------------
// Closed forms of distance s, so any stretch can be drawn without walking the whole trip.

CURVES := [3][3]f64{{0.0005, 1500, 0.3}, {0.0003, 620, 1.9}, {0.0002, 4100, 4.0}} // curvature (1/m), length (m), phase
HILLS := [3][3]f64{{20, 1900, 0.0}, {8, 700, 1.1}, {2, 260, 2.3}} // height (m), length (m), phase

// Heading in radians (0 straight ahead at the start, positive to the right): the integral of the curvature.
heading :: proc(s: f64) -> f64 {
	h: f64
	for c in CURVES {h += c[0] * c[1] * math.sin(s / c[1] + c[2])}
	return h
}

elevation :: proc(s: f64) -> f64 {
	y: f64
	for c in HILLS {y += c[0] * math.sin(s / c[1] + c[2])}
	return y
}

grade :: proc(s: f64) -> f64 {
	d: f64
	for c in HILLS {d += c[0] / c[1] * math.cos(s / c[1] + c[2])}
	return d
}

// Overpasses: one in each stretch of OVERPASS_EVERY metres, at a spot that varies by stretch.
OVERPASS_EVERY :: 9600.0
OVERPASS_DEPTH :: 9.0

overpass_at :: proc(n: int) -> f64 {
	return f64(n) * OVERPASS_EVERY + 1200 + f64((n * 37) % 11) * 600
}
