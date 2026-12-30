// Copyright 2026 Patryk Wasiewicz
// SPDX-License-Identifier: Apache-2.0

import 'package:buhlmann/buhlmann.dart';
import 'package:test/test.dart';

const algorithm = BuhlmannAlgorithm();
const oneWeekMinutes = 7 * 24 * 60.0;

DivePlanResult dive({
  double depth = 30,
  double bottomTime = 25,
  DiverState? initialState,
}) =>
    algorithm.calculateDecoSchedule(
      DivePlanInput(
        depth: depth,
        bottomTime: bottomTime,
        gfLow: 0.30,
        gfHigh: 0.70,
        gases: const [GasSwitch(gas: Gas.air)],
        initialState: initialState,
      ),
    );

DiverState restedFor(double minutes) =>
    dive().finalState.afterSurfaceInterval(minutes: minutes);

void main() {
  test('a second dive needs more deco than the first', () {
    final first = dive();
    final second = dive(initialState: restedFor(60));

    expect(second.totalDecoTime, greaterThan(first.totalDecoTime));
  });

  test('a longer surface interval never lengthens the deco', () {
    final times = [0.0, 15.0, 30.0, 60.0, 120.0, 240.0, 480.0, 1440.0]
        .map((m) => dive(initialState: restedFor(m)).totalDecoTime)
        .toList();

    for (var i = 1; i < times.length; i++) {
      expect(times[i], lessThanOrEqualTo(times[i - 1]), reason: '$times');
    }
    expect(times.last, lessThan(times.first));
  });

  test('after a week the schedule equals that of a first dive', () {
    final first = dive();
    final later = dive(initialState: restedFor(oneWeekMinutes));

    expect(later.runtime, closeTo(first.runtime, 1e-6));
    expect(later.decoStops.length, first.decoStops.length);
  });

  test('final state matches a replay of the segments', () {
    final result = dive();
    var diver = DiverState.surfaceSaturated();
    for (final s in result.segments) {
      diver = s.startDepth == s.endDepth
          ? diver.loadConstantDepth(
              depth: s.startDepth,
              minutes: s.duration,
              gas: s.gas,
            )
          : diver.loadDepthChange(
              startDepth: s.startDepth,
              endDepth: s.endDepth,
              rate: (s.endDepth - s.startDepth).abs() / s.duration,
              gas: s.gas,
            );
    }

    for (var i = 0; i < 16; i++) {
      expect(
        result.finalState.compartments[i].pN2,
        closeTo(diver.compartments[i].pN2, 1e-9),
      );
    }
  });

  test('helium from the first dive carries over', () {
    final first = algorithm.calculateDecoSchedule(
      DivePlanInput(
        depth: 40,
        bottomTime: 20,
        gfLow: 0.30,
        gfHigh: 0.70,
        gases: [GasSwitch(gas: Gas.trimix(21, 35))],
      ),
    );
    final rested = first.finalState.afterSurfaceInterval(minutes: 60);

    expect(rested.compartments[7].pHe, greaterThan(0));
    expect(
      rested.compartments[7].pHe,
      lessThan(first.finalState.compartments[7].pHe),
    );
  });

  test('NDL is shorter on a repetitive dive', () {
    final initial = restedFor(60);
    final fresh =
        algorithm.calculateNdl(depth: 18, gas: Gas.air, gfHigh: 0.70);
    final repeated = algorithm.calculateNdl(
      depth: 18,
      gas: Gas.air,
      gfHigh: 0.70,
      initialState: initial,
    );
    final result = dive(depth: 18, bottomTime: 5, initialState: initial);

    expect(repeated, lessThan(fresh));
    expect(result.ndl, closeTo(repeated, 1e-9));
  });

  test('requiresDeco takes the initial state into account', () {
    bool requiresDeco(DiverState? initialState) => algorithm.requiresDeco(
          depth: 18,
          bottomTime: 25,
          gas: Gas.air,
          gfHigh: 0.70,
          initialState: initialState,
        );

    expect(requiresDeco(null), isFalse);
    expect(requiresDeco(restedFor(10)), isTrue);
  });

  test('a negative or NaN surface interval is rejected', () {
    for (final minutes in [-1.0, double.nan]) {
      expect(() => restedFor(minutes), throwsArgumentError);
    }
  });
}
