# OPPCore

Pure Swift engine, independent of Core Location and ActivityKit. Automated tests
do not replace field validation of the GPS behavior and source geometry.

The ordered `OPPSection.path` describes one direction of travel. The first and
last points are the gate locations. The engine starts only after observing a
forward crossing of the start line, confirmed beyond a position-accuracy margin.
Starting an app midway cannot recover the missing start time. Both gate times are
interpolated between GPS fixes. Exit confirmation retains the first crossing
time, and the average is hidden while confirmation is pending.

Average speed uses progress along the road polyline divided by elapsed time
since entry, including stops. It does not sum noisy point-to-point GPS distances.
If verified `measurementLengthMeters` is supplied, progress and remaining
distance are calibrated by its ratio to the geometry length. Validation requires
the two lengths to agree within 20%; calibration cannot repair a missing or wrong
road shape. `geometryLengthMeters` retains the uncalibrated geometry length.
The result remains a GPS estimate, not the reading of an enforcement system.

Conservative thresholds:

- Entry: uncertainty at most 15 m, center offset plus uncertainty at most 20 m.
- Tracking: uncertainty at most 25 m, center offset plus uncertainty at most 35 m.
- Gate confirmation margin: the larger of 8 m and twice reported uncertainty.
- Forward entry movement must align within 30 degrees of the entry road direction.
- Gate extensions are limited to 100 m; a remote approach cannot be interpolated.
- A gap above 12 seconds invalidates an active measurement.
- Position/progress jumps above 80 m/s plus a small noise allowance are rejected.
- Backwards progress beyond the larger of 15 m and twice uncertainty invalidates.
- GPS speed below 0.25 m/s on consecutive samples freezes small stationary drift.
- Invalidated measurements have no average value and require a fresh entry.
- Similarly plausible remote route branches and competing entry sections are
  rejected instead of selecting whichever happens to be first in the database.

Geometric projection is not a full road-network map matcher. Nearby parallel
roads absent from the source, junctions, tunnels, loops and poor gate coordinates
remain limitations. Conservative thresholds can miss slow or poorly observed
entries; there is no invented fallback average. The app must reject outdated
`CLLocation` fixes on arrival, detect wall-clock jumps against a monotonic clock,
and detect GPS silence, since the engine is driven only by input fixes.
Use `reportLocationUnavailable(message:)` when a location watchdog expires or a
location delegate reports a failure.

Run the unit tests with `swift test` from this directory. The package has no
remote dependencies. Tests cover gate interpolation, stops, first-fix/reverse
entry, polyline distance, stale fixes, gaps, spikes, off-route positions and JSON
validation, official-length calibration, entry/exit confirmation, stationary
noise, crossing ambiguity and competing database records.
