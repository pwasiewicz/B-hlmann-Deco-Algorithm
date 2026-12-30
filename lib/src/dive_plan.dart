// Copyright 2026 Patryk Wasiewicz
// SPDX-License-Identifier: Apache-2.0

/// Dive plan input/output models
library;

import 'gas.dart';
import 'constants.dart';
import 'diver_state.dart';

/// A single level in a multi-level dive
class DiveLevel {
  /// Target depth for this level (meters)
  final double depth;

  /// Time at this depth (minutes)
  final double time;

  /// Gas to use at this level (optional - uses best available if null)
  final Gas? gas;

  const DiveLevel({
    required this.depth,
    required this.time,
    this.gas,
  });

  @override
  String toString() =>
      'DiveLevel(${depth}m for ${time}min${gas != null ? ' on ${gas!.name}' : ''})';
}

/// Input parameters for dive planning
class DivePlanInput {
  /// Multi-level dive profile (ordered list of depths/times)
  /// If empty, uses legacy depth/bottomTime fields
  final List<DiveLevel> levels;

  /// Legacy: Target depth (meters) - used if levels is empty
  final double? _depth;

  /// Legacy: Bottom time (minutes) - used if levels is empty
  final double? _bottomTime;

  /// Gradient Factor Low (0.0 - 1.0)
  /// Used at deepest point
  final double gfLow;

  /// Gradient Factor High (0.0 - 1.0)
  /// Used at surface
  final double gfHigh;

  /// List of available gases with switch depths
  final List<GasSwitch> gases;

  /// Descent rate (m/min)
  final double descentRate;

  /// Ascent rate (m/min)
  final double ascentRate;

  /// Last stop depth (meters) - typically 3m or 6m
  final double lastStopDepth;

  /// Water density for depth/pressure calculations
  final WaterDensity waterDensity;

  /// Atmospheric pressure at the surface (bar)
  ///
  /// Use [surfacePressureAtAltitude] to derive it from an altitude.
  final double surfacePressure;

  /// Tissue state at the start of the dive
  ///
  /// For a repetitive dive, pass [DivePlanResult.finalState] of the previous
  /// dive after [DiverState.afterSurfaceInterval]. Null means a first
  /// dive by a diver who has just arrived from sea level.
  final DiverState? initialState;

  /// Create dive plan with multi-level profile
  const DivePlanInput.multiLevel({
    required this.levels,
    required this.gfLow,
    required this.gfHigh,
    required this.gases,
    this.descentRate = defaultDescentRate,
    this.ascentRate = defaultAscentRate,
    this.lastStopDepth = 3.0,
    this.waterDensity = defaultWaterDensity,
    this.surfacePressure = defaultSurfacePressure,
    this.initialState,
  })  : _depth = null,
        _bottomTime = null;

  /// Create dive plan with single depth (legacy/simple mode)
  const DivePlanInput({
    required double depth,
    required double bottomTime,
    required this.gfLow,
    required this.gfHigh,
    required this.gases,
    this.descentRate = defaultDescentRate,
    this.ascentRate = defaultAscentRate,
    this.lastStopDepth = 3.0,
    this.waterDensity = defaultWaterDensity,
    this.surfacePressure = defaultSurfacePressure,
    this.initialState,
  })  : _depth = depth,
        _bottomTime = bottomTime,
        levels = const [];

  /// Get effective levels (converts legacy single-depth to levels list)
  List<DiveLevel> get effectiveLevels {
    if (levels.isNotEmpty) {
      return levels;
    }
    final depth = _depth;
    final bottomTime = _bottomTime;
    // Empty multi-level plan - reported by validate()
    if (depth == null || bottomTime == null) return const [];
    // Legacy mode - single depth/time
    return [DiveLevel(depth: depth, time: bottomTime)];
  }

