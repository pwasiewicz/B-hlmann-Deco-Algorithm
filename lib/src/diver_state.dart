// Copyright 2026 Patryk Wasiewicz
// SPDX-License-Identifier: Apache-2.0

/// Complete diver tissue state (all 16 compartments)
library;

import 'dart:math' as math;
import 'constants.dart';
import 'compartment.dart';
import 'gas.dart';

/// Immutable representation of diver's tissue saturation state
///
/// Contains all 16 tissue compartments from ZHL-16C model
class DiverState {
  /// All 16 tissue compartments
  final List<TissueCompartment> compartments;

  const DiverState._(this.compartments);

  /// Create a diver saturated at surface breathing air
  ///
  /// With a [surfacePressure] below sea level this is a diver acclimatized to
  /// that altitude, which takes days. See [DiverState.newlyArrived] otherwise.
  factory DiverState.surfaceSaturated({
    double surfacePressure = defaultSurfacePressure,
  }) {
    final compartments = zhl16cCompartments
        .map(
          (data) => TissueCompartment.saturatedAtSurface(
            data,
            surfacePressure: surfacePressure,
          ),
        )
        .toList();
    return DiverState._(compartments);
  }

  /// Create a diver who has just arrived at [surfacePressure] from sea level
  ///
  /// Tissues still hold the nitrogen from sea level, so schedules are longer
  /// than for an acclimatized diver. This is the default state for a first dive.
  factory DiverState.newlyArrived({
    double surfacePressure = defaultSurfacePressure,
  }) {
    final saturation = surfacePressure < defaultSurfacePressure
        ? standardSeaLevelPressure
        : surfacePressure;
    return DiverState.surfaceSaturated(surfacePressure: saturation);
  }

  /// Create diver state from existing compartments
  factory DiverState.fromCompartments(List<TissueCompartment> compartments) {
    assert(compartments.length == 16, 'Must have exactly 16 compartments');
    return DiverState._(List.unmodifiable(compartments));
  }

