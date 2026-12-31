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
	// Leans everything drawn after it about the middle of the horizon; 0 puts it back.
	tilt :: proc(angle: f32) ---
	// Keeps what is drawn after it inside a rectangle, until unclip.
	clip :: proc(x, y, w, h: f32) ---
	unclip :: proc() ---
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
GROUND :: 60.0 // the ground's grid either side
GROUND_FAR :: 260.0 // the ground itself, which hides what is behind a crest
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
focal: f32 // the windscreen's

// The eye that is drawing: the driver's through the windscreen, or one of the mirrors.
View :: struct {
	pos:                  V3,
	yaw_cos, yaw_sin:     f32,
	pitch_cos, pitch_sin: f32,
	focal, cx, cy:        f32,
	flip:                 f32, // -1 in a mirror
}
view: View

// Where the yard's corner is, in the frame being drawn, and which way the yard faces.
yard_pos: V3
yard_h: f32
mirrors_out: f32 // 0 out of sight, 1 up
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
	yard_table()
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
	mirrors_out = 1 if state.phase == .Drive && game.backing(&state) else 0
	draw()
}

// QA: put the truck metres short of where it stops to back in (negative: that far into backing), at its set speed.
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
	want_mirrors := state.phase == .Drive && game.backing(&state)
	mirrors_out = game.toward(mirrors_out, 1 if want_mirrors else 0, f32(min(dt, 0.1)) * 1.5)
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
	end := min(s_cam + VIEW, game.YARD)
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
	last := road[n_road - 1]
	yard_pos, yard_h = {last.x, last.y, last.z}, last.h
	look({state.lane_x, f32(game.elevation(s_cam)) + EYE + state.heave, 0}, 0)
}

look :: proc(pos: V3, yaw: f32) {
	pitch := f32(LOOK_DOWN_DEG) * math.PI / 180 - f32(math.atan(game.grade(state.dist))) - state.pitch
	view = {pos, math.cos(yaw), math.sin(yaw), math.cos(pitch), math.sin(pitch), focal, W / 2, HORIZON, 1}
}

// A point u metres right of the centreline and v up, at road sample k.
at :: proc(k: int, u, v: f32) -> V3 {
	r := road[k]
	return {r.x + math.cos(r.h) * u, r.y + v, r.z - math.sin(r.h) * u}
}

// The same, moved along metres down the road from sample k.
at_along :: proc(k: int, u, v, along: f32) -> V3 {
	r := road[k]
	return at(k, u, v) + {math.sin(r.h) * along, 0, math.cos(r.h) * along}
}

// A point in the yard: x right, y up, z on from the end of the road.
in_yard :: proc(x, y, z: f32) -> V3 {
	c, s := math.cos(yard_h), math.sin(yard_h)
	return yard_pos + {c * x + s * z, y, c * z - s * x}
}

to_cam :: proc(p: V3) -> V3 {
	d := p - view.pos
	x := d.x * view.yaw_cos - d.z * view.yaw_sin
	z := d.x * view.yaw_sin + d.z * view.yaw_cos
	return {x, d.y * view.pitch_cos + z * view.pitch_sin, z * view.pitch_cos - d.y * view.pitch_sin}
}

project :: proc(c: V3) -> (x, y: f32) {
	return view.cx + view.flip * c.x / c.z * view.focal, view.cy - c.y / c.z * view.focal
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
	for i in 0 ..< 8 {
		corners[i] = at(k0 if i & 4 == 0 else k1, u0 if i & 1 == 0 else u1, v0 if i & 2 == 0 else v1)
	}
	draw_box(corners, rgb)
}

