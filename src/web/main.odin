// Browser layer: the wireframe road, the cab, sounds and input routing. Rules and state live in package game.
#+build js
package main

import "base:runtime"
import "core:fmt"
import "core:math"
import "dtt:game"

foreign import canvas "canvas"
@(default_calling_convention = "contextless")
foreign canvas {
	// rgb is 0xRRGGBB; coordinates are logical pixels, y down.
	clear_screen :: proc(rgb: u32) ---
	// A filled polygon of n points (x, y pairs), outlined. fill_alpha 0 leaves it hollow.
	poly :: proc(pts: [^]f32, n: i32, fill: u32, fill_alpha: f32, line: u32, dashed: bool) ---
	line :: proc(x1, y1, x2, y2: f32, rgb: u32) ---
	play_sound :: proc(sound: i32) ---
	// The engine's drone: 0 idle, 1 flat out. Silent until the page has had a key or a tap.
	engine :: proc(level: f32) ---
	// Bitmap text (m5x7). y is the baseline; x is the centre when centered.
	draw_text :: proc(x, y: f32, text: string, rgb: u32, scale: i32, centered: bool) ---
	remote_mode :: proc() -> b32 ---
	save_state :: proc(dist, elapsed: f64, trips: i32) ---
}

W :: 320
H :: 200
HORIZON :: 92
FOV_DEG :: 70
LOOK_DOWN_DEG :: 2.5
NEAR :: 0.5
EYE :: 2.4 // a truck cab sits high
SAMPLE :: 3.0 // metres between road samples
VIEW :: 450.0 // metres of road drawn
N_SAMPLES :: int(VIEW / SAMPLE) + 2
GROUND :: 60.0 // the ground drawn either side, which hides what is behind a crest
DASH :: 3.0
DASH_EVERY :: 12.0
POST_EVERY :: 48.0
GRID_EVERY :: 24.0
DASH_TOP :: 162 // the dashboard's top edge, in screen pixels

BG :: 0x050a07
GROUND_LINE :: 0x163d26
ROAD_LINE :: 0x3fa866
EDGE_LINE :: 0x8fdca6
POST_LINE :: 0x2f7a4c
SIGN_LINE :: 0x5ac8fa // cyan, like the truck in Load the Truck
CAB_LINE :: 0x5ac8fa
BOX_LINE :: 0xf2c14e
MOUNTAIN :: 0x1f5a36
STAR :: 0x3a6a4a
HILITE :: 0xffffff
TEXT :: 0xd8f5dc
DIM :: 0x6f9a7a

V3 :: [3]f32

ctx: runtime.Context
state: game.Game
focal: f32
pitch_cos, pitch_sin: f32
cam_pos: V3
remote: bool

// The road ahead, relative to the camera: centreline x and z, height, heading, at s = base + k*SAMPLE.
Sample :: struct {
	x, z, y, h: f32,
	s:          f64,
}
road: [N_SAMPLES]Sample
n_road: int

main :: proc() {
	ctx = context
	remote = bool(remote_mode())
	state = game.new_game()
	focal = (W / 2) / math.tan(f32(FOV_DEG) * math.PI / 360)
}

@(export)
press :: proc "c" (cmd: i32) {
	context = ctx
	if cmd < 0 || cmd > i32(max(game.Command)) {return}
	game.press(&state, game.Command(cmd))
}

@(export)
load_state :: proc "c" (dist, elapsed: f64, trips: i32) {
	context = ctx
	game.load(&state, dist, elapsed, int(trips))
}

// Called by the page when it is hidden or closed, so the odometer is never more than a moment behind.
@(export)
flush :: proc "c" () {
	context = ctx
	if state.phase != .Title {save_state(state.dist, state.elapsed, i32(state.trips))}
}

@(export)
back :: proc "c" () -> b32 {
	context = ctx
	if state.phase == .Title {return false}
	flush()
	game.load(&state, state.dist, state.elapsed, state.trips)
	state.phase = .Title
	return true
}

