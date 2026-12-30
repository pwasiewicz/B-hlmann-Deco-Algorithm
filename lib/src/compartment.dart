// Copyright 2026 Patryk Wasiewicz
// SPDX-License-Identifier: Apache-2.0

/// Tissue compartment state and calculations
library;

import 'dart:math' as math;
import 'constants.dart';
import 'gas.dart';

/// Represents the state of a single tissue compartment
///
/// Immutable - all operations return new instances
class TissueCompartment {
  /// Compartment data (half-times, coefficients)
  final CompartmentData data;

  /// Current N2 pressure in tissue (bar)
  final double pN2;

  /// Current He pressure in tissue (bar)
  final double pHe;

  const TissueCompartment({
    required this.data,
    required this.pN2,
    required this.pHe,
  });

  /// Create compartment saturated at surface with air
  factory TissueCompartment.saturatedAtSurface(
    CompartmentData data, {
    double surfacePressure = defaultSurfacePressure,
  }) {
    // Surface saturation with air (78% N2)
    // Alveolar pressure = (ambient - water vapor) * fraction
    final pN2 = 0.79 * (surfacePressure - waterVaporPressure);
    return TissueCompartment(data: data, pN2: pN2, pHe: 0.0);
  }

  /// Total inert gas pressure
  double get pInert => pN2 + pHe;

  /// Combined 'a' coefficient for current gas loading (Bühlmann)
  ///
  /// Weighted by relative inert gas pressures
  double get combinedA {
    if (pInert == 0) return data.n2A;
    return (pN2 * data.n2A + pHe * data.heA) / pInert;
  }

  /// Combined 'b' coefficient for current gas loading (Bühlmann)
  double get combinedB {
    if (pInert == 0) return data.n2B;
    return (pN2 * data.n2B + pHe * data.heB) / pInert;
  }

  /// M-value (maximum tolerable tissue pressure) at given ambient pressure
  ///
  /// M = a + ambient_pressure / b
  double mValue(double ambientPressure) {
    return combinedA + ambientPressure / combinedB;
  }

  /// M-value with gradient factor applied
  ///
  /// [gf] - Gradient factor (0.0 - 1.0), e.g., 0.7 for GF 70%
  /// [ambientPressure] - Current ambient pressure (bar)
  double mValueGf(double ambientPressure, double gf) {
    final m0 = ambientPressure; // Ambient is the "safe" M-value
    final mFull = mValue(ambientPressure);
    // Interpolate: M_gf = M0 + GF * (M_full - M0)
    return m0 + gf * (mFull - m0);
  }

