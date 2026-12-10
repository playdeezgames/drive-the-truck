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
	drive_for(&g, 3)
	testing.expect_value(t, g.lane_x, lane_centre(0))
}

@(test)
stops_at_the_dock_without_overshooting :: proc(t: ^testing.T) {
	g := new_game()
	g.phase = .Drive
	g.dist = TRIP - 2 * MILE
	g.speed, g.set_mph = MAX_MPH * MPH, MAX_MPH
	for i := 0; i < 60 * 600 && g.phase == .Drive; i += 1 {
		update(&g, 1.0 / 60)
		testing.expect(t, g.dist <= TRIP, "never past the dock")
	}
	testing.expect_value(t, g.phase, Phase.Arrived)
	testing.expect_value(t, g.dist, TRIP)
	press(&g, .Action) // too soon: the card is not up yet
	testing.expect_value(t, g.phase, Phase.Arrived)
	drive_for(&g, CARD_DELAY + 0.1)
	press(&g, .Action)
	testing.expect_value(t, g.phase, Phase.Drive)
	testing.expect_value(t, g.trips, 1)
	testing.expect_value(t, g.dist, 0)
}

@(test)
whole_trip_scripted :: proc(t: ^testing.T) {
	g := new_game()
	press(&g, .Action)
	for _ in 0 ..< 13 {press(&g, .Faster)}
	frames := 0
	for g.phase == .Drive && frames < 60 * 3600 * 8 {
		update(&g, 1.0 / 60)
		frames += 1
	}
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
	for s := 0.0; s < TRIP; s += 50 {
		k: f64
		for c in CURVES {k += c[0] * math.cos(s / c[1] + c[2])}
		if !testing.expectf(t, abs(k) <= 0.0011, "curve too tight at %v", s) {return}
		if !testing.expectf(t, abs(grade(s)) <= 0.035, "too steep at %v", s) {return}
	}
	testing.expect(t, abs((heading(10) - heading(0)) / 10) < 0.0011)
}

@(test)
saved_at_the_dock_counts_the_load :: proc(t: ^testing.T) {
	g := new_game()
	load(&g, TRIP, 22000, 2)
	testing.expect_value(t, g.trips, 3)
	testing.expect_value(t, g.dist, 0)
	testing.expect_value(t, g.phase, Phase.Title)
}