// QA: advance the game by secs in 60 Hz frames and draw, for a browser that is not running frames.
@(export)
qa_advance :: proc "c" (secs: f32) {
	context = ctx
	for _ in 0 ..< int(secs * 60) {game.update(&state, 1.0 / 60)}
	draw()
}

// QA: put the truck metres short of the dock, at its cruise speed.
@(export)
qa_jump :: proc "c" (metres_left: f64) {
	context = ctx
	state.dist = game.TRIP - metres_left
	state.speed = f32(state.set_mph) * game.MPH
	draw()
}

@(export)
step :: proc(dt: f64, c: runtime.Context) -> bool {
	context = ctx
	game.update(&state, f32(min(dt, 0.1)))
	for s in game.take_sounds(&state) {play_sound(i32(s))}
	if state.save_due {
		state.save_due = false
		save_state(state.dist, state.elapsed, i32(state.trips))
	}
	engine(0 if state.phase == .Title else 0.15 + 0.85 * state.speed / (game.MAX_MPH * game.MPH))
	draw()
	free_all(context.temp_allocator)
	return true
}

// --- Road geometry ---------------------------------------------------------------------------

build_road :: proc() {
	s_cam := state.dist
	h_cam := game.heading(s_cam)
	base := math.floor(s_cam / SAMPLE) * SAMPLE
	end := min(s_cam + VIEW, game.TRIP + 40)
	// Walk back from the camera to the first sample, then forward, a metre at a time.
	x, z: f64
	s := s_cam
	for s > base {
		ds := min(1.0, s - base)
		h := game.heading(s - ds / 2) - h_cam
		x -= math.sin(h) * ds
		z -= math.cos(h) * ds
		s -= ds
	}
	n_road = 0
	for n_road < N_SAMPLES {
		road[n_road] = {f32(x), f32(z), f32(game.elevation(s)), f32(game.heading(s) - h_cam), s}
		n_road += 1
		if s >= end {break}
		for _ in 0 ..< 3 {
			h := game.heading(s + 0.5) - h_cam
			x += math.sin(h)
			z += math.cos(h)
			s += 1
		}
	}
	gr := game.grade(s_cam)
	pitch := f32(LOOK_DOWN_DEG) * math.PI / 180 - f32(math.atan(gr))
	pitch_cos, pitch_sin = math.cos(pitch), math.sin(pitch)
	cam_pos = {state.lane_x, f32(game.elevation(s_cam)) + EYE, 0}
}

// A point u metres right of the centreline and v up, at road sample k.
at :: proc(k: int, u, v: f32) -> V3 {
	r := road[k]
	return {r.x + math.cos(r.h) * u, r.y + v, r.z - math.sin(r.h) * u}
}

to_cam :: proc(p: V3) -> V3 {
	d := p - cam_pos
	return {d.x, d.y * pitch_cos + d.z * pitch_sin, d.z * pitch_cos - d.y * pitch_sin}
}

project :: proc(c: V3) -> (x, y: f32) {
	return W / 2 + c.x / c.z * focal, HORIZON - c.y / c.z * focal
}

draw_cam_poly :: proc(pts: []V3, fill_alpha: f32, fill_rgb, line_rgb: u32, dashed := false) {
	clipped: [12]V3
	n := 0
	for i in 0 ..< len(pts) {
		a := pts[i]
		b := pts[(i + 1) % len(pts)]
		a_in, b_in := a.z >= NEAR, b.z >= NEAR
		if a_in {
			clipped[n] = a
			n += 1
		}
		if a_in != b_in {
			t := (NEAR - a.z) / (b.z - a.z)
			clipped[n] = a + (b - a) * t
			n += 1
		}
	}
	if n < 3 {return}
	flat: [24]f32
	for i in 0 ..< n {
		flat[i * 2], flat[i * 2 + 1] = project(clipped[i])
	}
	poly(&flat[0], i32(n), fill_rgb, fill_alpha, line_rgb, dashed)
}