  /// Calculate ceiling depth (minimum safe depth) in meters
  ///
  /// [gf] - Gradient factor to use
  /// [waterDensity] - Water density for pressure calculation
  /// Returns 0 if no decompression required
  double ceilingDepth(
    double gf, {
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    // Ceiling pressure = (pInert - a * gf) * b / (gf + b - gf * b)
    // Simplified: ceiling = (pInert - a * gf) / (gf/b + 1 - gf)
    final ceiling = (pInert - combinedA * gf) / (gf / combinedB + 1 - gf);

    if (ceiling <= surfacePressure) {
      return 0.0;
    }

    // Convert pressure to depth (meters)
    return waterDensity.pressureToDepth(
      ceiling,
      surfacePressure: surfacePressure,
    );
  }

  /// Gradient factor currently used (how close to M-value)
  ///
  /// Returns value 0.0-1.0+ where 1.0 = at M-value limit
  double currentGradient(double ambientPressure) {
    final m0 = ambientPressure;
    final mFull = mValue(ambientPressure);
    if (mFull == m0) return 0.0;
    return (pInert - m0) / (mFull - m0);
  }

  /// Calculate tissue loading after time at constant depth
  ///
  /// Uses Schreiner equation for exponential gas exchange
  /// P(t) = P_alv + (P_0 - P_alv) * e^(-k*t)
  TissueCompartment loadConstantDepth({
    required double depth,
    required double minutes,
    required Gas gas,
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    final ppN2Alv = gas.ppN2Alveolar(
      depth,
      waterDensity: waterDensity,
      surfacePressure: surfacePressure,
    );
    final ppHeAlv = gas.ppHeAlveolar(
      depth,
      waterDensity: waterDensity,
      surfacePressure: surfacePressure,
    );

    final newPN2 = _schreiner(pN2, ppN2Alv, data.n2K, minutes);
    final newPHe = _schreiner(pHe, ppHeAlv, data.heK, minutes);

    return TissueCompartment(data: data, pN2: newPN2, pHe: newPHe);
  }

  /// Calculate tissue loading during depth change (ascent/descent)
  ///
  /// Uses Schreiner equation for linear pressure change
  TissueCompartment loadDepthChange({
    required double startDepth,
    required double endDepth,
    required double rate, // m/min (positive = descent, negative = ascent)
    required Gas gas,
    WaterDensity waterDensity = defaultWaterDensity,
    double surfacePressure = defaultSurfacePressure,
  }) {
    if (rate == 0 || startDepth == endDepth) {
      return this;
    }

    final minutes = (endDepth - startDepth).abs() / rate.abs();
    if (minutes == 0) return this;

    // For depth changes, we use the Schreiner equation with rate term
    // This is more accurate than averaging
    final ppN2Start = gas.ppN2Alveolar(
      startDepth,
      waterDensity: waterDensity,
      surfacePressure: surfacePressure,
    );
    final ppN2End = gas.ppN2Alveolar(
      endDepth,
      waterDensity: waterDensity,
      surfacePressure: surfacePressure,
    );
    final ppHeStart = gas.ppHeAlveolar(
      startDepth,
      waterDensity: waterDensity,
      surfacePressure: surfacePressure,
    );
    final ppHeEnd = gas.ppHeAlveolar(
      endDepth,
      waterDensity: waterDensity,
      surfacePressure: surfacePressure,
    );

    final n2Rate = (ppN2End - ppN2Start) / minutes;
    final heRate = (ppHeEnd - ppHeStart) / minutes;

    final newPN2 =
        _schreinerWithRate(pN2, ppN2Start, n2Rate, data.n2K, minutes);
    final newPHe =
        _schreinerWithRate(pHe, ppHeStart, heRate, data.heK, minutes);

    return TissueCompartment(data: data, pN2: newPN2, pHe: newPHe);
  }

  /// Schreiner equation for constant alveolar pressure
  double _schreiner(double p0, double pAlv, double k, double t) {
    return pAlv + (p0 - pAlv) * math.exp(-k * t);
  }

  /// Schreiner equation with linear rate of change
  ///
  /// P(t) = P_alv_0 + R*(t - 1/k) + (P_0 - P_alv_0 + R/k) * e^(-k*t)
  double _schreinerWithRate(
    double p0,
    double pAlv0,
    double rate,
    double k,
    double t,
  ) {
    return pAlv0 +
        rate * (t - 1 / k) +
        (p0 - pAlv0 + rate / k) * math.exp(-k * t);
  }

  /// Time to reach a specific gas loading (for NDL calculation)
  ///
  /// Returns time in minutes, or infinity if target cannot be reached
  double timeToLoading({
    required double targetPN2,
    required double ppN2Alv,
  }) {
    // From Schreiner: target = pAlv + (p0 - pAlv) * e^(-k*t)
    // Solve for t: t = -ln((target - pAlv)/(p0 - pAlv)) / k

    final diff = targetPN2 - ppN2Alv;
    final initial = pN2 - ppN2Alv;

    if (initial == 0) {
      return double.infinity;
    }

    final ratio = diff / initial;
    if (ratio <= 0) {
      return double.infinity; // Can't reach target
    }

    return -math.log(ratio) / data.n2K;
  }

  @override
  String toString() =>
      'Compartment ${data.number}: pN2=${pN2.toStringAsFixed(3)}, '
      'pHe=${pHe.toStringAsFixed(3)}, pInert=${pInert.toStringAsFixed(3)}';
}