  /// Get the leading (controlling) compartment at given depth with GF
  ///
  /// Returns the compartment with the highest ceiling
  TissueCompartment leadingCompartment(
    double gf, {
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    return compartments.reduce(
      (a, b) => a.ceilingDepth(
                gf,
                waterDensity: waterDensity,
                surfacePressure: surfacePressure,
              ) >
              b.ceilingDepth(
                gf,
                waterDensity: waterDensity,
                surfacePressure: surfacePressure,
              )
          ? a
          : b,
    );
  }

  /// Get ceiling depth (minimum safe depth) across all compartments
  ///
  /// [gf] - Gradient factor to use
  /// [waterDensity] - Water density for pressure calculation
  double ceilingDepth(
    double gf, {
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    return compartments
        .map(
          (c) => c.ceilingDepth(
            gf,
            waterDensity: waterDensity,
            surfacePressure: surfacePressure,
          ),
        )
        .reduce((a, b) => math.max(a, b));
  }

  /// Get ceiling depth rounded up to next 3m stop
  double ceilingStop(
    double gf, {
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    final ceiling = ceilingDepth(
      gf,
      waterDensity: waterDensity,
      surfacePressure: surfacePressure,
    );
    if (ceiling <= 0) return 0;
    return (ceiling / 3).ceil() * 3.0;
  }

  /// Check if diver can safely ascend to surface
  bool canSurface(
    double gf, {
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    return ceilingDepth(
          gf,
          waterDensity: waterDensity,
          surfacePressure: surfacePressure,
        ) <=
        0;
  }

  /// Check if diver can ascend directly to surface with no stops.
  ///
  /// Simulates ascent at [ascentRate] and verifies that at every step the
  /// current ceiling does not exceed the current depth.
  bool canDirectAscendToSurface({
    required double startDepth,
    required Gas gas,
    required double gf,
    double ascentRate = defaultAscentRate,
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    if (startDepth <= 0) {
      return canSurface(
        gf,
        waterDensity: waterDensity,
        surfacePressure: surfacePressure,
      );
    }

    var state = this;
    var currentDepth = startDepth;

    // If current state already violates ceiling at this depth, no-stop ascent
    // is not possible.
    if (state.ceilingDepth(
          gf,
          waterDensity: waterDensity,
          surfacePressure: surfacePressure,
        ) >
        currentDepth) {
      return false;
    }

    const depthStep = 1.0; // meters
    const tolerance = 1e-9;

    while (currentDepth > 0) {
      final nextDepth = math.max(0.0, currentDepth - depthStep);

      state = state.loadDepthChange(
        startDepth: currentDepth,
        endDepth: nextDepth,
        rate: ascentRate,
        gas: gas,
        waterDensity: waterDensity,
        surfacePressure: surfacePressure,
      );
      currentDepth = nextDepth;

      if (state.ceilingDepth(
            gf,
            waterDensity: waterDensity,
            surfacePressure: surfacePressure,
          ) >
          currentDepth + tolerance) {
        return false;
      }
    }

    return true;
  }

  /// Maximum gradient across all compartments at given depth
  double maxGradient(
    double depth, {
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    final ambientPressure =
        waterDensity.depthToPressure(depth, surfacePressure: surfacePressure);
    return compartments
        .map((c) => c.currentGradient(ambientPressure))
        .reduce((a, b) => math.max(a, b));
  }

  /// Calculate No Decompression Limit (NDL) at given depth
  ///
  /// Returns time in minutes until decompression is required
  /// Returns infinity if NDL > 999 minutes (essentially unlimited)
  double ndl({
    required double depth,
    required Gas gas,
    required double gfHigh,
    double ascentRate = defaultAscentRate,
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    // NDL is the maximum bottom time that still allows direct ascent to
    // surface (no mandatory stops) at the selected ascent rate and GF.
    if (!canDirectAscendToSurface(
      startDepth: depth,
      gas: gas,
      gf: gfHigh,
      ascentRate: ascentRate,
      waterDensity: waterDensity,
      surfacePressure: surfacePressure,
    )) {
      return 0.0;
    }

    const maxNdlMinutes = 999.0;
    const coarseStep = 1.0;

    var elapsed = 0.0;
    var safeState = this;

    while (elapsed < maxNdlMinutes) {
      final nextState = safeState.loadConstantDepth(
        depth: depth,
        minutes: coarseStep,
        gas: gas,
        waterDensity: waterDensity,
        surfacePressure: surfacePressure,
      );

      final nextElapsed = elapsed + coarseStep;
      if (!nextState.canDirectAscendToSurface(
        startDepth: depth,
        gas: gas,
        gf: gfHigh,
        ascentRate: ascentRate,
        waterDensity: waterDensity,
        surfacePressure: surfacePressure,
      )) {
        // Refine boundary inside last 1-minute window.
        var low = elapsed;
        var high = nextElapsed;
        var lowState = safeState;

        for (var i = 0; i < 12; i++) {
          final mid = (low + high) / 2.0;
          final delta = mid - low;
          final midState = lowState.loadConstantDepth(
            depth: depth,
            minutes: delta,
            gas: gas,
            waterDensity: waterDensity,
            surfacePressure: surfacePressure,
          );

          if (midState.canDirectAscendToSurface(
            startDepth: depth,
            gas: gas,
            gf: gfHigh,
            ascentRate: ascentRate,
            waterDensity: waterDensity,
            surfacePressure: surfacePressure,
          )) {
            low = mid;
            lowState = midState;
          } else {
            high = mid;
          }
        }

        return low;
      }

      safeState = nextState;
      elapsed = nextElapsed;
    }

    return double.infinity;
  }

  /// Tissue state after breathing air at the surface for [minutes]
  ///
  /// [surfacePressure] is the pressure where the interval is spent.
  DiverState afterSurfaceInterval({
    required double minutes,
    double surfacePressure = defaultSurfacePressure,
  }) {
    if (!(minutes >= 0)) {
      throw ArgumentError('Surface interval must not be negative');
    }
    return loadConstantDepth(
      depth: 0,
      minutes: minutes,
      gas: Gas.air,
      surfacePressure: surfacePressure,
    );
  }

  /// Apply gas loading for time at constant depth
  DiverState loadConstantDepth({
    required double depth,
    required double minutes,
    required Gas gas,
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    final newCompartments = compartments
        .map(
          (c) => c.loadConstantDepth(
            depth: depth,
            minutes: minutes,
            gas: gas,
            waterDensity: waterDensity,
            surfacePressure: surfacePressure,
          ),
        )
        .toList();
    return DiverState._(newCompartments);
  }

  /// Apply gas loading during depth change
  DiverState loadDepthChange({
    required double startDepth,
    required double endDepth,
    required double rate,
    required Gas gas,
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    final newCompartments = compartments
        .map(
          (c) => c.loadDepthChange(
            startDepth: startDepth,
            endDepth: endDepth,
            rate: rate,
            gas: gas,
            waterDensity: waterDensity,
            surfacePressure: surfacePressure,
          ),
        )
        .toList();
    return DiverState._(newCompartments);
  }

  /// Get tissue loading summary for debugging
  ///
  /// Ceilings here and in [toString] assume sea level and EN13319 water.
  String get summary {
    final buffer = StringBuffer('DiverState:\n');
    for (final c in compartments) {
      final ceiling = c.ceilingDepth(0.7);
      buffer.writeln('  ${c.data.number}: pN2=${c.pN2.toStringAsFixed(3)}, '
          'pHe=${c.pHe.toStringAsFixed(3)}, '
          'ceiling@GF70=${ceiling.toStringAsFixed(1)}m');
    }
    return buffer.toString();
  }

  @override
  String toString() =>
      'DiverState(ceiling=${ceilingDepth(0.7).toStringAsFixed(1)}m)';
}