draw_world_poly :: proc(pts: []V3, fill_alpha: f32, line_rgb: u32) {
	c: [8]V3
	for p, i in pts {c[i] = to_cam(p)}
	draw_cam_poly(c[:len(pts)], fill_alpha, BG, line_rgb)
}

draw_world_line :: proc(a, b: V3, rgb: u32) {
	ca, cb := to_cam(a), to_cam(b)
	if ca.z < NEAR && cb.z < NEAR {return}
	if ca.z < NEAR {ca = ca + (cb - ca) * ((NEAR - ca.z) / (cb.z - ca.z))}
	if cb.z < NEAR {cb = cb + (ca - cb) * ((NEAR - cb.z) / (ca.z - cb.z))}
	x1, y1 := project(ca)
	x2, y2 := project(cb)
	line(x1, y1, x2, y2, rgb)
}

BOX_FACES := [6][4]int{{0, 2, 6, 4}, {1, 3, 7, 5}, {0, 1, 5, 4}, {2, 3, 7, 6}, {0, 1, 3, 2}, {4, 5, 7, 6}}

// A box from sample k0 to k1 along the road, u0..u1 across it, v0..v1 up, its faces that face the camera
// filled. Corner index bits: 0 the high u, 1 the high v, 2 the far sample.
draw_road_box :: proc(k0, k1: int, u0, u1, v0, v1: f32, rgb: u32) {
	corners: [8]V3
	centre: V3
	for i in 0 ..< 8 {
		corners[i] = to_cam(at(k0 if i & 4 == 0 else k1, u0 if i & 1 == 0 else u1, v0 if i & 2 == 0 else v1))
		centre += corners[i]
	}
	centre /= 8
	for face in BOX_FACES {
		q := [4]V3{corners[face[0]], corners[face[1]], corners[face[2]], corners[face[3]]}
		fc := (q[0] + q[1] + q[2] + q[3]) / 4
		n := fc - centre
		if n.x * fc.x + n.y * fc.y + n.z * fc.z >= 0 {continue}
		draw_cam_poly(q[:], 1, BG, rgb)
	}
}

// Text standing at a point on the road, when near enough to read.
label :: proc(p: V3, s: string, rgb: u32, max_dist: f32) {
	c := to_cam(p)
	if c.z < NEAR || c.z > max_dist {return}
	x, y := project(c)
	if y > DASH_TOP - 2 {return}
	draw_text(x, y + 3, s, rgb, 1, true)
}

crosses :: proc(s0, s1, every: f64) -> bool {
	return math.floor(s1 / every) > math.floor(s0 / every)
}

// --- The scene -------------------------------------------------------------------------------

draw_sky :: proc() {
	h_cam := f32(game.heading(state.dist))
	horizon_at :: proc(elev: f32) -> f32 {
		e := elev + math.asin(pitch_sin)
		return HORIZON - math.tan(e) * focal
	}
	// Stars, fixed to compass directions.
	for i in 0 ..< 60 {
		az := f32(i) * 2.39996 + 0.7
		el := f32(0.06) + f32((i * 53) % 23) * 0.022
		a := az - h_cam
		a = a - math.floor((a + math.PI) / (2 * math.PI)) * 2 * math.PI
		if abs(a) > 0.7 {continue}
		x := W / 2 + math.tan(a) * focal
		y := horizon_at(el)
		line(x, y, x + 0.6, y, STAR)
	}
	// Distant hills, also fixed to the compass.
	px, py: f32
	for sx := f32(-4); sx <= W + 4; sx += 4 {
		a := math.atan((sx - W / 2) / focal) + h_cam
		el := (2.2 + 1.4 * math.sin(3 * a) + 0.9 * math.sin(7 * a + 1) + 0.4 * math.sin(17 * a + 2)) * math.PI / 180
		y := horizon_at(el)
		if sx > -4 {line(px, py, sx, y, MOUNTAIN)}
		px, py = sx, y
	}
}

ROAD_L :: -game.LANE_W
ROAD_R :: game.LANE_W
SHOULDER_L :: -5.0
SHOULDER_R :: 6.6

