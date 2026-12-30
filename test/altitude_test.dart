// Copyright 2026 Patryk Wasiewicz
// SPDX-License-Identifier: Apache-2.0

import 'dart:math' as math;

import 'package:buhlmann/buhlmann.dart';
import 'package:test/test.dart';

const algorithm = BuhlmannAlgorithm();
const lakePressure = 0.8;

/// Depth of water that weighs as much as the air missing at [lakePressure].
const lakeDepthShift = (1.0 - lakePressure) / 0.1;

final trimixGases = [
  GasSwitch(gas: Gas.trimix(21, 35)),
  GasSwitch(gas: Gas.nitrox(50), type: GasType.deco, switchDepth: 21),
];

DivePlanInput plan({
  double depth = 30,
  double bottomTime = 25,
  double pressure = surfacePressure,
  double gfLow = 0.30,
  double gfHigh = 0.70,
  List<GasSwitch> gases = const [GasSwitch(gas: Gas.air)],
  WaterDensity waterDensity = WaterDensity.en13319,
  DiverState? initialState,
}) =>
    DivePlanInput(
      depth: depth,
      bottomTime: bottomTime,
      gfLow: gfLow,
      gfHigh: gfHigh,
      gases: gases,
      surfacePressure: pressure,
      waterDensity: waterDensity,
      initialState: initialState,
    );

/// Highest share of GF high reached in any tissue, computed independently.
///
/// Integrates the Haldane equation in small steps and compares with M-values
/// taken straight from the coefficients. Shares only the coefficients and the
/// segment list with the planner.
double peakGradient(DivePlanResult result, DiverState start) {
  const step = 0.01; // minutes
  final input = result.input;
  final tissues = start.compartments;
  final n2 = tissues.map((c) => c.pN2).toList();
  final he = tissues.map((c) => c.pHe).toList();
  var peak = 0.0;

  for (final s in result.segments) {
    final steps = math.max(1, (s.duration / step).round());
    final minutes = s.duration / steps;
    for (var k = 0; k < steps; k++) {
      double ambientAt(double part) {
        final depth = s.startDepth + (s.endDepth - s.startDepth) * part / steps;
        return input.surfacePressure + depth * input.waterDensity.barPerMeter;
      }

      final inspired = ambientAt(k + 0.5) - 0.0627;
      final ambient = ambientAt(k + 1.0);
      for (var i = 0; i < 16; i++) {
        final d = tissues[i].data;
        final n2Target = (1 - s.gas.fO2 - s.gas.fHe) * inspired;
        final heTarget = s.gas.fHe * inspired;
        n2[i] += (n2Target - n2[i]) *
            (1 - math.pow(2, -minutes / d.n2HalfTime).toDouble());
        he[i] += (heTarget - he[i]) *
            (1 - math.pow(2, -minutes / d.heHalfTime).toDouble());
        final total = n2[i] + he[i];
        final a = (n2[i] * d.n2A + he[i] * d.heA) / total;
        final b = (n2[i] * d.n2B + he[i] * d.heB) / total;
        final gradient = (total - ambient) / (a + ambient / b - ambient);
        peak = math.max(peak, gradient);
      }
    }
  }
  return peak;
}

