// Copyright 2026 Patryk Wasiewicz
// SPDX-License-Identifier: Apache-2.0

/// Bühlmann ZHL-16C decompression algorithm
library;

import 'dart:math' as math;

import 'constants.dart';
import 'gas.dart';
import 'diver_state.dart';
import 'dive_plan.dart';

/// Main decompression calculator
///
/// Implements Bühlmann ZHL-16C algorithm with Gradient Factors
class BuhlmannAlgorithm {
  const BuhlmannAlgorithm();

  /// Calculate No Decompression Limit (NDL) for given parameters
  ///
  /// Returns time in minutes, or double.infinity if > 999 min.
  /// Throws [ArgumentError] if [ascentRate] is not positive.
  double calculateNdl({
    required double depth,
    required Gas gas,
    double gfHigh = 1.0,
    double ascentRate = defaultAscentRate,
    DiverState? initialState,
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    if (!(ascentRate > 0)) {
      throw ArgumentError('Ascent rate must be positive');
    }
    final pressureError = validateSurfacePressure(surfacePressure);
    if (pressureError != null) throw ArgumentError(pressureError);
    final state = initialState ??
        DiverState.newlyArrived(surfacePressure: surfacePressure);

    // Simulate descent
    final diver = state.loadDepthChange(
      startDepth: 0,
      endDepth: depth,
      rate: defaultDescentRate,
      gas: gas,
      waterDensity: waterDensity,
      surfacePressure: surfacePressure,
    );

    // Calculate NDL from this point
    return diver.ndl(
      depth: depth,
      gas: gas,
      gfHigh: gfHigh,
      ascentRate: ascentRate,
      waterDensity: waterDensity,
      surfacePressure: surfacePressure,
    );
  }

  /// Calculate complete decompression schedule
  ///
  /// Throws [ArgumentError] if the plan is invalid or would have the diver
  /// breathe a hypoxic gas, and [StateError] if a stop does not clear within
  /// 300 minutes.
  DivePlanResult calculateDecoSchedule(DivePlanInput input) {
    final errors = input.validate();
    if (errors.isNotEmpty) {
      throw ArgumentError('Invalid dive plan: ${errors.join(', ')}');
    }

    final state = _ScheduleState(
      waterDensity: input.waterDensity,
      surfacePressure: input.surfacePressure,
      diver: input.initialState ??
          DiverState.newlyArrived(surfacePressure: input.surfacePressure),
      currentGas: input.travelGas,
    );

    // Stage 1: simulate all planned depth levels (descent/transits/bottom).
    _simulateBottomProfile(input: input, state: state);

    final ttsStart = state.runtime;
    final firstStopDepth = state.diver.ceilingStop(
      input.gfLow,
      waterDensity: state.waterDensity,
      surfacePressure: state.surfacePressure,
    );

    // Stage 2: ascend from last level to first required stop (or directly to surface).
    _ascendToFirstStop(
      input: input,
      state: state,
      firstStopDepth: firstStopDepth,
    );
    // Stage 3: build decompression part (stops + final ascent).
    _runDecoStops(
      input: input,
      state: state,
      firstStopDepth: firstStopDepth,
    );

    _checkBreathable(state);

    return DivePlanResult(
      input: input,
      segments: _mergeConsecutiveAscents(state.segments),
      tts: state.runtime - ttsStart,
      runtime: state.runtime,
      lastLevelArrival: state.lastLevelArrival,
      lastLevelGas: state.lastLevelGas,
      finalState: state.diver,
    );
  }

  /// Reject schedules with a segment where ppO2 drops below the minimum
  void _checkBreathable(_ScheduleState state) {
    for (final segment in state.segments) {
      final depth = math.min(segment.startDepth, segment.endDepth);
      final error = segment.gas.validateAtDepth(
        depth,
        maxPpO2: double.infinity,
        waterDensity: state.waterDensity,
        surfacePressure: state.surfacePressure,
      );
      if (error != null) {
        throw ArgumentError(
          'Invalid dive plan: ${segment.gas.name} at '
          '${depth.toStringAsFixed(0)}m: $error',
        );
      }
    }
  }

  void _simulateBottomProfile({
    required DivePlanInput input,
    required _ScheduleState state,
  }) {
    // Input: surface state + profile levels.
    // Output: state at end of planned bottom profile.
    for (final level in input.effectiveLevels) {
      final isDescending = level.depth > state.currentDepth;
      if (isDescending) {
        _maybeSwitchToBottomForDescent(
          level: level,
          input: input,
          state: state,
        );
      }

      _transitTo(depth: level.depth, input: input, state: state);

      _maybeSwitchToPlannedLevelGas(level: level, state: state);
      state.lastLevelArrival = state.diver;
      state.lastLevelGas = state.currentGas;

      state.diver = state.diver.loadConstantDepth(
        depth: level.depth,
        minutes: level.time,
        gas: state.currentGas,
        waterDensity: state.waterDensity,
        surfacePressure: state.surfacePressure,
      );
      state.segments.add(
        DiveSegment(
          type: SegmentType.bottom,
          startRuntime: state.runtime,
          endRuntime: state.runtime + level.time,
          startDepth: level.depth,
          endDepth: level.depth,
          gas: state.currentGas,
        ),
      );
      state.runtime += level.time;
    }
  }

  void _transitTo({
    required double depth,
    required DivePlanInput input,
    required _ScheduleState state,
  }) {
    if (depth == state.currentDepth) return;

    final isDescending = depth > state.currentDepth;
    final rate = isDescending ? input.descentRate : input.ascentRate;
    final transitTime = (depth - state.currentDepth).abs() / rate;

    state.diver = state.diver.loadDepthChange(
      startDepth: state.currentDepth,
      endDepth: depth,
      rate: rate,
      gas: state.currentGas,
      waterDensity: state.waterDensity,
      surfacePressure: state.surfacePressure,
    );
    state.segments.add(
      DiveSegment(
        type: isDescending ? SegmentType.descent : SegmentType.ascent,
        startRuntime: state.runtime,
        endRuntime: state.runtime + transitTime,
        startDepth: state.currentDepth,
        endDepth: depth,
        gas: state.currentGas,
      ),
    );
    state.runtime += transitTime;
    state.currentDepth = depth;
  }

  void _maybeSwitchToBottomForDescent({
    required DiveLevel level,
    required DivePlanInput input,
    required _ScheduleState state,
  }) {
    // Only switch when current gas is no longer safe for target depth.
    final currentMod = state.currentGas.mod(
      maxPpO2: 1.4,
      waterDensity: state.waterDensity,
      surfacePressure: state.surfacePressure,
    );
    if (level.depth <= currentMod) return;

    final bottomGas = level.gas ?? input.bottomGas;
    final bottomMod = bottomGas.mod(
      maxPpO2: 1.4,
      waterDensity: state.waterDensity,
      surfacePressure: state.surfacePressure,
    );
    if (state.currentDepth <= bottomMod) {
      _descendUntilBreathable(
        newGas: bottomGas,
        level: level,
        input: input,
        state: state,
      );
      _doGasSwitch(state: state, newGas: bottomGas);
    }
  }

  /// Stay on the current gas until [newGas] has enough oxygen to breathe
  ///
  /// Does nothing when [newGas] is already breathable at the current depth.
  void _descendUntilBreathable({
    required Gas newGas,
    required DiveLevel level,
    required DivePlanInput input,
    required _ScheduleState state,
  }) {
    final water = state.waterDensity;
    final ppO2 = newGas.ppO2(
      state.currentDepth,
      waterDensity: water,
      surfacePressure: state.surfacePressure,
    );
    final minPpO2 = minPpO2AtSurfacePressure(state.surfacePressure);
    if (ppO2 >= minPpO2 - comparisonTolerance) return;

    final minDepth = water.pressureToDepth(
      minPpO2 / newGas.fO2,
      surfacePressure: state.surfacePressure,
    );
    var switchDepth =
        ((minDepth - comparisonTolerance) / stopInterval).ceil() * stopInterval;
    for (final gs in input.gases) {
      if (gs.gas == newGas && gs.type != GasType.deco) {
        switchDepth = math.max(switchDepth, gs.switchDepth);
      }
    }
    switchDepth = math.min(switchDepth, level.depth);

    final currentMod = state.currentGas.mod(
      maxPpO2: 1.4,
      waterDensity: water,
      surfacePressure: state.surfacePressure,
    );
    if (switchDepth > currentMod) {
      throw ArgumentError(
        'Invalid dive plan: travel gas ${state.currentGas.name} cannot be used '
        'down to ${switchDepth.toStringAsFixed(0)}m, where the switch to '
        '${newGas.name} is planned',
      );
    }
    _transitTo(depth: switchDepth, input: input, state: state);
  }

  void _maybeSwitchToPlannedLevelGas({
    required DiveLevel level,
    required _ScheduleState state,
  }) {
    // Explicit level gas has priority when breathable at current depth.
    final plannedLevelGas = level.gas;
    if (plannedLevelGas == null || plannedLevelGas == state.currentGas) {
      return;
    }
    final levelGasMod = plannedLevelGas.mod(
      maxPpO2: 1.4,
      waterDensity: state.waterDensity,
      surfacePressure: state.surfacePressure,
    );
    if (state.currentDepth <= levelGasMod) {
      _doGasSwitch(state: state, newGas: plannedLevelGas);
    }
  }

  void _ascendToFirstStop({
    required DivePlanInput input,
    required _ScheduleState state,
    required double firstStopDepth,
  }) {
    // Input: state at end of bottom profile.
    // Output: diver positioned at first stop depth (or surface when no deco).
    final initialTarget = firstStopDepth > 0 ? firstStopDepth : 0.0;
    while (state.currentDepth > initialTarget) {
      final newDecoGas = _findBestDecoGasForAscent(input, state.currentDepth);
      if (newDecoGas != null &&
          newDecoGas != state.currentGas &&
          newDecoGas.fO2 > state.currentGas.fO2) {
        _doGasSwitch(state: state, newGas: newDecoGas);
      }

      var ascentTarget = initialTarget;
      for (final gs in input.decoGases) {
        if (gs.switchDepth > initialTarget &&
            gs.switchDepth < state.currentDepth) {
          if (gs.switchDepth > ascentTarget) {
            ascentTarget = gs.switchDepth;
          }
        }
      }

      final ascentTime = (state.currentDepth - ascentTarget) / input.ascentRate;
      state.diver = state.diver.loadDepthChange(
        startDepth: state.currentDepth,
        endDepth: ascentTarget,
        rate: input.ascentRate,
        gas: state.currentGas,
        waterDensity: state.waterDensity,
        surfacePressure: state.surfacePressure,
      );
      state.segments.add(
        DiveSegment(
          type: SegmentType.ascent,
          startRuntime: state.runtime,
          endRuntime: state.runtime + ascentTime,
          startDepth: state.currentDepth,
          endDepth: ascentTarget,
          gas: state.currentGas,
        ),
      );
      state.runtime += ascentTime;
      state.currentDepth = ascentTarget;
    }
  }

  void _runDecoStops({
    required DivePlanInput input,
    required _ScheduleState state,
    required double firstStopDepth,
  }) {
    // Input: state at first stop depth.
    // Output: full deco ascent completed at surface.
    var pendingAscentStart = state.currentDepth;
    var pendingAscentRuntime = state.runtime;

    while (state.currentDepth > 0) {
      final double nextStop = state.currentDepth <= input.lastStopDepth
          ? 0.0
          : state.currentDepth - 3.0;

      final gfNext = _interpolateGf(
        currentDepth: nextStop,
        firstStopDepth: firstStopDepth,
        gfLow: input.gfLow,
        gfHigh: input.gfHigh,
      );

      var stopTime = 0.0;
      final newDecoGas = _findBestDecoGasForAscent(input, state.currentDepth);
      final doGasSwitch = newDecoGas != null &&
          newDecoGas != state.currentGas &&
          newDecoGas.fO2 > state.currentGas.fO2;

      final ceiling = state.diver.ceilingStop(
        gfNext,
        waterDensity: state.waterDensity,
        surfacePressure: state.surfacePressure,
      );
      // With a gas switch pending, stop time is calculated on the new gas below.
      if (!doGasSwitch && ceiling > nextStop) {
        stopTime = _calculateStopTime(
          diver: state.diver,
          depth: state.currentDepth,
          nextStop: nextStop,
          firstStopDepth: firstStopDepth,
          gas: state.currentGas,
          gfLow: input.gfLow,
          gfHigh: input.gfHigh,
          waterDensity: state.waterDensity,
          surfacePressure: state.surfacePressure,
        );
      }

      final needsStop = doGasSwitch || stopTime > 0 || nextStop == 0;
      if (needsStop && pendingAscentStart > state.currentDepth) {
        state.segments.add(
          DiveSegment(
            type: SegmentType.ascent,
            startRuntime: pendingAscentRuntime,
            endRuntime: state.runtime,
            startDepth: pendingAscentStart,
            endDepth: state.currentDepth,
            gas: state.currentGas,
          ),
        );
        pendingAscentStart = state.currentDepth;
        pendingAscentRuntime = state.runtime;
      }

      if (doGasSwitch) {
        _doGasSwitch(state: state, newGas: newDecoGas);
        pendingAscentRuntime = state.runtime;

        final newCeiling = state.diver.ceilingStop(
          gfNext,
          waterDensity: state.waterDensity,
          surfacePressure: state.surfacePressure,
        );
        if (newCeiling > nextStop) {
          stopTime = _calculateStopTime(
            diver: state.diver,
            depth: state.currentDepth,
            nextStop: nextStop,
            firstStopDepth: firstStopDepth,
            gas: state.currentGas,
            gfLow: input.gfLow,
            gfHigh: input.gfHigh,
            waterDensity: state.waterDensity,
            surfacePressure: state.surfacePressure,
          );
        }
      }

      if (stopTime > 0) {
        final ceilingBefore = state.diver.ceilingDepth(
          gfNext,
          waterDensity: state.waterDensity,
          surfacePressure: state.surfacePressure,
        );
        state.diver = state.diver.loadConstantDepth(
          depth: state.currentDepth,
          minutes: stopTime,
          gas: state.currentGas,
          waterDensity: state.waterDensity,
          surfacePressure: state.surfacePressure,
        );
        state.segments.add(
          DiveSegment(
            type: SegmentType.decoStop,
            startRuntime: state.runtime,
            endRuntime: state.runtime + stopTime,
            startDepth: state.currentDepth,
            endDepth: state.currentDepth,
            gas: state.currentGas,
            ceiling: ceilingBefore,
          ),
        );
        state.runtime += stopTime;
        pendingAscentRuntime = state.runtime;
      }

      final ascentTime = (state.currentDepth - nextStop) / input.ascentRate;
      state.diver = state.diver.loadDepthChange(
        startDepth: state.currentDepth,
        endDepth: nextStop,
        rate: input.ascentRate,
        gas: state.currentGas,
        waterDensity: state.waterDensity,
        surfacePressure: state.surfacePressure,
      );
      state.runtime += ascentTime;
      state.currentDepth = nextStop;

      if (state.segments.length > 200) {
        throw StateError(
            'Too many segments (${state.segments.length}) - algorithm error. '
            'Runtime: ${state.runtime}, Depth: ${state.currentDepth}');
      }
    }

    if (pendingAscentStart > 0) {
      state.segments.add(
        DiveSegment(
          type: SegmentType.ascent,
          startRuntime: pendingAscentRuntime,
          endRuntime: state.runtime,
          startDepth: pendingAscentStart,
          endDepth: 0,
          gas: state.currentGas,
        ),
      );
    }
  }

  void _doGasSwitch({
    required _ScheduleState state,
    required Gas newGas,
  }) {
    // Planner model: switching gas costs 1 minute at constant depth.
    state.segments.add(
      DiveSegment(
        type: SegmentType.gasSwitch,
        startRuntime: state.runtime,
        endRuntime: state.runtime + 1,
        startDepth: state.currentDepth,
        endDepth: state.currentDepth,
        gas: newGas,
      ),
    );
    state.runtime += 1;
    state.diver = state.diver.loadConstantDepth(
      depth: state.currentDepth,
      minutes: 1,
      gas: newGas,
      waterDensity: state.waterDensity,
      surfacePressure: state.surfacePressure,
    );
    state.currentGas = newGas;
  }

  /// Merge consecutive ascent segments into single segments
  List<DiveSegment> _mergeConsecutiveAscents(List<DiveSegment> segments) {
    if (segments.isEmpty) return segments;

    final result = <DiveSegment>[];
    DiveSegment? pendingAscent;

    for (final segment in segments) {
      if (segment.type == SegmentType.ascent) {
        if (pendingAscent == null) {
          // Start new pending ascent
          pendingAscent = segment;
        } else if (pendingAscent.gas == segment.gas) {
          // Merge with pending ascent (same gas)
          pendingAscent = DiveSegment(
            type: SegmentType.ascent,
            startRuntime: pendingAscent.startRuntime,
            endRuntime: segment.endRuntime,
            startDepth: pendingAscent.startDepth,
            endDepth: segment.endDepth,
            gas: segment.gas,
          );
        } else {
          // Different gas - flush pending and start new
          result.add(pendingAscent);
          pendingAscent = segment;
        }
      } else {
        // Non-ascent segment - flush pending ascent first
        if (pendingAscent != null) {
          result.add(pendingAscent);
          pendingAscent = null;
        }
        result.add(segment);
      }
    }

    // Don't forget the last pending ascent
    if (pendingAscent != null) {
      result.add(pendingAscent);
    }

    return result;
  }

  /// Interpolate GF between first stop (GF Low) and surface (GF High)
  ///
  /// Standard GF interpolation:
  /// - At first stop depth → GF Low
  /// - At surface (0m) → GF High
  /// - Linear interpolation between
  double _interpolateGf({
    required double currentDepth,
    required double firstStopDepth,
    required double gfLow,
    required double gfHigh,
  }) {
    if (firstStopDepth <= 0) {
      // No deco required, use GF High
      return gfHigh;
    }
    if (currentDepth >= firstStopDepth) {
      // At or below first stop, use GF Low
      return gfLow;
    }
    // Linear interpolation between first stop and surface
    final ratio = currentDepth / firstStopDepth;
    return gfHigh - ratio * (gfHigh - gfLow);
  }

  /// Find the best DECO gas for ascent at given depth
  /// Only considers gases marked as GasType.deco
  /// Returns null if no deco gas available at this depth
  Gas? _findBestDecoGasForAscent(DivePlanInput input, double depth) {
    Gas? bestGas;
    double bestO2 = 0;

    for (final gs in input.gases) {
      // Only consider deco gases
      if (gs.type != GasType.deco) continue;

      final mod = gs.gas.mod(
        maxPpO2: 1.6,
        waterDensity: input.waterDensity,
        surfacePressure: input.surfacePressure,
      );
      // Deco gas is available when:
      // 1. We're at or above its switch depth (ascending past it)
      // 2. We're within its MOD
      if (depth <= gs.switchDepth && depth <= mod) {
        if (gs.gas.fO2 > bestO2) {
          bestGas = gs.gas;
          bestO2 = gs.gas.fO2;
        }
      }
    }

    return bestGas;
  }

  /// Calculate time to stay at a deco stop until ceiling clears next stop
  ///
  /// Throws [StateError] rather than letting the diver ascend past the ceiling.
  double _calculateStopTime({
    required DiverState diver,
    required double depth,
    required double nextStop,
    required double firstStopDepth,
    required Gas gas,
    required double gfLow,
    required double gfHigh,
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    var state = diver;
    var minutes = 0.0;
    const step = 1.0;

    // Calculate GF at the next stop depth (what we need to clear)
    final targetGf = _interpolateGf(
      currentDepth: nextStop,
      firstStopDepth: firstStopDepth,
      gfLow: gfLow,
      gfHigh: gfHigh,
    );

    while (minutes < maxStopMinutes) {
      state = state.loadConstantDepth(
        depth: depth,
        minutes: step,
        gas: gas,
        waterDensity: waterDensity,
        surfacePressure: surfacePressure,
      );
      minutes += step;

      final ceiling = state.ceilingStop(
        targetGf,
        waterDensity: waterDensity,
        surfacePressure: surfacePressure,
      );
      if (ceiling <= nextStop) {
        return minutes.ceil().toDouble();
      }
    }

    throw StateError(
      'Deco stop at ${depth.toStringAsFixed(0)}m does not clear within '
      '${maxStopMinutes.toStringAsFixed(0)} minutes',
    );
  }

  /// Quick check if a dive requires decompression
  bool requiresDeco({
    required double depth,
    required double bottomTime,
    required Gas gas,
    double gfHigh = 1.0,
    double ascentRate = defaultAscentRate,
    DiverState? initialState,
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    final ndl = calculateNdl(
      depth: depth,
      gas: gas,
      gfHigh: gfHigh,
      ascentRate: ascentRate,
      initialState: initialState,
      waterDensity: waterDensity,
      surfacePressure: surfacePressure,
    );
    return bottomTime > ndl;
  }
}

class _ScheduleState {
  // Mutable state holder used while building a single dive schedule.
  final WaterDensity waterDensity;
  final double surfacePressure;
  final List<DiveSegment> segments = <DiveSegment>[];
  DiverState diver;
  double runtime = 0.0;
  double currentDepth = 0.0;
  Gas currentGas;

  /// Tissues and gas on arrival at the most recent level, used for the NDL.
  DiverState lastLevelArrival;
  Gas lastLevelGas;

  _ScheduleState({
    required this.waterDensity,
    required this.surfacePressure,
    required this.diver,
    required this.currentGas,
  })  : lastLevelArrival = diver,
        lastLevelGas = currentGas;
}
