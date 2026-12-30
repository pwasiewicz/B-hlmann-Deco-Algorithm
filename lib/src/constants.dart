// Copyright 2026 Patryk Wasiewicz
// SPDX-License-Identifier: Apache-2.0

/// ZHL-16C Compartment coefficients
///
/// Sources:
/// - Bühlmann, A.A. "Decompression-Decompression Sickness" (1984)
/// - Erik C. Baker's "Understanding M-values" (1998)
///   https://www.shearwater.com/wp-content/uploads/2019/05/understanding_m-values.pdf
/// - diy-zhl reference implementation (MIT): https://github.com/dmaziuk/diy-zhl
/// - Subsurface divelog (GPL): https://github.com/subsurface/subsurface
/// - streit.cc ZHL tables: https://www.streit.cc/extern/saett/saett_faq_e.html
///
/// Note: ZHL-16C uses 4.0 min half-time for compartment 1 (vs 5.0 min in ZHL-16B)
/// ZHL-16C is designed for dive computers, ZHL-16B for table generation.
/// Helium coefficients are from ZHL-16A (same across all variants).
library;

import 'dart:math' as math;

/// Water vapor pressure in lungs at 37°C (bar)
const double waterVaporPressure = 0.0627;

/// CO2 pressure in lungs (bar) - respiratory quotient adjustment
const double respiratoryQuotient = 0.01;

/// Surface pressure at sea level used by default (bar)
const double surfacePressure = 1.0;

/// Default for parameters named `surfacePressure`, which shadow the constant
const double defaultSurfacePressure = surfacePressure;

/// Lowest supported surface pressure (bar), about 7000 m above sea level
const double minSurfacePressure = 0.4;

/// Highest supported surface pressure (bar), below sea level such as the Dead Sea
const double maxSurfacePressure = 1.2;

/// Mean sea level pressure in the standard atmosphere (bar)
const double standardSeaLevelPressure = 1.01325;

/// Oxygen fraction in air
const double airOxygenFraction = 0.21;

/// Surface pressure (bar) at an altitude, from the ISA standard atmosphere
///
/// Weather shifts the real value by a few percent, so prefer a barometer reading.
/// Throws [ArgumentError] outside -500 to 7000 m.
double surfacePressureAtAltitude(double altitudeMeters) {
  if (!(altitudeMeters >= -500 && altitudeMeters <= 7000)) {
    throw ArgumentError('Altitude must be between -500 and 7000 m');
  }
  const lapseFactor = 2.25577e-5; // temperature lapse / sea level temperature
  const exponent = 5.25588; // g * M / (R * temperature lapse)
  return standardSeaLevelPressure *
      math.pow(1 - lapseFactor * altitudeMeters, exponent);
}

/// Validation error for a surface pressure, or null if it is supported
String? validateSurfacePressure(double pressure) {
  if (pressure >= minSurfacePressure && pressure <= maxSurfacePressure) {
    return null;
  }
  return 'Surface pressure must be between $minSurfacePressure and '
      '$maxSurfacePressure bar';
}

/// Lowest ppO2 accepted at a given surface pressure (bar)
///
/// Air itself falls below [minBreathablePpO2] above roughly 1400 m, so a gas is
/// also accepted when it is no leaner than the air at the surface.
double minPpO2AtSurfacePressure(double surfacePressure) =>
    math.min(minBreathablePpO2, airOxygenFraction * surfacePressure);

/// Water density setting for depth/pressure calculations
enum WaterDensity {
  /// Fresh water: 1000 kg/m³ → 0.0980 bar/m
  /// 10.2m fresh water ≈ 1 bar gauge pressure
  fresh(0.0980),

  /// EN13319 standard: 1020 kg/m³ → 0.1000 bar/m
  /// European standard for dive computers (compromise between fresh/salt)
  /// 10.0m ≈ 1 bar gauge pressure
  en13319(0.1000),

  /// Salt water: 1030 kg/m³ → 0.1010 bar/m
  /// 9.9m salt water ≈ 1 bar gauge pressure
  salt(0.1010);

  /// Pressure per meter (bar/m)
  final double barPerMeter;

  const WaterDensity(this.barPerMeter);

  /// Convert depth (meters) to ambient pressure (bar)
  double depthToPressure(
    double depth, {
    double surfacePressure = defaultSurfacePressure,
  }) =>
      depth * barPerMeter + surfacePressure;

  /// Convert ambient pressure (bar) to depth (meters)
  double pressureToDepth(
    double pressure, {
    double surfacePressure = defaultSurfacePressure,
  }) =>
      (pressure - surfacePressure) / barPerMeter;
}

/// Default water density (EN13319 standard)
const WaterDensity defaultWaterDensity = WaterDensity.en13319;

/// Legacy constant for backwards compatibility
/// @deprecated Use WaterDensity.salt.barPerMeter instead
const double seawaterDensity = 0.1;

/// Legacy constant for backwards compatibility
/// @deprecated Use WaterDensity.fresh.barPerMeter instead
const double freshwaterDensity = 0.097;