draw_strip :: proc(k: int) {
	s0, s1 := road[k].s, road[k + 1].s
	if s0 >= game.TRIP + 30 {return}
	g := [4]V3{at(k, -GROUND, 0), at(k, GROUND, 0), at(k + 1, GROUND, 0), at(k + 1, -GROUND, 0)}
	draw_world_poly(g[:], 1, BG) // hides whatever is beyond a crest
	if s0 < game.TRIP + 6 {
		for u in ([4]f32{ROAD_L, ROAD_R, SHOULDER_L, SHOULDER_R}) {
			draw_world_line(at(k, u, 0), at(k + 1, u, 0), EDGE_LINE if u == ROAD_L || u == ROAD_R else GROUND_LINE)
		}
		if math.mod(s0, DASH_EVERY) < DASH - 0.01 {draw_world_line(at(k, 0, 0), at(k + 1, 0, 0), ROAD_LINE)}
	}
	// A grid on the ground either side, like the warehouse floor.
	for u in ([4]f32{-40, -20, 20, 40}) {draw_world_line(at(k, u, 0), at(k + 1, u, 0), GROUND_LINE)}
	if crosses(s0 - 0.01, s1 - 0.01, GRID_EVERY) {
		draw_world_line(at(k + 1, -GROUND, 0), at(k + 1, SHOULDER_L - 3, 0), GROUND_LINE)
		draw_world_line(at(k + 1, SHOULDER_R + 3, 0), at(k + 1, GROUND, 0), GROUND_LINE)
	}
	// Roadside: reflector posts, mile markers, the dock signs.
	if s1 < game.TRIP - 30 && crosses(s0, s1, POST_EVERY) {
		draw_world_line(at(k + 1, 8, 0), at(k + 1, 8, 1.1), POST_LINE)
		draw_world_line(at(k + 1, -6.5, 0), at(k + 1, -6.5, 1.1), POST_LINE)
	}
	mile := int(s1 / game.MILE)
	left := game.TRIP_MILES - mile
	dock_sign_here := left == 1 || left == 5 || left == 10
	if crosses(s0, s1, game.MILE) && s1 < game.TRIP - 100 && !dock_sign_here {
		draw_world_line(at(k + 1, 9, 0), at(k + 1, 9, 1.2), SIGN_LINE)
		sign := [4]V3{at(k + 1, 8.7, 1.2), at(k + 1, 9.3, 1.2), at(k + 1, 9.3, 2.0), at(k + 1, 8.7, 2.0)}
		draw_world_poly(sign[:], 1, SIGN_LINE)
		buf: [16]u8
		label(at(k + 1, 9, 2.6), fmt.bprintf(buf[:], "%d", mile), SIGN_LINE, 110)
	}
	for miles in ([3]f64{10, 5, 1}) {
		at_s := game.TRIP - miles * game.MILE
		if s0 < at_s && s1 >= at_s {draw_dock_sign(k + 1, int(miles))}
	}
}

draw_dock_sign :: proc(k: int, miles: int) {
	for u in ([2]f32{9, 13}) {draw_world_line(at(k, u, 0), at(k, u, 3), SIGN_LINE)}
	sign := [4]V3{at(k, 8, 3), at(k, 14, 3), at(k, 14, 5.6), at(k, 8, 5.6)}
	draw_world_poly(sign[:], 1, SIGN_LINE)
	buf: [24]u8
	label(at(k, 11, 4.7), "DOCK", SIGN_LINE, 110)
	label(at(k, 11, 3.5), fmt.bprintf(buf[:], "%d MI", miles), SIGN_LINE, 110)
}

draw_overpass :: proc(k0: int) {
	k1 := min(k0 + int(game.OVERPASS_DEPTH / SAMPLE), n_road - 1)
	draw_road_box(k0, k1, -16, -12.5, 0, 6.2, ROAD_LINE)
	draw_road_box(k0, k1, 12.5, 16, 0, 6.2, ROAD_LINE)
	draw_road_box(k0, k1, -18, 18, 6.2, 7.6, ROAD_LINE)
}

