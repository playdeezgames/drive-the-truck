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
