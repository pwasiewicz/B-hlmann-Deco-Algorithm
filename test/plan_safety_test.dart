// Copyright 2026 Patryk Wasiewicz
// SPDX-License-Identifier: Apache-2.0

import 'dart:math' as math;

import 'package:buhlmann/buhlmann.dart';
import 'package:test/test.dart';

const algorithm = BuhlmannAlgorithm();
const airOnly = [GasSwitch(gas: Gas.air)];

/// Lowest ppO2 the planner may schedule, with room for rounding errors.
const minPpO2 = 0.18 - 1e-9;

DivePlanInput plan({
  double depth = 60,
  double bottomTime = 10,
  double gfHigh = 0.70,
  List<GasSwitch> gases = airOnly,
  double descentRate = 20,
  double ascentRate = 9,
}) =>
    DivePlanInput(
      depth: depth,
      bottomTime: bottomTime,
      gfLow: 0.30,
      gfHigh: gfHigh,
      gases: gases,
      descentRate: descentRate,
      ascentRate: ascentRate,
    );

Matcher throwsArgumentErrorWith(String text) => throwsA(
      isA<ArgumentError>().having((e) => e.message, 'message', contains(text)),
    );

double lowestPpO2(DiveSegment segment) =>
    segment.gas.ppO2(math.min(segment.startDepth, segment.endDepth));