void main() {
  group('Surface pressure at altitude', () {
    test('matches the ISA standard atmosphere', () {
      // Published ISA values: 1013.25, 898.75, 794.95 and 701.09 hPa.
      expect(surfacePressureAtAltitude(0), closeTo(1.01325, 1e-6));
      expect(surfacePressureAtAltitude(1000), closeTo(0.89875, 2e-4));
      expect(surfacePressureAtAltitude(2000), closeTo(0.79495, 2e-4));
      expect(surfacePressureAtAltitude(3000), closeTo(0.70109, 2e-4));
    });

    test('rejects altitudes out of range', () {
      for (final altitude in [-501.0, 7001.0, double.nan]) {
        expect(() => surfacePressureAtAltitude(altitude), throwsArgumentError);
      }
    });
  });

  group('Tissue model', () {
    // The same absolute pressure is reached at a shallower sea level depth, so
    // the already tested sea level calculations serve as the reference.
    final start = DiverState.surfaceSaturated();
    final gas = Gas.trimix(21, 35);

    test('loads tissues as the equivalent sea level depth', () {
      final lake = start
          .loadDepthChange(
            startDepth: 10,
            endDepth: 40,
            rate: 20,
            gas: gas,
            surfacePressure: lakePressure,
          )
          .loadConstantDepth(
            depth: 40,
            minutes: 20,
            gas: gas,
            surfacePressure: lakePressure,
          );
      final sea = start
          .loadDepthChange(
            startDepth: 10 - lakeDepthShift,
            endDepth: 40 - lakeDepthShift,
            rate: 20,
            gas: gas,
          )
          .loadConstantDepth(
            depth: 40 - lakeDepthShift,
            minutes: 20,
            gas: gas,
          );

      for (var i = 0; i < 16; i++) {
        final a = lake.compartments[i];
        final b = sea.compartments[i];
        expect(a.pN2, closeTo(b.pN2, 1e-12));
        expect(a.pHe, closeTo(b.pHe, 1e-12));
      }
    });

    test('moves the ceiling deeper by the missing air pressure', () {
      final loaded =
          start.loadConstantDepth(depth: 40, minutes: 30, gas: Gas.air);
      final sea = loaded.ceilingDepth(0.7);

      expect(sea, greaterThan(0));
      expect(
        loaded.ceilingDepth(0.7, surfacePressure: lakePressure),
        closeTo(sea + lakeDepthShift, 1e-9),
      );
    });

    test('moves the MOD deeper by the missing air pressure', () {
      final gas = Gas.nitrox(32);

      expect(
        gas.mod(surfacePressure: lakePressure),
        closeTo(gas.mod() + lakeDepthShift, 1e-9),
      );
    });

    test('an acclimatized diver is in equilibrium with the lake air', () {
      final diver = DiverState.surfaceSaturated(surfacePressure: lakePressure);
      final later = diver.afterSurfaceInterval(
        minutes: 600,
        surfacePressure: lakePressure,
      );

      for (var i = 0; i < 16; i++) {
        expect(
          later.compartments[i].pN2,
          closeTo(diver.compartments[i].pN2, 1e-12),
        );
      }
    });
  });

  group('Schedules', () {
    test('deco never gets shorter with altitude', () {
      for (final gases in [
        const [GasSwitch(gas: Gas.air)],
        trimixGases,
      ]) {
        final times = [0.0, 500.0, 1000.0, 1500.0, 2000.0, 3000.0].map((m) {
          final pressure = surfacePressureAtAltitude(m);
          return algorithm
              .calculateDecoSchedule(plan(pressure: pressure, gases: gases))
              .totalDecoTime;
        }).toList();

        for (var i = 1; i < times.length; i++) {
          expect(times[i], greaterThanOrEqualTo(times[i - 1]), reason: '$times');
        }
        expect(times.last, greaterThan(times.first));
      }
    });

    test('a newly arrived diver gets at least as much deco', () {
      final arrived =
          algorithm.calculateDecoSchedule(plan(pressure: lakePressure));
      final acclimatized = algorithm.calculateDecoSchedule(
        plan(
          pressure: lakePressure,
          initialState:
              DiverState.surfaceSaturated(surfacePressure: lakePressure),
        ),
      );

      expect(arrived.totalDecoTime, greaterThan(acclimatized.totalDecoTime));
    });

    test('NDL is shorter at altitude and consistent with the plan', () {
      final sea = algorithm.calculateNdl(depth: 18, gas: Gas.air, gfHigh: 0.7);
      final lake = algorithm.calculateNdl(
        depth: 18,
        gas: Gas.air,
        gfHigh: 0.7,
        surfacePressure: lakePressure,
      );
      final result = algorithm.calculateDecoSchedule(
        plan(depth: 18, bottomTime: 5, pressure: lakePressure),
      );

      expect(lake, lessThan(sea));
      expect(result.ndl, closeTo(lake, 1e-9));
    });

    test('stay within GF high in an independent simulation', () {
      // Whole-metre steps and slow tissues still loading allow a slight excess.
      const tolerance = 0.005;
      for (final pressure in [1.0, 0.9, 0.8, 0.7]) {
        for (final water in WaterDensity.values) {
          for (final gases in [
            const [GasSwitch(gas: Gas.air)],
            trimixGases,
          ]) {
            for (final depth in [18.0, 30.0, 45.0]) {
              final first = algorithm.calculateDecoSchedule(
                plan(
                  depth: depth,
                  bottomTime: 15,
                  pressure: pressure,
                  gases: gases,
                  waterDensity: water,
                ),
              );
              final rested = first.finalState
                  .afterSurfaceInterval(minutes: 60, surfacePressure: pressure);
              final second = algorithm.calculateDecoSchedule(
                plan(
                  depth: depth,
                  bottomTime: 15,
                  pressure: pressure,
                  gases: gases,
                  waterDensity: water,
                  initialState: rested,
                ),
              );
              final reason = '$pressure bar, $water, ${depth}m, $gases';
              final start = DiverState.newlyArrived(surfacePressure: pressure);

              expect(
                peakGradient(first, start),
                lessThanOrEqualTo(0.70 + tolerance),
                reason: reason,
              );
              expect(
                peakGradient(second, rested),
                lessThanOrEqualTo(0.70 + tolerance),
                reason: 'repetitive, $reason',
              );
            }
          }
        }
      }
    });
  });

  group('Validation', () {
    test('a dive with excessive deco at extreme altitude is refused', () {
      expect(
        () => algorithm.calculateDecoSchedule(plan(depth: 45, pressure: 0.6)),
        throwsStateError,
      );
    });

    test('unsupported surface pressures are rejected', () {
      // 800 is the typical mistake of passing millibars.
      for (final pressure in [0.0, 0.39, 1.21, 800.0, double.nan]) {
        expect(
          () => algorithm.calculateDecoSchedule(plan(pressure: pressure)),
          throwsArgumentError,
        );
        expect(
          () => algorithm.calculateNdl(
            depth: 18,
            gas: Gas.air,
            surfacePressure: pressure,
          ),
          throwsArgumentError,
        );
      }
    });

    test('air is accepted at altitude, leaner gas is not', () {
      final lean = [GasSwitch(gas: Gas.trimix(18, 45))];

      expect(plan(pressure: 0.6).validate(), isEmpty);
      expect(plan(gases: lean).validate(), isEmpty);
      expect(plan(pressure: 0.6, gases: lean).validate(), isNotEmpty);
    });
  });
}