/// Lowest ppO2 considered breathable (bar)
const double minBreathablePpO2 = 0.18;

/// Tolerance for comparing ppO2 values (bar) and depths (meters)
const double comparisonTolerance = 1e-9;

/// Vertical spacing between stops (meters)
const double stopInterval = 3.0;

/// Longest single deco stop the planner will schedule (minutes)
const double maxStopMinutes = 300.0;

/// Standard descent rate (m/min)
const double defaultDescentRate = 20.0;

/// Standard ascent rate (m/min)
const double defaultAscentRate = 9.0;

/// Deco stop ascent rate (m/min)
const double decoAscentRate = 3.0;

/// Natural log of 2 - used in Schreiner equation
final double ln2 = math.log(2);

/// ZHL-16C Tissue compartment data
///
/// Each compartment has:
/// - N2 half-time (minutes)
/// - He half-time (minutes)
/// - N2 'a' coefficient (bar)
/// - N2 'b' coefficient (dimensionless)
/// - He 'a' coefficient (bar)
/// - He 'b' coefficient (dimensionless)
class CompartmentData {
  final int number;
  final double n2HalfTime;
  final double heHalfTime;
  final double n2A;
  final double n2B;
  final double heA;
  final double heB;

  const CompartmentData({
    required this.number,
    required this.n2HalfTime,
    required this.heHalfTime,
    required this.n2A,
    required this.n2B,
    required this.heA,
    required this.heB,
  });

  /// N2 time constant k = ln(2) / half_time
  double get n2K => ln2 / n2HalfTime;

  /// He time constant k = ln(2) / half_time
  double get heK => ln2 / heHalfTime;
}

/// ZHL-16C compartment coefficients
///
/// Values from Bühlmann's original publication with minor corrections
/// as used in most modern implementations (Subsurface, MultiDeco, etc.)
const List<CompartmentData> zhl16cCompartments = [
  CompartmentData(number: 1,  n2HalfTime: 4.0,   heHalfTime: 1.51,   n2A: 1.2599, n2B: 0.5050, heA: 1.7424, heB: 0.4245),
  CompartmentData(number: 2,  n2HalfTime: 8.0,   heHalfTime: 3.02,   n2A: 1.0000, n2B: 0.6514, heA: 1.3830, heB: 0.5747),
  CompartmentData(number: 3,  n2HalfTime: 12.5,  heHalfTime: 4.72,   n2A: 0.8618, n2B: 0.7222, heA: 1.1919, heB: 0.6527),
  CompartmentData(number: 4,  n2HalfTime: 18.5,  heHalfTime: 6.99,   n2A: 0.7562, n2B: 0.7825, heA: 1.0458, heB: 0.7223),
  CompartmentData(number: 5,  n2HalfTime: 27.0,  heHalfTime: 10.21,  n2A: 0.6200, n2B: 0.8126, heA: 0.9220, heB: 0.7582),
  CompartmentData(number: 6,  n2HalfTime: 38.3,  heHalfTime: 14.48,  n2A: 0.5043, n2B: 0.8434, heA: 0.8205, heB: 0.7957),
  CompartmentData(number: 7,  n2HalfTime: 54.3,  heHalfTime: 20.53,  n2A: 0.4410, n2B: 0.8693, heA: 0.7305, heB: 0.8279),
  CompartmentData(number: 8,  n2HalfTime: 77.0,  heHalfTime: 29.11,  n2A: 0.4000, n2B: 0.8910, heA: 0.6502, heB: 0.8553),
  CompartmentData(number: 9,  n2HalfTime: 109.0, heHalfTime: 41.20,  n2A: 0.3750, n2B: 0.9092, heA: 0.5950, heB: 0.8757),
  CompartmentData(number: 10, n2HalfTime: 146.0, heHalfTime: 55.19,  n2A: 0.3500, n2B: 0.9222, heA: 0.5545, heB: 0.8903),
  CompartmentData(number: 11, n2HalfTime: 187.0, heHalfTime: 70.69,  n2A: 0.3295, n2B: 0.9319, heA: 0.5333, heB: 0.8997),
  CompartmentData(number: 12, n2HalfTime: 239.0, heHalfTime: 90.34,  n2A: 0.3065, n2B: 0.9403, heA: 0.5189, heB: 0.9073),
  CompartmentData(number: 13, n2HalfTime: 305.0, heHalfTime: 115.29, n2A: 0.2835, n2B: 0.9477, heA: 0.5181, heB: 0.9122),
  CompartmentData(number: 14, n2HalfTime: 390.0, heHalfTime: 147.42, n2A: 0.2610, n2B: 0.9544, heA: 0.5176, heB: 0.9171),
  CompartmentData(number: 15, n2HalfTime: 498.0, heHalfTime: 188.24, n2A: 0.2480, n2B: 0.9602, heA: 0.5172, heB: 0.9217),
  CompartmentData(number: 16, n2HalfTime: 635.0, heHalfTime: 240.03, n2A: 0.2327, n2B: 0.9653, heA: 0.5119, heB: 0.9267),
];
