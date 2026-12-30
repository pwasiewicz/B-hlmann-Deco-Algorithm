# Bühlmann Deco Algorithm

A Bühlmann ZHL-16C decompression planner in pure Dart, with gradient factors,
trimix and multi-level dives. It has no runtime dependencies and works offline,
in Flutter apps, on servers and in command-line tools.

> [!WARNING]
> This is not a dive computer, and it has not been certified or independently
> validated. A wrong schedule can injure or kill you. Do not dive a plan from this
> library without checking it against other sources, and never dive beyond your
> training. The software comes without any warranty, as stated in the [license](LICENSE).

## Features

- 16 tissue compartments tracking nitrogen and helium
- Gradient factors (GF low / GF high)
- No-decompression limits that account for off-gassing during the ascent
- Full schedules with stops, gas switches, runtime and time to surface
- Travel, bottom and deco gases
- Multi-level profiles, with an optional gas per level
- Repetitive dives with surface intervals
- Dives at altitude
- Fresh, EN13319 and salt water

## Installation

```yaml
dependencies:
  buhlmann:
    git:
      url: https://github.com/pwasiewicz/B-hlmann-Deco-Algorithm.git
```

## Usage

Depths are in metres, times in minutes, pressures in bar. Gradient factors are
fractions, so GF 30/70 is `0.30` and `0.70`.

### No-decompression limit

```dart
import 'package:buhlmann/buhlmann.dart';

const algorithm = BuhlmannAlgorithm();

final ndl = algorithm.calculateNdl(depth: 30, gas: Gas.air, gfHigh: 0.85);
// about 14 minutes; double.infinity when the limit exceeds 999 minutes
```

### Decompression schedule

```dart
final plan = algorithm.calculateDecoSchedule(
  DivePlanInput(
    depth: 40,
    bottomTime: 25, // time at depth, excluding the descent
    gfLow: 0.30,
    gfHigh: 0.70,
    gases: [
      GasSwitch(gas: Gas.trimix(21, 35)),
      GasSwitch(gas: Gas.nitrox(50), type: GasType.deco, switchDepth: 21),
    ],
  ),
);
print(plan);
```

The first column is the runtime at the end of each segment:

```text
Dive Plan: 40.0m for 25.0min
GF: 30/70
Runtime: 56min, TTS: 29min

Profile:
  2min | 0→40m | descent | Tx 21/35
  27min | 40m | bottom | Tx 21/35
  29min | 40→21m | ascent | Tx 21/35
  30min | 21m | gasSwitch | EAN50
  31min | 21→12m | ascent | EAN50
  33min | 12m | decoStop | EAN50 (ceil: 11m)
  33min | 12→9m | ascent | EAN50
  36min | 9m | decoStop | EAN50 (ceil: 8m)
  37min | 9→6m | ascent | EAN50
  43min | 6m | decoStop | EAN50 (ceil: 5m)
  43min | 6→3m | ascent | EAN50
  56min | 3m | decoStop | EAN50 (ceil: 2m)
  56min | 3→0m | ascent | EAN50
```

For structured data, read `plan.segments`, `plan.decoStops`, `plan.runtime` and
`plan.tts`. `plan.ndl` is the no-decompression limit at the last level, or `null`
if the dive needs stops.

Invalid plans throw an `ArgumentError`; `input.validate()` returns most of these
problems as messages instead. If a single stop would take longer than 300 minutes,
the planner throws a `StateError`.

### Multi-level dive

```dart
final plan = algorithm.calculateDecoSchedule(
  const DivePlanInput.multiLevel(
    levels: [
      DiveLevel(depth: 25, time: 10),
      DiveLevel(depth: 35, time: 15),
    ],
    gfLow: 0.30,
    gfHigh: 0.70,
    gases: [GasSwitch(gas: Gas.air)],
  ),
);
```

### Repetitive dives

Pass the tissue state left by the previous dive, after the surface interval:

