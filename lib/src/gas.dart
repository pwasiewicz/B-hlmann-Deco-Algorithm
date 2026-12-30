// Copyright 2026 Patryk Wasiewicz
// SPDX-License-Identifier: Apache-2.0

/// Gas mixture representation for decompression calculations
library;

import 'constants.dart';

/// Represents a breathing gas mixture
///
/// Immutable value object representing O2/N2/He fractions.
/// Fractions must sum to 1.0 (100%).
class Gas {
  /// Oxygen fraction (0.0 - 1.0)
  final double fO2;

  /// Helium fraction (0.0 - 1.0)
  final double fHe;

  /// Nitrogen fraction (calculated: 1 - fO2 - fHe)
  double get fN2 => 1.0 - fO2 - fHe;

  /// Create a gas mixture
  ///
  /// [fO2] - Oxygen fraction (0.0 - 1.0), e.g., 0.21 for 21%
  /// [fHe] - Helium fraction (0.0 - 1.0), e.g., 0.35 for 35%
  const Gas({
    required this.fO2,
    this.fHe = 0.0,
  })  : assert(fO2 >= 0.0 && fO2 <= 1.0, 'O2 fraction must be 0.0-1.0'),
        assert(fHe >= 0.0 && fHe <= 1.0, 'He fraction must be 0.0-1.0'),
        assert(fO2 + fHe <= 1.0, 'O2 + He cannot exceed 1.0');

  /// Standard air (21% O2, 79% N2)
  static const Gas air = Gas(fO2: 0.21);

  /// Pure oxygen
  static const Gas oxygen = Gas(fO2: 1.0);

  /// Create Nitrox (Enriched Air)
  ///
  /// [o2Percent] - Oxygen percentage, e.g., 32 for EAN32
  factory Gas.nitrox(int o2Percent) {
    return Gas(fO2: o2Percent / 100.0);
  }

  /// Create Trimix
  ///
  /// [o2Percent] - Oxygen percentage
  /// [hePercent] - Helium percentage
  factory Gas.trimix(int o2Percent, int hePercent) {
    return Gas(fO2: o2Percent / 100.0, fHe: hePercent / 100.0);
  }

  /// Maximum Operating Depth for this gas (meters)
  ///
  /// [maxPpO2] - Maximum partial pressure of O2 (default 1.4 bar for bottom, 1.6 for deco)
  /// [waterDensity] - Water density for pressure calculation (default EN13319)
  double mod({
    double maxPpO2 = 1.4,
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    // ppO2 = fO2 * ambientPressure
    // maxPpO2 = fO2 * (MOD * barPerMeter + surfacePressure)
    // MOD = (maxPpO2/fO2 - surfacePressure) / barPerMeter
    return ((maxPpO2 / fO2) - surfacePressure) / waterDensity.barPerMeter;
  }

  /// Equivalent Narcotic Depth (meters)
  ///
  /// Assumes N2 and O2 are equally narcotic (Narcotic Equivalent of Air model)
  /// He is considered non-narcotic
  double end(
    double depth, {
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    final ambientPressure =
        waterDensity.depthToPressure(depth, surfacePressure: surfacePressure);
    final narcoticFraction = fO2 + fN2; // He is not narcotic
    final narcoticPressure = narcoticFraction * ambientPressure;
    // END is depth where air would have same narcotic pressure
    return waterDensity.pressureToDepth(
      narcoticPressure,
      surfacePressure: surfacePressure,
    );
  }

  /// Partial pressure of O2 at given depth
  double ppO2(
    double depth, {
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    final ambientPressure =
        waterDensity.depthToPressure(depth, surfacePressure: surfacePressure);
    return fO2 * ambientPressure;
  }

  /// Partial pressure of N2 at given depth (alveolar, accounting for water vapor)
  double ppN2Alveolar(
    double depth, {
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    final ambientPressure =
        waterDensity.depthToPressure(depth, surfacePressure: surfacePressure);
    return fN2 * (ambientPressure - waterVaporPressure);
  }

  /// Partial pressure of He at given depth (alveolar, accounting for water vapor)
  double ppHeAlveolar(
    double depth, {
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    final ambientPressure =
        waterDensity.depthToPressure(depth, surfacePressure: surfacePressure);
    return fHe * (ambientPressure - waterVaporPressure);
  }

  /// Check if gas is breathable at given depth
  ///
  /// Returns null if OK, or an error message if not
  String? validateAtDepth(
    double depth, {
    double maxPpO2 = 1.4,
    double? minPpO2,
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    final ppO2AtDepth = ppO2(
      depth,
      waterDensity: waterDensity,
      surfacePressure: surfacePressure,
    );
    if (ppO2AtDepth > maxPpO2) {
      return 'ppO2 too high: ${ppO2AtDepth.toStringAsFixed(2)} bar (max $maxPpO2)';
    }
    // Tolerance only for the default, which may equal the ppO2 of air exactly.
    final minimum = minPpO2 ??
        minPpO2AtSurfacePressure(surfacePressure) - comparisonTolerance;
    if (ppO2AtDepth < minimum) {
      return 'ppO2 too low: ${ppO2AtDepth.toStringAsFixed(2)} bar (min ${minimum.toStringAsFixed(2)})';
    }
    return null;
  }

  /// Human-readable name
  String get name {
    final o2 = (fO2 * 100).round();
    final he = (fHe * 100).round();

    if (fHe > 0) {
      return 'Tx $o2/$he';
    } else if (o2 == 21) {
      return 'Air';
    } else if (o2 == 100) {
      return 'O2';
    } else {
      return 'EAN$o2';
    }
  }

  @override
  String toString() => 'Gas($name: O2=${(fO2 * 100).round()}%, '
      'N2=${(fN2 * 100).round()}%, He=${(fHe * 100).round()}%)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Gas &&
          runtimeType == other.runtimeType &&
          fO2 == other.fO2 &&
          fHe == other.fHe;

  @override
  int get hashCode => fO2.hashCode ^ fHe.hashCode;
}