draw_box :: proc(points: [8]V3, rgb: u32) {
	corners: [8]V3
	centre: V3
	for p, i in points {
		corners[i] = to_cam(p)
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

// Letters painted on things, as strokes on a grid 2 wide and 4 high: each pair of digits is a point, a space
// lifts the pen.
strokes :: proc(ch: rune) -> string {
	switch ch {
	case '0', 'O': return "0020240400"
	case '1', 'I': return "1014"
	case '2': return "042422020020"
	case '3': return "04242000 0222"
	case '4': return "040222 2420"
	case '5', 'S': return "240402222000"
	case '6': return "240400202202"
	case '7': return "042410"
	case '8': return "0020240400 0222"
	case '9': return "220204242000"
	case 'A': return "0003142320 0222"
	case 'C': return "24040020"
	case 'D': return "000414232110" + "00"
	case 'E': return "24040020 0222"
	case 'H': return "0004 2024 0222"
	case 'K': return "0004 240220"
	case 'L': return "040020"
	case 'M': return "0004122420"
	case 'R': return "0004242202 1220"
	case 'U': return "04002024"
	case 'W': return "0400122024"
	}
	return ""
}

// Painted text, centred on p at its foot, running along right (a metre long) and high metres tall. Left out when it
// would be too small to read.
paint :: proc(p, right: V3, high: f32, text: string, rgb: u32) {
	c := to_cam(p)
	if c.z < NEAR || high * view.focal / c.z < 4 {return}
	unit := high / 4
	x := -(f32(len(text)) * 3 - 1) / 2
	for ch in text {
		pts := strokes(ch)
		was: V3
		down := false
		for i := 0; i < len(pts); {
			if pts[i] == ' ' {
				down = false
				i += 1
				continue
			}
			q := p + right * ((x + f32(pts[i] - '0')) * unit) + {0, f32(pts[i + 1] - '0') * unit, 0}
			if down {draw_world_line(was, q, rgb)}
			was, down = q, true
			i += 2
		}
		x += 3
	}
}

crosses :: proc(s0, s1, every: f64) -> bool {
	return math.floor(s1 / every) > math.floor(s0 / every)
}

// --- The scene -------------------------------------------------------------------------------

draw_sky :: proc() {
	h_cam := f32(game.heading(state.dist)) + math.atan2(view.yaw_sin, view.yaw_cos)
	horizon_at :: proc(elev: f32) -> f32 {
		e := elev + math.asin(view.pitch_sin)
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
	g := [4]V3{at(k, -GROUND_FAR, 0), at(k, GROUND_FAR, 0), at(k + 1, GROUND_FAR, 0), at(k + 1, -GROUND_FAR, 0)}
	draw_world_poly(g[:], 1, BG) // hides whatever is beyond a crest
	for u in ([4]f32{ROAD_L, ROAD_R, SHOULDER_L, SHOULDER_R}) {
		draw_world_line(at(k, u, 0), at(k + 1, u, 0), EDGE_LINE if u == ROAD_L || u == ROAD_R else GROUND_LINE)
	}
	if math.mod(s0, DASH_EVERY) < DASH - 0.01 {draw_world_line(at(k, 0, 0), at(k + 1, 0, 0), ROAD_LINE)}
	// A grid on the ground either side, like the warehouse floor.
	for u in ([4]f32{-40, -20, 20, 40}) {draw_world_line(at(k, u, 0), at(k + 1, u, 0), GROUND_LINE)}
	if crosses(s0 - 0.01, s1 - 0.01, GRID_EVERY) {
		draw_world_line(at(k + 1, -GROUND, 0), at(k + 1, SHOULDER_L - 3, 0), GROUND_LINE)
		draw_world_line(at(k + 1, SHOULDER_R + 3, 0), at(k + 1, GROUND, 0), GROUND_LINE)
	}
	// Roadside: reflector posts, mile markers, the dock signs.
	if s1 < game.YARD - 30 && crosses(s0, s1, POST_EVERY) {
		draw_world_line(at(k + 1, 8, 0), at(k + 1, 8, 1.1), POST_LINE)
		draw_world_line(at(k + 1, -6.5, 0), at(k + 1, -6.5, 1.1), POST_LINE)
	}
	mile := int(s1 / game.MILE)
	left := game.TRIP_MILES - mile
	dock_sign_here := left == 1 || left == 5 || left == 10
	if crosses(s0, s1, game.MILE) && s1 < game.TRIP - 100 && !dock_sign_here {
		draw_mile_sign(k + 1, mile)
	}
	for miles in ([3]f64{10, 5, 1}) {
		at_s := game.TRIP - miles * game.MILE
		if s0 < at_s && s1 >= at_s {draw_dock_sign(k + 1, int(miles))}
	}
}

across :: proc(k: int) -> V3 {return at(k, 1, 0) - at(k, 0, 0)}

panel :: proc(k: int, u0, u1, v0, v1: f32, rgb: u32) {
	sign := [4]V3{at(k, u0, v0), at(k, u1, v0), at(k, u1, v1), at(k, u0, v1)}
	draw_world_poly(sign[:], 1, rgb)
}

// An upright panel on a post, like the real ones: MILE over the number.
draw_mile_sign :: proc(k: int, mile: int) {
	draw_world_line(at(k, 9.4, 0), at(k, 9.4, 1.4), SIGN_LINE)
	panel(k, 8.2, 10.6, 1.4, 4.0, SIGN_LINE)
	buf: [16]u8
	paint(at(k, 9.4, 3.15), across(k), 0.55, "MILE", SIGN_LINE)
	paint(at(k, 9.4, 1.7), across(k), 1.1, fmt.bprintf(buf[:], "%d", mile), HILITE)
}

draw_dock_sign :: proc(k: int, miles: int) {
	for u in ([2]f32{9, 13}) {draw_world_line(at(k, u, 0), at(k, u, 3), SIGN_LINE)}
	panel(k, 8, 14, 3, 6.4, SIGN_LINE)
	buf: [24]u8
	paint(at(k, 11, 4.9), across(k), 1.1, "DOCK", SIGN_LINE)
	paint(at(k, 11, 3.4), across(k), 1.1, fmt.bprintf(buf[:], "%d MI", miles), HILITE)
}

// The road over the top comes up one bank, crosses, and goes down the other to the level of the ground.
DECK_EDGE :: 16.0
DECK_HIGH :: 7.0
RAIL :: 0.7
BANK :: 100.0 // metres from the bridge to where the crossing road is level again
BANK_STEPS :: 10
BANK_SLOPE :: 1.7 // metres out for each metre up

bank_high :: proc(i: int) -> f32 {
	t := f32(i) / BANK_STEPS
	return DECK_HIGH * (1 - t * t * (3 - 2 * t))
}

draw_overpass :: proc(k0: int) {
	k1 := min(k0 + int(game.OVERPASS_DEPTH / SAMPLE), n_road - 1)
	for side in ([2]f32{-1, 1}) {
		// The crossing road, away over the flat.
		for k in ([2]int{k1, k0}) {
			draw_world_line(at(k, side * (DECK_EDGE + BANK), 0), at(k, side * GROUND_FAR, 0), ROAD_LINE)
		}
		// The bank, farthest first: its near slope, the road's edge along the top, and the rail and its posts.
		for i := BANK_STEPS - 1; i >= 0; i -= 1 {
			u0 := side * (DECK_EDGE + BANK * f32(i) / BANK_STEPS)
			u1 := side * (DECK_EDGE + BANK * f32(i + 1) / BANK_STEPS)
			h0, h1 := bank_high(i), bank_high(i + 1)
			slope := [4]V3{at(k0, u0, h0), at(k0, u1, h1), at_along(k0, u1, 0, -h1 * BANK_SLOPE), at_along(k0, u0, 0, -h0 * BANK_SLOPE)}
			draw_world_poly(slope[:], 1, POST_LINE)
			draw_world_line(at(k0, u0, h0), at(k0, u1, h1), ROAD_LINE)
			draw_world_line(at(k0, u0, h0 + RAIL), at(k0, u1, h1 + RAIL), ROAD_LINE)
			draw_world_line(at(k0, u1, h1), at(k0, u1, h1 + RAIL), ROAD_LINE)
		}
		// Where the bank ends, beside the highway.
		end := [3]V3{at(k0, side * DECK_EDGE, DECK_HIGH), at(k0, side * DECK_EDGE, 0), at_along(k0, side * DECK_EDGE, 0, -DECK_HIGH * BANK_SLOPE)}
		draw_world_poly(end[:], 1, POST_LINE)
	}
	draw_road_box(k0, k1, -DECK_EDGE, -12.5, 0, 6.2, ROAD_LINE)
	draw_road_box(k0, k1, 12.5, DECK_EDGE, 0, 6.2, ROAD_LINE)
	draw_road_box(k0, k1, -DECK_EDGE, DECK_EDGE, 6.2, DECK_HIGH + RAIL, ROAD_LINE)
}

// --- The yard --------------------------------------------------------------------------------

WALL_HIGH :: 9.0
WALL_DEEP :: 34.0
DOOR_EVERY :: 5.0
DOORS :: 9 // the middle one is the truck's
WALL_LONG :: DOORS * DOOR_EVERY + 6
FENCE_X :: 58.0
FENCE_Z :: 96.0
dock_x, dock_z: f32

yard_table :: proc() {
	x, z := game.dock_at()
	dock_x, dock_z = f32(x), f32(z)
}

yard_line :: proc(x0, z0, x1, z1: f32, rgb: u32, high: f32 = 0) {
	draw_world_line(in_yard(x0, high, z0), in_yard(x1, high, z1), rgb)
}

draw_fence :: proc(x0, z0, x1, z1: f32) {
	n := int(max(abs(x1 - x0), abs(z1 - z0)) / 6)
	yard_line(x0, z0, x1, z1, POST_LINE, 2.2)
	yard_line(x0, z0, x1, z1, POST_LINE, 1.1)
	for i in 0 ..= n {
		t := f32(i) / f32(n)
		x, z := x0 + (x1 - x0) * t, z0 + (z1 - z0) * t
		draw_world_line(in_yard(x, 0, z), in_yard(x, 2.2, z), POST_LINE)
	}
}

// A box in the yard: along its heading from a0 to a1, across from c0 to c1, up from v0 to v1.
draw_yard_box :: proc(x, z, yaw, a0, a1, c0, c1, v0, v1: f32, rgb: u32) {
	c, s := math.cos(yaw), math.sin(yaw)
	corners: [8]V3
	for i in 0 ..< 8 {
		u := c0 if i & 1 == 0 else c1
		v := v0 if i & 2 == 0 else v1
		a := a0 if i & 4 == 0 else a1
		corners[i] = in_yard(x + s * a + c * u, v, z + c * a - s * u)
	}
	draw_box(corners, rgb)
}

draw_yard :: proc() {
	z0, z1 := dock_z - WALL_LONG / 2, dock_z + WALL_LONG / 2
	// The ground's grid, and the fence round it with a gap for the road.
	for x := dock_x; x <= FENCE_X; x += 8 {yard_line(x, 0, x, FENCE_Z, GROUND_LINE)}
	for z := f32(0); z <= FENCE_Z; z += 8 {yard_line(dock_x, z, FENCE_X, z, GROUND_LINE)}
	draw_fence(dock_x, FENCE_Z, FENCE_X, FENCE_Z)
	draw_fence(FENCE_X, 0, FENCE_X, FENCE_Z)
	draw_fence(12, 0, FENCE_X, 0)
	draw_fence(dock_x, 0, -10, 0)

	draw_yard_box(dock_x, dock_z, 0, -WALL_LONG / 2, WALL_LONG / 2, -WALL_DEEP, 0, 0, WALL_HIGH, ROAD_LINE)
	if state.dist < game.YARD { // the end wall, which only the road sees
		paint(in_yard(dock_x - WALL_DEEP / 2, 2.8, z0), in_yard(1, 0, 0) - in_yard(0, 0, 0), 4, "WAREHOUSE", ROAD_LINE)
	}
	if state.dist < game.YARD - 70 {return} // the doors are edge on, and only a smear
	along := in_yard(0, 0, 1) - in_yard(0, 0, 0)
	paint(in_yard(dock_x, 7.3, (z0 + dock_z) / 2), along, 1.2, "WAREHOUSE", ROAD_LINE)
	paint(in_yard(dock_x, 7.3, (z1 + dock_z) / 2), along, 1.2, "WAREHOUSE", ROAD_LINE)
	buf: [8]u8
	for i in 0 ..< DOORS {
		z := dock_z + f32(i - DOORS / 2) * DOOR_EVERY
		ours := i == DOORS / 2
		wall_panel(z, 1.4, 1.2, 4.2, SIGN_LINE if ours else ROAD_LINE)
		wall_panel(z, 1.3, 0.8, 1.2, BOX_LINE if ours else POST_LINE)
		paint(in_yard(dock_x, 4.6, z), along, 1.0, fmt.bprintf(buf[:], "%d", i + 1), HILITE if ours else ROAD_LINE)
		// The bay's lines on the ground.
		if ours {
			for side in ([2]f32{-1.8, 1.8}) {yard_line(dock_x, z + side, dock_x + 17, z + side, BOX_LINE)}
		}
	}
}

wall_panel :: proc(z, half, v0, v1: f32, rgb: u32) {
	pts := [4]V3{in_yard(dock_x, v0, z - half), in_yard(dock_x, v0, z + half), in_yard(dock_x, v1, z + half), in_yard(dock_x, v1, z - half)}
	draw_world_poly(pts[:], 1, rgb)
}

// The road back the way the truck came, for the mirrors.
draw_road_behind :: proc() {
	for u in ([4]f32{ROAD_L, ROAD_R, SHOULDER_L, SHOULDER_R}) {
		yard_line(u, -90, u, 0, EDGE_LINE if u == ROAD_L || u == ROAD_R else GROUND_LINE)
	}
	for z := f32(-90); z < 0; z += DASH_EVERY {yard_line(0, z, 0, z + DASH, ROAD_LINE)}
}

draw_trailer :: proc(p: game.Pose) {
	x, z, yaw := f32(p.x), f32(p.z), f32(p.trailer)
	for axle in ([2]f32{-0.65, 0.65}) {
		a := f32(-game.TRAILER_WHEELS) + axle
		draw_yard_box(x, z, yaw, a - 0.5, a + 0.5, -1.25, 1.25, 0, 1.0, CAB_LINE)
	}
	draw_yard_box(x, z, yaw, -game.TRAILER_BACK, game.TRAILER_FRONT, -1.3, 1.3, 1.15, 4.1, CAB_LINE)
}

MIRROR_W :: 76
MIRROR_H :: 104
MIRROR_Y :: 34

// The two big door mirrors, which come up when it is time to go backwards.
draw_mirrors :: proc() {
	if mirrors_out <= 0 {return}
	p := game.yard_pose(state.dist)
	yaw := f32(p.yaw)
	c, s := math.cos(yaw), math.sin(yaw)
	for side in ([2]f32{-1, 1}) {
		slid := (1 - mirrors_out) * (MIRROR_W + 20)
		x := 14 - slid if side < 0 else W - 14 - MIRROR_W + slid
		clip(x, MIRROR_Y, MIRROR_W, MIRROR_H)
		glass := [8]f32{x, MIRROR_Y, x + MIRROR_W, MIRROR_Y, x + MIRROR_W, MIRROR_Y + MIRROR_H, x, MIRROR_Y + MIRROR_H}
		poly(&glass[0], 4, BG, 1, BG, false)
		ahead, out := f32(game.CAB_AHEAD) + 0.6, side * 1.75
		back := yaw + math.PI - side * 0.20
		down: f32 = 0.10
		view = {
			{f32(p.x) + s * ahead + c * out, yard_pos.y + 2.5 + state.heave, f32(p.z) + c * ahead - s * out},
			math.cos(back), math.sin(back), math.cos(down), math.sin(down),
			88, x + MIRROR_W / 2, MIRROR_Y + 40, -1,
		}
		draw_yard()
		draw_road_behind()
		draw_trailer(p)
		poly(&glass[0], 4, BG, 0, CAB_LINE, false)
		unclip()
		poly(&glass[0], 4, BG, 0, CAB_LINE, false)
	}
}

draw_scene :: proc() {
	if state.dist >= game.YARD {
		p := game.yard_pose(state.dist)
		yaw := f32(p.yaw)
		yard_pos, yard_h = {0, f32(game.elevation(state.dist)), 0}, 0
		ahead := f32(game.CAB_AHEAD)
		look({f32(p.x) + math.sin(yaw) * ahead, yard_pos.y + EYE + state.heave, f32(p.z) + math.cos(yaw) * ahead}, yaw)
		draw_sky()
		draw_yard()
		return
	}
	build_road()
	draw_sky()
	if road[n_road - 1].s >= game.YARD {draw_yard()}
	// Far to near.
	BANK_TOE :: 4 // samples the slope reaches out: DECK_HIGH * BANK_SLOPE is just under 12 m
	over := -1
	for k := n_road - 2; k >= 0; k -= 1 {
		draw_strip(k)
		s0, s1 := road[k].s, road[k + 1].s
		n := int(s0 / game.OVERPASS_EVERY)
		for i in n - 1 ..= n {
			o := game.overpass_at(i)
			if o >= s0 && o < s1 && o < game.TRIP - 2 * game.MILE {over = k}
		}
		// Drawn once the ground under its banks has been, since they come out this way.
		if over >= 0 && k == max(over - BANK_TOE, 0) {
			draw_overpass(over)
			over = -1
		}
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
	turn := f32(game.steering(g.dist)) * (350 if g.dist < game.TURN_IN else 60) + g.lane_v * 0.2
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
	back := game.backing(g) && g.phase != .Title
	draw_text(282, 178, "REVERSE" if back else "CRUISE", BOX_LINE if back else DIM, 1, true)
	draw_text(282, 190, fmt.bprintf(buf[:], "%d", g.set_mph) if g.set_mph > 0 else "OFF", TEXT, 1, true)
	if back {
		draw_text(172, 178, fmt.bprintf(buf[:], "%d FT", int(game.to_dock(g) / 0.3048 + 0.5)), TEXT, 1, true)
		draw_text(172, 190, "TO THE DOCK", DIM, 1, true)
	} else {
		draw_text(172, 178, fmt.bprintf(buf[:], "%.1f MI", game.remaining(g) / game.MILE), TEXT, 1, true)
		draw_text(172, 190, "TO GO", DIM, 1, true)
	}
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
			draw_text(W / 2, 116, fmt.bprintf(buf[:], "Mile %.1f of %d, %s on the road", min(g.dist, game.TRIP) / game.MILE, game.TRIP_MILES, clock(tbuf[:], g.elapsed)), TEXT, 1, true)
			draw_text(W / 2, 130, fmt.bprintf(buf[:], "Press %s to keep driving", key), HILITE, 1, true)
		} else {
			draw_text(W / 2, 124, fmt.bprintf(buf[:], "Press %s to start", key), HILITE, 1, true)
		}
	case .Drive:
		if g.dist < 1 && g.set_mph == 0 {
			draw_text(W / 2, 40, "Up to set the cruise speed" if remote else "W or Up to set the cruise speed", HILITE, 1, true)
		}
		if game.backing(g) && g.set_mph == 0 && g.speed == 0 {
			draw_text(W / 2, 40, "Down to back" if remote else "S or Down to back", HILITE, 1, true)
			draw_text(W / 2, 50, "into the dock", HILITE, 1, true)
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
	tilt(-state.roll)
	draw_scene()
	tilt(0)
	draw_mirrors()
	draw_cab()
	draw_hud()
}

// For the page's touch input: taps on the title and the delivery card are the action.
@(export)
driving :: proc "c" () -> b32 {return state.phase == .Drive}