  /// Maximum depth across all levels
  double get depth {
    final d = _depth;
    if (d != null) return d;
    return effectiveLevels.map((l) => l.depth).reduce((a, b) => a > b ? a : b);
  }

  /// Total bottom time across all levels
  double get bottomTime {
    final bt = _bottomTime;
    if (bt != null) return bt;
    return effectiveLevels.fold(0.0, (sum, l) => sum + l.time);
  }

  /// Check if this is a multi-level dive
  bool get isMultiLevel => levels.isNotEmpty;

  /// Get the appropriate gas for a given depth
  Gas gasAtDepth(double depth) {
    // Find the best gas for this depth (shallowest MOD that covers this depth)
    Gas? selectedGas;
    double selectedMod = double.infinity;

    for (final gs in gases) {
      final mod = gs.gas
          .mod(waterDensity: waterDensity, surfacePressure: surfacePressure);
      if (depth <= mod && depth >= gs.switchDepth && mod < selectedMod) {
        selectedGas = gs.gas;
        selectedMod = mod;
      }
    }

    // Fallback to first gas if nothing found (shouldn't happen with valid plan)
    return selectedGas ?? gases.first.gas;
  }

  /// Get bottom gas (explicitly marked as bottom, or first gas usable at max depth)
  Gas get bottomGas {
    // First try to find explicitly marked bottom gas
    for (final gs in gases) {
      if (gs.type == GasType.bottom) {
        return gs.gas;
      }
    }
    // Fallback to gas usable at max depth
    return gasAtDepth(depth);
  }

  /// Get travel gas (for descent phase)
  /// Returns travel gas if defined, otherwise bottom gas
  Gas get travelGas {
    for (final gs in gases) {
      if (gs.type == GasType.travel) {
        return gs.gas;
      }
    }
    // No explicit travel gas - use bottom gas
    return bottomGas;
  }

  /// Get deco gases sorted by switchDepth (deepest first)
  List<GasSwitch> get decoGases {
    final deco = gases.where((gs) => gs.type == GasType.deco).toList();
    deco.sort((a, b) => b.switchDepth.compareTo(a.switchDepth));
    return deco;
  }

  /// Get the appropriate gas for descent to a given depth
  Gas gasForDescent(double targetDepth) {
    // During descent, use travel gas (or bottom gas if no travel)
    final travel = travelGas;
    final travelMod = travel.mod(
      maxPpO2: 1.4,
      waterDensity: waterDensity,
      surfacePressure: surfacePressure,
    );

    // If travel gas works for this depth, use it
    if (targetDepth <= travelMod) {
      return travel;
    }

    // Otherwise use bottom gas
    return bottomGas;
  }

  /// Get the appropriate gas for ascent at a given depth
  /// Returns the best deco gas available, or bottom gas if none
  Gas gasForAscent(double currentDepth) {
    // Find the deco gas with highest O2 that's usable at this depth
    Gas? bestDeco;
    double bestO2 = 0;

    for (final gs in decoGases) {
      if (currentDepth <= gs.switchDepth &&
          gs.isUsableAt(
            currentDepth,
            waterDensity: waterDensity,
            surfacePressure: surfacePressure,
          )) {
        if (gs.gas.fO2 > bestO2) {
          bestDeco = gs.gas;
          bestO2 = gs.gas.fO2;
        }
      }
    }

    return bestDeco ?? bottomGas;
  }

