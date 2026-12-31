#+build !js
package game

import "core:math"
import "core:testing"

drive_for :: proc(g: ^Game, secs: f32) {
	for _ in 0 ..< int(secs * 60 + 0.5) {update(g, 1.0 / 60)}
}

@(test)
title_waits_for_action :: proc(t: ^testing.T) {
	g := new_game()
	press(&g, .Faster)
	testing.expect_value(t, g.set_mph, 0)
	press(&g, .Action)
	testing.expect_value(t, g.phase, Phase.Drive)
}

@(test)
cruise_steps_and_governor :: proc(t: ^testing.T) {
	g := new_game()
	g.phase = .Drive
	for _ in 0 ..< 20 {press(&g, .Faster)}
	testing.expect_value(t, g.set_mph, MAX_MPH)
	for _ in 0 ..< 20 {press(&g, .Slower)}
	testing.expect_value(t, g.set_mph, 0)
}

@(test)
speeds_up_slowly_and_holds :: proc(t: ^testing.T) {
	g := new_game()
	g.phase = .Drive
	for _ in 0 ..< 12 {press(&g, .Faster)} // 60
	drive_for(&g, 10)
	testing.expect(t, g.speed < 60 * MPH * 0.5, "a loaded truck is slow off the line")
	drive_for(&g, 60)
	testing.expect(t, abs(g.speed - 60 * MPH) < 0.01, "holds the cruise speed")
}

@(test)
real_time_an_hour_at_sixty_is_sixty_miles :: proc(t: ^testing.T) {
	g := new_game()
	g.phase = .Drive
	g.speed = 60 * MPH
	g.set_mph = 60
	drive_for(&g, 3600)
	miles := g.dist / MILE
	testing.expectf(t, abs(miles - 60) < 0.1, "drove %v miles", miles)
	testing.expectf(t, abs(g.elapsed - 3600) < 0.1, "clock %v", g.elapsed)
}

@(test)
lane_change_needs_motion :: proc(t: ^testing.T) {
	g := new_game()
	g.phase = .Drive
	press(&g, .Lane_Left)
	testing.expect_value(t, g.lane, 1)
	g.speed, g.set_mph = 20, 45
	press(&g, .Lane_Left)
	testing.expect_value(t, g.lane, 0)
	drive_for(&g, 1)
	testing.expect(t, changing_lanes(&g))
	drive_for(&g, 5)
	testing.expect_value(t, g.lane_x, lane_centre(0))
}

// Sets the speed in reverse and rides it to the dock.
back_in :: proc(t: ^testing.T, g: ^Game) {
	for _ in 0 ..< 9 {press(g, .Slower)}
	testing.expect_value(t, g.set_mph, BACK_MPH)
	for i := 0; i < 60 * 300 && g.phase == .Drive; i += 1 {update(g, 1.0 / 60)}
}

@(test)
stops_past_the_door_then_backs_in :: proc(t: ^testing.T) {
	g := new_game()
	g.phase = .Drive
	g.dist = TRIP - 2 * MILE
	g.lane, g.lane_x = 0, lane_centre(0)
	g.speed, g.set_mph = MAX_MPH * MPH, MAX_MPH
	for i := 0; i < 60 * 600 && !backing(&g); i += 1 {
		update(&g, 1.0 / 60)
		testing.expect(t, g.dist <= TRIP, "never past the stopping place")
		if g.dist >= YARD {testing.expect_value(t, g.lane_x, lane_centre(1))}
		if g.dist >= TURN_IN {testing.expect(t, g.speed <= YARD_SPEED + 0.05, "walks through the yard")}
	}
	testing.expect(t, backing(&g))
	testing.expect_value(t, g.phase, Phase.Drive)
	drive_for(&g, 30)
	testing.expect_value(t, g.dist, TRIP) // waits for the driver
	press(&g, .Faster) // the wrong way: there is no more forward
	testing.expect_value(t, g.set_mph, 0)
	back_in(t, &g)
	testing.expect_value(t, g.phase, Phase.Arrived)
	testing.expect_value(t, g.dist, DONE)
	press(&g, .Action) // too soon: the card is not up yet
	testing.expect_value(t, g.phase, Phase.Arrived)
	drive_for(&g, CARD_DELAY + 0.1)
	press(&g, .Action)
	testing.expect_value(t, g.phase, Phase.Drive)
	testing.expect_value(t, g.trips, 1)
	testing.expect_value(t, g.dist, 0)
}