draw_warehouse :: proc(k0: int) {
	k1 := min(k0 + 10, n_road - 1)
	draw_road_box(k0, k1, -22, 22, 0, 9, ROAD_LINE)
	// The dock doors, one for each lane, and the boxes' new home.
	for lane in 0 ..< 2 {
		u := game.lane_centre(lane)
		door := [4]V3{at(k0, u - 1.6, 1.2), at(k0, u + 1.6, 1.2), at(k0, u + 1.6, 5.2), at(k0, u - 1.6, 5.2)}
		draw_world_poly(door[:], 1, SIGN_LINE)
		bumper := [4]V3{at(k0, u - 1.4, 0.9), at(k0, u + 1.4, 0.9), at(k0, u + 1.4, 1.2), at(k0, u - 1.4, 1.2)}
		draw_world_poly(bumper[:], 1, BOX_LINE)
	}
	label(at(k0, 0, 7.4), "WAREHOUSE", ROAD_LINE, 220)
}

draw_scene :: proc() {
	build_road()
	draw_sky()
	// Far to near.
	for k := n_road - 2; k >= 0; k -= 1 {
		draw_strip(k)
		s0, s1 := road[k].s, road[k + 1].s
		n := int(s0 / game.OVERPASS_EVERY)
		for i in n - 1 ..= n {
			o := game.overpass_at(i)
			if o >= s0 && o < s1 && o < game.TRIP - 2 * game.MILE {draw_overpass(k)}
		}
		dock := game.TRIP + 6
		if dock >= s0 && dock < s1 {draw_warehouse(k)}
	}
}

// --- The cab ---------------------------------------------------------------------------------

draw_cab :: proc() {
	g := &state
	// Windscreen pillars, the mirror and the dashboard.
	pillar_l := [8]f32{0, 0, 12, 0, 0, 120, 0, 120}
	pillar_r := [8]f32{W, 0, W - 12, 0, W, 120, W, 120}
	poly(&pillar_l[0], 4, BG, 1, CAB_LINE, false)
	poly(&pillar_r[0], 4, BG, 1, CAB_LINE, false)
	mirror := [8]f32{W / 2 - 26, 4, W / 2 + 26, 4, W / 2 + 24, 14, W / 2 - 24, 14}
	poly(&mirror[0], 4, BG, 1, CAB_LINE, false)
	dash := [10]f32{-2, H + 2, -2, DASH_TOP + 6, 40, DASH_TOP, W + 2, DASH_TOP, W + 2, H + 2}
	poly(&dash[0], 5, BG, 1, CAB_LINE, false)

	// The wheel turns with the road's curve and while changing lanes.
	k: f64
	for c in game.CURVES {k += c[0] * math.cos(g.dist / c[1] + c[2])}
	turn := f32(k) * 350
	if game.changing_lanes(g) {turn += 0.25 if game.lane_centre(g.lane) > g.lane_x else -0.25}
	cx, cy: f32 = 92, 206
	rx, ry: f32 = 52, 34
	ring: [64]f32
	for i in 0 ..< 32 {
		a := f32(i) * 2 * math.PI / 32
		ring[i * 2], ring[i * 2 + 1] = cx + math.cos(a) * rx, cy + math.sin(a) * ry
	}
	poly(&ring[0], 32, BG, 0, CAB_LINE, false)
	for spoke in ([3]f32{-math.PI / 2, math.PI / 6, math.PI * 5 / 6}) {
		a := spoke + turn
		line(cx, cy, cx + math.cos(a) * rx, cy + math.sin(a) * ry, CAB_LINE)
	}

	// Gauges.
	buf: [48]u8
	mph := int(g.speed / game.MPH + 0.5)
	draw_text(232, 184, fmt.bprintf(buf[:], "%d", mph), HILITE, 2, true)
	draw_text(232, 194, "MPH", DIM, 1, true)
	draw_text(282, 178, "CRUISE", DIM, 1, true)
	draw_text(282, 190, fmt.bprintf(buf[:], "%d", g.set_mph) if g.set_mph > 0 else "OFF", TEXT, 1, true)
	draw_text(172, 178, fmt.bprintf(buf[:], "%.1f MI", game.remaining(g) / game.MILE), TEXT, 1, true)
	draw_text(172, 190, "TO GO", DIM, 1, true)
	if game.changing_lanes(g) && math.mod(g.blink_t, game.BLINK_SECONDS) < game.BLINK_SECONDS / 2 {
		x: f32 = 196 if game.lane_centre(g.lane) > g.lane_x else 148
		draw_text(x, 170, ">" if x > 172 else "<", BOX_LINE, 1, true)
	}
	tbuf: [16]u8
	draw_text(W - 20, 26, clock(tbuf[:], g.elapsed), DIM, 1, true)
}