void main() {
  final hypoxic = GasSwitch(gas: Gas.trimix(10, 50));
  final travel = GasSwitch(gas: Gas.nitrox(50), type: GasType.travel);
  final deco = GasSwitch(
    gas: Gas.nitrox(50),
    type: GasType.deco,
    switchDepth: 21,
  );

  group('Stop time limit', () {
    test('throws when a stop does not clear within the limit', () {
      final input = plan(depth: 50, bottomTime: 600, gfHigh: 0.40);

      expect(
        () => algorithm.calculateDecoSchedule(input),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', contains('15')),
        ),
      );
    });

    test('still plans long stops that clear within the limit', () {
      final result = algorithm.calculateDecoSchedule(
        plan(depth: 40, bottomTime: 90),
      );
      final longest =
          result.decoStops.map((s) => s.duration).reduce(math.max);

      expect(longest, inInclusiveRange(60, 300));
      expect(result.segments.last.endDepth, 0);
    });
  });

  group('DivePlanResult.ndl', () {
    test('matches calculateNdl for a single-level dive', () {
      final result = algorithm.calculateDecoSchedule(plan(depth: 18));
      final expected =
          algorithm.calculateNdl(depth: 18, gas: Gas.air, gfHigh: 0.70);

      expect(result.ndl, closeTo(expected, 1e-9));
      expect(result.ndl, isNot(closeTo(result.tts, 1)));
    });

    test('is null when the dive requires deco', () {
      final result = algorithm.calculateDecoSchedule(
        plan(depth: 40, bottomTime: 25),
      );

      expect(result.requiresDeco, isTrue);
      expect(result.ndl, isNull);
    });

    test('of a multi-level dive accounts for the earlier levels', () {
      final result = algorithm.calculateDecoSchedule(
        const DivePlanInput.multiLevel(
          levels: [
            DiveLevel(depth: 25, time: 10),
            DiveLevel(depth: 15, time: 5),
          ],
          gfLow: 0.30,
          gfHigh: 0.70,
          gases: airOnly,
        ),
      );
      final fresh =
          algorithm.calculateNdl(depth: 15, gas: Gas.air, gfHigh: 0.70);

      expect(result.ndl, greaterThan(5));
      expect(result.ndl, lessThan(fresh));
    });
  });

  group('Hypoxic gas', () {
    test('is rejected as the only gas', () {
      expect(plan(gases: [hypoxic]).validate(), isNotEmpty);
      expect(
        () => algorithm.calculateDecoSchedule(plan(gases: [hypoxic])),
        throwsArgumentErrorWith('ppO2 too low'),
      );
    });

    test('is rejected without a travel gas', () {
      expect(
        () => algorithm.calculateDecoSchedule(plan(gases: [hypoxic, deco])),
        throwsArgumentErrorWith('Descent from surface'),
      );
    });

    test('is rejected without a deco gas for the final ascent', () {
      expect(
        () => algorithm.calculateDecoSchedule(plan(gases: [travel, hypoxic])),
        throwsArgumentErrorWith('Ascent to surface'),
      );
    });

    test('is breathed only where ppO2 is sufficient', () {
      final result = algorithm.calculateDecoSchedule(
        plan(gases: [travel, hypoxic, deco]),
      );
      final firstSwitch =
          result.segments.firstWhere((s) => s.type == SegmentType.gasSwitch);

      // 0.18 bar on 10% O2 is reached at 8 m, rounded up to a multiple of 3 m.
      expect(firstSwitch.startDepth, 9);
      expect(firstSwitch.gas, hypoxic.gas);
      for (final segment in result.segments) {
        expect(
          lowestPpO2(segment),
          greaterThanOrEqualTo(minPpO2),
          reason: '$segment',
        );
      }
    });

    test('honours a deeper switch depth on the bottom gas', () {
      final result = algorithm.calculateDecoSchedule(
        plan(
          gases: [
            travel,
            GasSwitch(gas: hypoxic.gas, switchDepth: 15),
            deco,
          ],
        ),
      );
      final firstSwitch =
          result.segments.firstWhere((s) => s.type == SegmentType.gasSwitch);

      expect(firstSwitch.startDepth, 15);
    });

    test('is rejected when travel gas cannot reach a breathable depth', () {
      // O2 is limited to 4 m, 10% O2 is breathable only from 8 m.
      const oxygenTravel = GasSwitch(gas: Gas.oxygen, type: GasType.travel);

      expect(
        () => algorithm.calculateDecoSchedule(
          plan(gases: [oxygenTravel, hypoxic, deco]),
        ),
        throwsArgumentErrorWith('travel gas'),
      );
    });

    test('is rejected when the deco switch comes too shallow', () {
      const lateOxygen = GasSwitch(
        gas: Gas.oxygen,
        type: GasType.deco,
        switchDepth: 3,
      );

      expect(
        () => algorithm.calculateDecoSchedule(
          plan(gases: [travel, hypoxic, lateOxygen]),
        ),
        throwsArgumentErrorWith('ppO2 too low'),
      );
    });

    test('normoxic trimix 18/45 is still accepted from the surface', () {
      final input = plan(gases: [GasSwitch(gas: Gas.trimix(18, 45))]);

      expect(input.validate(), isEmpty);
    });
  });

  group('Rates', () {
    for (final rate in [0.0, -9.0, double.nan]) {
      test('descent rate $rate is rejected', () {
        expect(
          () => algorithm.calculateDecoSchedule(plan(descentRate: rate)),
          throwsArgumentErrorWith('Descent rate must be positive'),
        );
      });

      test('ascent rate $rate is rejected', () {
        expect(
          () => algorithm.calculateDecoSchedule(plan(ascentRate: rate)),
          throwsArgumentErrorWith('Ascent rate must be positive'),
        );
      });

      test('ascent rate $rate is rejected by calculateNdl', () {
        expect(
          () => algorithm.calculateNdl(
            depth: 18,
            gas: Gas.air,
            ascentRate: rate,
          ),
          throwsArgumentErrorWith('Ascent rate must be positive'),
        );
      });
    }
  });

  group('Empty lists', () {
    test('empty gases are reported as a validation error', () {
      expect(
        () => algorithm.calculateDecoSchedule(plan(gases: [])),
        throwsArgumentErrorWith('At least one gas required'),
      );
    });

    test('empty levels are reported as a validation error', () {
      const input = DivePlanInput.multiLevel(
        levels: [],
        gfLow: 0.30,
        gfHigh: 0.70,
        gases: airOnly,
      );

      expect(
        () => algorithm.calculateDecoSchedule(input),
        throwsArgumentErrorWith('At least one dive level required'),
      );
    });
  });
}