@(test)
can_stop_while_backing :: proc(t: ^testing.T) {
	g := new_game()
	load(&g, TRIP, 100, 0)
	press(&g, .Action)
	press(&g, .Slower)
	press(&g, .Slower)
	drive_for(&g, 10)
	testing.expect(t, g.speed > 0)
	press(&g, .Faster)
	press(&g, .Faster)
	drive_for(&g, 5)
	testing.expect_value(t, g.speed, 0)
	testing.expect(t, g.dist > TRIP && g.dist < DONE)
	load(&g, g.dist, g.elapsed, g.trips) // and a save made here comes back here
	testing.expect(t, g.dist > TRIP && g.dist < DONE)
	testing.expect_value(t, g.trips, 0)
}

@(test)
the_yard_path_joins_up :: proc(t: ^testing.T) {
	was := yard_pose(YARD)
	for d := YARD + 0.05; d <= DONE; d += 0.05 {
		p := yard_pose(d)
		moved := math.hypot(p.x - was.x, p.z - was.z)
		ok := moved < 0.06 && abs(p.yaw - was.yaw) < 0.01 && abs(p.trailer - was.trailer) < 0.01
		if !testing.expectf(t, ok, "jump at %v: %v then %v", d - YARD, was, p) {return}
		if !testing.expectf(t, abs(p.yaw - p.trailer) < 1.0, "jackknifed at %v: %v", d - YARD, p) {return}
		was = p
	}
	testing.expect(t, abs(was.yaw - math.PI / 2) < 1e-6 && abs(was.trailer - math.PI / 2) < 1e-6, "square to the dock")
	x, _ := dock_at()
	testing.expectf(t, x < -2 * LANE_W, "the warehouse at %v is clear of the road", x)
}

// The ride is firmer than the car's in Drive the Car the Wrong Way: a knock overshoots by about a tenth.
@(test)
springs_settle :: proc(t: ^testing.T) {
	g := new_game()
	g.phase = .Arrived
	g.heave = 0.1
	low: f32
	for _ in 0 ..< 120 {
		update(&g, 1.0 / 60)
		low = min(low, g.heave)
	}
	testing.expectf(t, low < -0.004 && low > -0.02, "overshot to %v", low)
	testing.expectf(t, abs(g.heave) < 0.002, "still moving after two seconds: %v", g.heave)
}

@(test)
the_ride_moves_but_not_much :: proc(t: ^testing.T) {
	g := new_game()
	g.phase = .Drive
	g.speed, g.set_mph = MAX_MPH * MPH, MAX_MPH
	most: f32
	for _ in 0 ..< 60 * 120 {
		update(&g, 1.0 / 60)
		most = max(most, abs(g.heave))
	}
	testing.expectf(t, most > 0.004 && most < 0.06, "heave of %v m", most)
}

@(test)
whole_trip_scripted :: proc(t: ^testing.T) {
	g := new_game()
	press(&g, .Action)
	for _ in 0 ..< 13 {press(&g, .Faster)}
	frames := 0
	for !backing(&g) && frames < 60 * 3600 * 8 {
		update(&g, 1.0 / 60)
		frames += 1
	}
	back_in(t, &g)
	testing.expect_value(t, g.phase, Phase.Arrived)
	hours := g.elapsed / 3600
	testing.expectf(t, hours > 6.1 && hours < 6.3, "400 miles at 65 took %v hours", hours)
}

@(test)
save_and_restore :: proc(t: ^testing.T) {
	g := new_game()
	load(&g, 12345, 678, 3)
	testing.expect_value(t, g.dist, 12345)
	testing.expect_value(t, g.trips, 3)
	testing.expect_value(t, g.speed, 0)
	testing.expect_value(t, g.phase, Phase.Title)
}

@(test)
road_is_gentle :: proc(t: ^testing.T) {
	for s := 0.0; s < YARD; s += 25 {
		k := curvature(s)
		if !testing.expectf(t, abs(k) <= 0.0011, "curve too tight at %v", s) {return}
		if !testing.expectf(t, abs(grade(s)) <= 0.035, "too steep at %v", s) {return}
	}
	testing.expect(t, abs((heading(10) - heading(0)) / 10) < 0.0011)
}

@(test)
saved_at_the_dock_counts_the_load :: proc(t: ^testing.T) {
	g := new_game()
	load(&g, DONE, 22000, 2)
	testing.expect_value(t, g.trips, 3)
	testing.expect_value(t, g.dist, 0)
	testing.expect_value(t, g.phase, Phase.Title)
}