```dart
final first = algorithm.calculateDecoSchedule(firstInput);
final rested = first.finalState.afterSurfaceInterval(minutes: 90);

final second = algorithm.calculateDecoSchedule(
  DivePlanInput(
    depth: 25,
    bottomTime: 30,
    gfLow: 0.30,
    gfHigh: 0.70,
    gases: [GasSwitch(gas: Gas.air)],
    initialState: rested,
  ),
);
```

`calculateNdl` and `requiresDeco` accept the same `initialState`.

### Altitude

Set the surface pressure from a barometer, or estimate it from the altitude in metres:

```dart
final plan = algorithm.calculateDecoSchedule(
  DivePlanInput(
    depth: 30,
    bottomTime: 20,
    gfLow: 0.30,
    gfHigh: 0.70,
    gases: [GasSwitch(gas: Gas.air)],
    waterDensity: WaterDensity.fresh,
    surfacePressure: surfacePressureAtAltitude(1500),
  ),
);
```

By default the diver has just arrived from sea level, which gives longer stops. For
someone acclimatized over several days, pass
`initialState: DiverState.surfaceSaturated(surfacePressure: pressure)`.

For repetitive dives at altitude, also pass `surfacePressure` to
`afterSurfaceInterval`. Depths are real depths in metres. A depth gauge calibrated
for sea level can read differently at altitude.

You can run the example with `dart run example/buhlmann_example.dart`.

## How it plans

| Setting | Value |
|---|---|
| Surface pressure | 1.0 bar by default, 0.4 to 1.2 bar supported |
| Descent / ascent rate | 20 / 9 m/min by default |
| Stops | every 3 m, whole minutes, last stop at 3 m by default |
| Gas switch | adds 1 minute at constant depth |
| Maximum ppO2 | 1.4 bar on descent and at depth, 1.6 bar for deco gases |
| Minimum ppO2 | 0.18 bar, or that of air at the surface if lower |
| Water | EN13319 by default |

GF low applies at the first stop and rises linearly to GF high at the surface.
Deco gases are used only on the ascent, from their `switchDepth` upwards.

A hypoxic bottom gas needs a travel gas for the descent and a deco gas for the final
ascent. The planner switches to it at the first multiple of 3 m where it is
breathable, or at its `switchDepth` if that is deeper.

The tests check the coefficients against published tables and compare three
profiles with Subsurface results from the
[Abysner comparison](https://github.com/NeoTech-Software/Abysner#compared-to-other-planners).
They compare within tolerances, since planners distribute shallow stop time differently.

## Known limitations

- **Altitude and repetitive schedules have not been compared with other planners.**
  They are tested for internal consistency and against an independent simulation of
  the same model.
- **No flying or altitude-change planning.** The library does not tell you when it is
  safe to fly or drive to a higher altitude after a dive.
- **Open circuit only.** There is no CCR or SCR support, and no CNS/OTU or gas
  consumption tracking.
- **No saturation dives.** Plans with a stop longer than 300 minutes are rejected.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License and attribution

Copyright 2026 Patryk Wasiewicz. Licensed under the [Apache License 2.0](LICENSE).

You can use this library in commercial and closed-source products. If you
distribute it or a derivative work, the license requires you to include a copy of
the license, keep the copyright notices, mark the files you changed and pass on
the attribution in [NOTICE](NOTICE). An "open source licenses" screen in your app
is a good place for it.

A visible credit is not required, but appreciated:

> Decompression calculations by [Bühlmann Deco Algorithm](https://github.com/pwasiewicz/B-hlmann-Deco-Algorithm), Patryk Wasiewicz.

## References

- A. A. Bühlmann, *Decompression – Decompression Sickness*, 1984
- Erik C. Baker, *Understanding M-values*, 1998
- [diy-zhl](https://github.com/dmaziuk/diy-zhl), used to verify the coefficients
