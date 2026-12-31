# Drive the Truck: design record

## The user's decisions (December 10, 2026)

- The third box game: "we have a game about putting boxes into boxes. we have a game about putting boxes
  into a truck. next we need a game about driving a truck a long distance."
- The look: "i like the wireframe aesthetic of load the truck, so i'm leaning towards that."
- "boring, real time, empty road, ends at the dock."

## First playable (December 10, 2026; provisional choices, confirm with the user)

- "Drive the Truck" is a working name.
- First person from the cab: green vector lines on black, hidden lines removed by drawing filled ground
  strips far to near, the cab (pillars, mirror, dashboard, wheel) in cyan like Load the Truck's truck.
- One trip is 400 miles of empty divided highway, two lanes your way. At the 65 mph governor that is about
  6 hours 10 minutes of real time. The clock counts only while the page is running; a hidden tab stops the
  truck's progress (no catching up).
- Controls: Up/Down (W/S) step the cruise speed by 5 mph, 0 to 65; Left/Right (A/D) change lanes (only
  while moving, about 3 seconds, with a ticking turn signal); Space is the horn. Gamepad: d-pad or stick
  and A. Touch: left or right quarter for lanes, middle top faster, middle bottom slower.
- The truck accelerates at 0.6 m/s² (about 50 s to 65) and eases down at 1.5 m/s². The road steers
  itself: curves and hills are closed-form sums of sines (gentle: radius at least about 900 m, grade under
  3.5%). Nothing can go wrong and nothing happens.
- Roadside: reflector posts every 48 m, numbered mile markers, an overpass every few miles, a ground grid,
  distant hills and stars fixed to the compass. Signs at 10, 5 and 1 mile: "DOCK n MI".
- The end: in the last stretch the truck caps its own speed so it rolls to a gentle stop at the dock
  (warehouse with a door per lane). Air-brake hiss, a chime, then a card: 24 boxes (Load the Truck's load),
  400 miles, the time, loads delivered. Space starts the next identical trip.
- Saves distance, elapsed time and loads delivered in `localStorage` every 2 seconds and when the page is
  hidden or closed. A restored trip starts parked (cruise off) at the saved mile.
- Sounds: an engine drone that follows the speed, a click for the cruise setting, the turn signal, horn,
  hiss, chime. No music.

## The user's findings (December 31, 2026)

"it needs a suspension, but not as bouncy as the one in drive the car the wrong way", "the mile signs look weird", "the
overpasses don't have any way for a supposed car to drive onto or off of them", and "when arriving at the destination, an
actual truck has to back in to the dock, and this game should do that". What was done; the details are provisional:

- **Suspension:** the cab rides on firm springs (damping 0.6 against the car's 0.28), so a knock is over in about one sway.
  It moves with an uneven surface, squats and dives a little, and leans in bends and lane changes. No bumps or thumps.
- **Lane changes** ease in and out (about four seconds), and a stopped truck no longer slides sideways.
- **Mile signs:** an upright panel on a post, MILE over the number, painted on the panel so it grows as it nears. The dock
  signs and the warehouse are lettered the same way.
- **Overpasses:** the crossing road comes up a long bank on one side and goes down one on the other, with a rail, to a road
  at ground level. It does not join the highway: there are no slip roads.
- **Backing in** (replaces the automatic stop at the dock): the road ends in a flat, fenced yard with the warehouse on the
  left, nine doors, the truck's in the middle with yellow lines. In the last 350 m the truck keeps right. It walks through
  the yard, rolls past its door, swings right and stops: that is mile 400. Two door mirrors come up, and Down (S) backs it
  in at 1 to 3 mph; Up slows or stops it. It steers itself, as it does on the road, eases onto the bumpers, and the card
  comes up. A beeper sounds while it rolls. It waits at the stop for as long as the player does; a save there comes back
  there.
- The path is a real one: the tractor's wheels and the trailer behind them roll without slipping. The way in is the way a
  truck would drive out, run backwards.
- **No rear view mirror** (the user, the same day): "a rear view mirror in a truck is useless because there is a shipping
  container behind the cab." The one in the middle of the windscreen is gone; the door mirrors at the dock stay.
