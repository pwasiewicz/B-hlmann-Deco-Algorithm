# Changelog

## 1.1.0

- Repetitive dives: `DivePlanInput.initialState`, `DivePlanResult.finalState` and
  `DiverState.afterSurfaceInterval`
- `requiresDeco` accepts an `initialState`
- Dives at altitude: a `surfacePressure` parameter across the API,
  `surfacePressureAtAltitude` and `DiverState.newlyArrived`

## 1.0.0

First public release.

- ZHL-16C model with 16 compartments, nitrogen and helium
- Gradient factors, NDL and full decompression schedules
- Travel, bottom and deco gases, multi-level profiles
- Fresh, EN13319 and salt water densities