  /// Validate plan inputs
  List<String> validate() {
    final errors = <String>[];

    final lvls = effectiveLevels;
    if (lvls.isEmpty) {
      errors.add('At least one dive level required');
    }

    for (int i = 0; i < lvls.length; i++) {
      final level = lvls[i];
      if (level.depth <= 0) {
        errors.add('Level ${i + 1}: Depth must be positive');
      }
      if (level.time <= 0) {
        errors.add('Level ${i + 1}: Time must be positive');
      }
      if (level.gas == null && gases.isEmpty) continue;
      // Validate gas at this depth
      final gasForLevel = level.gas ?? gasAtDepth(level.depth);
      final gasError = gasForLevel.validateAtDepth(
        level.depth,
        waterDensity: waterDensity,
        surfacePressure: surfacePressure,
      );
      if (gasError != null) {
        errors.add('Level ${i + 1}: $gasError');
      }
    }

    if (gfLow <= 0 || gfLow > 1.0) {
      errors.add('GF Low must be between 0 and 100%');
    }
    if (gfHigh <= 0 || gfHigh > 1.0) {
      errors.add('GF High must be between 0 and 100%');
    }
    if (gfLow > gfHigh) {
      errors.add('GF Low cannot be greater than GF High');
    }
    final pressureError = validateSurfacePressure(surfacePressure);
    if (pressureError != null) errors.add(pressureError);
    // Negated so that NaN is rejected too
    if (!(descentRate > 0)) {
      errors.add('Descent rate must be positive');
    }
    if (!(ascentRate > 0)) {
      errors.add('Ascent rate must be positive');
    }
    if (gases.isEmpty) {
      errors.add('At least one gas required');
    }
    if (lvls.isNotEmpty && gases.isNotEmpty) {
      errors.addAll(_validateSurfaceGases(lvls));
    }

    return errors;
  }

  /// Check that the first and last gas of the dive are breathable at the surface
  List<String> _validateSurfaceGases(List<DiveLevel> levels) {
    final errors = <String>[];

    final descentError = travelGas.validateAtDepth(
      0,
      waterDensity: waterDensity,
      surfacePressure: surfacePressure,
    );
    if (descentError != null) {
      errors.add('Descent from surface on ${travelGas.name}: $descentError');
    }

    // An explicit level gas stays in use until a deco gas replaces it.
    final lastLevelGas = levels.map((l) => l.gas).whereType<Gas>().lastOrNull;
    final ascentGas =
        decoGases.isEmpty ? lastLevelGas ?? bottomGas : gasForAscent(0);
    final ascentError = ascentGas.validateAtDepth(
      0,
      waterDensity: waterDensity,
      surfacePressure: surfacePressure,
    );
    if (ascentError != null) {
      errors.add('Ascent to surface on ${ascentGas.name}: $ascentError');
    }

    return errors;
  }
}

/// Type of gas in dive plan
enum GasType {
  /// Travel gas - used during descent (surface → bottom)
  /// If bottom gas is breathable at surface, travel = bottom
  travel,

  /// Bottom gas - main gas for bottom phase
  bottom,

  /// Deco gas - used ONLY during ascent after reaching switchDepth
  deco,
}

/// Gas with its switch depth and type
class GasSwitch {
  final Gas gas;

  /// Type of gas (travel/bottom/deco)
  final GasType type;

  /// Depth at which to switch TO this gas (meters)
  /// - For travel: usually 0 (start from surface)
  /// - For bottom: depth where you switch from travel (or 0 if same as travel)
  /// - For deco: depth at which to switch during ASCENT
  final double switchDepth;

  const GasSwitch({
    required this.gas,
    this.type = GasType.bottom,
    this.switchDepth = 0,
  });

  /// Check if this gas can be used at given depth (MOD check)
  bool isUsableAt(
    double depth, {
    double maxPpO2 = 1.6,
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    return depth <=
        gas.mod(
          maxPpO2: maxPpO2,
          waterDensity: waterDensity,
          surfacePressure: surfacePressure,
        );
  }

  @override
  String toString() => 'GasSwitch(${gas.name} ${type.name} @ ${switchDepth}m)';
}

/// Result of decompression calculation
class DivePlanResult {
  /// Input parameters used
  final DivePlanInput input;

  /// Ordered list of dive segments
  final List<DiveSegment> segments;

  /// Total Time to Surface (TTS) in minutes
  /// Time from end of bottom time to surface
  final double tts;

  /// Total runtime (descent + bottom + ascent + deco)
  final double runtime;