clock :: proc(buf: []u8, secs: f64) -> string {
	s := int(secs)
	return fmt.bprintf(buf, "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
}

fill_band :: proc(y, h: f32) {
	pts := [8]f32{0, y, W, y, W, y + h, 0, y + h}
	poly(&pts[0], 4, BG, 0.85, BG, false)
}

draw_hud :: proc() {
	g := &state
	buf: [64]u8
	tbuf: [16]u8
	switch g.phase {
	case .Title:
		fill_band(36, 104)
		draw_text(W / 2, 58, "DRIVE THE TRUCK", HILITE, 2, true)
		draw_text(W / 2, 74, fmt.bprintf(buf[:], "%d boxes. %d miles. An empty road. Real time.", game.BOXES, game.TRIP_MILES), TEXT, 1, true)
		if remote {
			draw_text(W / 2, 90, "Up/Down: cruise speed   Left/Right: change lanes", DIM, 1, true)
			draw_text(W / 2, 100, "Select: horn   Back: pull over", DIM, 1, true)
		} else {
			draw_text(W / 2, 90, "W/S or Up/Down: cruise speed", DIM, 1, true)
			draw_text(W / 2, 100, "A/D or Left/Right: change lanes   Space: horn", DIM, 1, true)
		}
		key := "Select" if remote else "Space"
		if g.dist > 0 {
			draw_text(W / 2, 116, fmt.bprintf(buf[:], "Mile %.1f of %d, %s on the road", g.dist / game.MILE, game.TRIP_MILES, clock(tbuf[:], g.elapsed)), TEXT, 1, true)
			draw_text(W / 2, 130, fmt.bprintf(buf[:], "Press %s to keep driving", key), HILITE, 1, true)
		} else {
			draw_text(W / 2, 124, fmt.bprintf(buf[:], "Press %s to start", key), HILITE, 1, true)
		}
	case .Drive:
		if g.dist < 1 && g.set_mph == 0 {
			draw_text(W / 2, 40, "Up to set the cruise speed" if remote else "W or Up to set the cruise speed", HILITE, 1, true)
		}
	case .Arrived:
		if g.arrived_t < game.CARD_DELAY {return}
		fill_band(46, 84)
		draw_text(W / 2, 68, "DELIVERED", HILITE, 2, true)
		draw_text(W / 2, 86, fmt.bprintf(buf[:], "%d boxes   %d miles   %s", game.BOXES, game.TRIP_MILES, clock(tbuf[:], g.elapsed)), TEXT, 1, true)
		draw_text(W / 2, 98, fmt.bprintf(buf[:], "Loads delivered: %d", g.trips + 1), DIM, 1, true)
		draw_text(W / 2, 116, "Press Select for the next load" if remote else "Press Space for the next load", HILITE, 1, true)
	}
}

draw :: proc() {
	clear_screen(BG)
	draw_scene()
	draw_cab()
	draw_hud()
}

// For the page's touch input: taps on the title and the delivery card are the action.
@(export)
driving :: proc "c" () -> b32 {return state.phase == .Drive}
