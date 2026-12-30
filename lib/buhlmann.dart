// Copyright 2026 Patryk Wasiewicz
// SPDX-License-Identifier: Apache-2.0

/// Bühlmann ZHL-16C Decompression Algorithm
///
/// A pure Dart implementation of the Bühlmann ZHL-16C decompression model
/// with Gradient Factor support.
///
/// ## Features
///
/// - Full ZHL-16C 16-compartment model
/// - Gradient Factor (GF Low/High) support
/// - Multi-gas planning (Nitrox, Trimix)
/// - NDL (No Decompression Limit) calculation
/// - Full decompression schedule generation
///
/// ## Example
///
/// ```dart
/// import 'package:buhlmann/buhlmann.dart';
///
/// void main() {
///   final algo = BuhlmannAlgorithm();
///
///   // Calculate NDL
///   final ndl = algo.calculateNdl(
///     depth: 30,
///     gas: Gas.air,
///     gfHigh: 0.85,
///   );
///   print('NDL at 30m on air: ${ndl.toStringAsFixed(0)} min');
///
///   // Single depth dive with proper gas types
///   final result = algo.calculateDecoSchedule(DivePlanInput(
///     depth: 40,
///     bottomTime: 25,
///     gfLow: 0.30,
///     gfHigh: 0.70,
///     gases: [
///       GasSwitch(gas: Gas.trimix(21, 35), type: GasType.bottom),
///       GasSwitch(gas: Gas.nitrox(50), type: GasType.deco, switchDepth: 21),
///     ],
///   ));
///   print(result);
///
///   // Multi-level dive
///   final multiLevel = algo.calculateDecoSchedule(DivePlanInput.multiLevel(
///     levels: [
///       DiveLevel(depth: 25, time: 10),
///       DiveLevel(depth: 35, time: 15),
///     ],
///     gfLow: 0.30,
///     gfHigh: 0.70,
///     gases: [GasSwitch(gas: Gas.air)],
///   ));
///   print(multiLevel);
/// }
/// ```
///
/// ## Safety Warning
///
/// This library is provided for educational and planning purposes.
/// Decompression calculations involve inherent risks. Always:
/// - Use multiple sources for dive planning
/// - Dive with a certified computer as primary
/// - Follow conservative gradient factors
/// - Never exceed your training and experience
library buhlmann;

// Public API exports
export 'src/constants.dart'
    show
        WaterDensity,
        defaultWaterDensity,
        waterVaporPressure,
        surfacePressure,
        defaultSurfacePressure,
        minSurfacePressure,
        maxSurfacePressure,
        surfacePressureAtAltitude,
        seawaterDensity,
        freshwaterDensity,
        defaultDescentRate,
        defaultAscentRate,
        decoAscentRate;

export 'src/gas.dart' show Gas;

export 'src/compartment.dart' show TissueCompartment;

export 'src/diver_state.dart' show DiverState;

export 'src/dive_plan.dart'
    show
        DiveLevel,
        DivePlanInput,
        DivePlanResult,
        DiveSegment,
        SegmentType,
        GasSwitch,
        GasType;

export 'src/algorithm.dart' show BuhlmannAlgorithm;