  /// List of decompression stops
  List<DiveSegment> get decoStops =>
      segments.where((s) => s.type == SegmentType.decoStop).toList();

  /// Total decompression time
  double get totalDecoTime => decoStops.fold(0.0, (sum, s) => sum + s.duration);

  /// Does this dive require decompression stops?
  bool get requiresDeco => decoStops.isNotEmpty;

  /// No Decompression Limit at the last level, in minutes from arriving there
  ///
  /// Accounts for tissue loading from the descent and earlier levels.
  /// Infinity if the limit exceeds 999 minutes, null if the dive requires deco
  /// or the result was built without [lastLevelArrival] and [lastLevelGas].
  ///
  /// Runs a simulation on every read, so keep the value if you need it again.
  double? get ndl {
    final arrival = lastLevelArrival;
    final gas = lastLevelGas;
    if (requiresDeco || arrival == null || gas == null) return null;
    return arrival.ndl(
      depth: input.effectiveLevels.last.depth,
      gas: gas,
      gfHigh: input.gfHigh,
      ascentRate: input.ascentRate,
      waterDensity: input.waterDensity,
      surfacePressure: input.surfacePressure,
    );
  }

  final DiverState? _finalState;

  /// Tissue state on surfacing, the starting point for a repetitive dive
  ///
  /// Throws [StateError] if the result was built without a final state.
  DiverState get finalState =>
      _finalState ??
      (throw StateError('This result was created without a final state'));

  /// Tissue state on arrival at the last level
  final DiverState? lastLevelArrival;

  /// Gas breathed at the last level
  final Gas? lastLevelGas;

  const DivePlanResult({
    required this.input,
    required this.segments,
    required this.tts,
    required this.runtime,
    this.lastLevelArrival,
    this.lastLevelGas,
    DiverState? finalState,
  }) : _finalState = finalState;

  @override
  String toString() {
    final buffer = StringBuffer();
    buffer.writeln('Dive Plan: ${input.depth}m for ${input.bottomTime}min');
    buffer.writeln(
      'GF: ${(input.gfLow * 100).round()}/${(input.gfHigh * 100).round()}',
    );
    buffer.writeln(
      'Runtime: ${runtime.toStringAsFixed(0)}min, TTS: ${tts.toStringAsFixed(0)}min',
    );
    buffer.writeln('');
    buffer.writeln('Profile:');
    for (final segment in segments) {
      buffer.writeln('  $segment');
    }
    return buffer.toString();
  }
}

/// Type of dive segment
enum SegmentType {
  descent,
  bottom,
  ascent,
  decoStop,
  gasSwitch,
}

/// A single segment of the dive
class DiveSegment {
  final SegmentType type;

  /// Runtime at START of segment (minutes from dive start)
  final double startRuntime;

  /// Runtime at END of segment
  final double endRuntime;

  /// Depth at start of segment (meters)
  final double startDepth;

  /// Depth at end of segment (meters)
  final double endDepth;

  /// Duration of this segment (minutes)
  double get duration => endRuntime - startRuntime;

  /// Gas being breathed
  final Gas gas;

  /// Ceiling at start of segment (for deco segments)
  final double? ceiling;

  const DiveSegment({
    required this.type,
    required this.startRuntime,
    required this.endRuntime,
    required this.startDepth,
    required this.endDepth,
    required this.gas,
    this.ceiling,
  });

  @override
  String toString() {
    final depthStr = startDepth == endDepth
        ? '${startDepth.toStringAsFixed(0)}m'
        : '${startDepth.toStringAsFixed(0)}→${endDepth.toStringAsFixed(0)}m';

    return '${endRuntime.toStringAsFixed(0)}min | $depthStr | '
        '${type.name} | ${gas.name}${ceiling != null ? ' (ceil: ${ceiling!.toStringAsFixed(0)}m)' : ''}';
  }
}
