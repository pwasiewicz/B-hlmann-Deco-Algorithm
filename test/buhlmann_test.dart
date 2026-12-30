// Copyright 2026 Patryk Wasiewicz
// SPDX-License-Identifier: Apache-2.0

import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:buhlmann/buhlmann.dart';

void main() {
  double decoMinutesAtDepth(DivePlanResult result, double depth) {
    return result.decoStops
        .where((s) => (s.startDepth - depth).abs() < 0.01)
        .fold(0.0, (sum, s) => sum + s.duration);
  }

  group('Gas', () {
    test('air has correct fractions', () {
      expect(Gas.air.fO2, equals(0.21));
      expect(Gas.air.fN2, closeTo(0.79, 0.001));
      expect(Gas.air.fHe, equals(0.0));
    });

    test('nitrox factory creates correct gas', () {
      final ean32 = Gas.nitrox(32);
      expect(ean32.fO2, equals(0.32));
      expect(ean32.fN2, closeTo(0.68, 0.001));
    });

    test('trimix factory creates correct gas', () {
      final tx2135 = Gas.trimix(21, 35);
      expect(tx2135.fO2, equals(0.21));
      expect(tx2135.fHe, equals(0.35));
      expect(tx2135.fN2, closeTo(0.44, 0.001));
    });

    test('MOD calculation is correct for air', () {
      // ppO2 = 0.21 * (MOD/10 + 1) = 1.4
      // MOD = (1.4/0.21 - 1) * 10 = 56.67m
      expect(Gas.air.mod(maxPpO2: 1.4), closeTo(56.67, 0.1));
    });

    test('MOD calculation is correct for EAN32', () {
      // ppO2 = 0.32 * (MOD/10 + 1) = 1.4
      // MOD = (1.4/0.32 - 1) * 10 = 33.75m
      final ean32 = Gas.nitrox(32);
      expect(ean32.mod(maxPpO2: 1.4), closeTo(33.75, 0.1));
    });

    test('MOD calculation for O2 at 1.6', () {
      // ppO2 = 1.0 * (MOD/10 + 1) = 1.6
      // MOD = (1.6 - 1) * 10 = 6m
      expect(Gas.oxygen.mod(maxPpO2: 1.6), closeTo(6.0, 0.1));
    });

    test('ppO2 at depth', () {
      // At 30m: ppO2 = 0.21 * (30/10 + 1) = 0.21 * 4 = 0.84
      expect(Gas.air.ppO2(30), closeTo(0.84, 0.01));
    });

    test('END calculation for trimix', () {
      final tx2135 = Gas.trimix(21, 35);
      // At 50m: narcotic fraction = 0.21 + 0.44 = 0.65
      // Narcotic pressure = 0.65 * 6 = 3.9 bar
      // END = (3.9 - 1) * 10 = 29m
      expect(tx2135.end(50), closeTo(29, 1));
    });

    test('gas names are correct', () {
      expect(Gas.air.name, equals('Air'));
      expect(Gas.oxygen.name, equals('O2'));
      expect(Gas.nitrox(32).name, equals('EAN32'));
      expect(Gas.trimix(21, 35).name, equals('Tx 21/35'));
    });
  });

  group('DiverState', () {
    test('surface saturated diver has correct N2 loading', () {
      final diver = DiverState.surfaceSaturated();
      // At surface: ppN2 = 0.79 * (1.0 - 0.0627) ≈ 0.74
      final compartment = diver.compartments.first;
      expect(compartment.pN2, closeTo(0.74, 0.01));
      expect(compartment.pHe, equals(0.0));
    });

    test('surface saturated diver can surface', () {
      final diver = DiverState.surfaceSaturated();
      expect(diver.canSurface(1.0), isTrue);
      expect(diver.ceilingDepth(1.0), equals(0.0));
    });
  });

  group('BuhlmannAlgorithm - NDL', () {
    const algo = BuhlmannAlgorithm();

    // NOTE: Bühlmann ZHL-16C gives longer NDLs than PADI RDP (DSAT algorithm)
    // especially at shallower depths. These values are cross-referenced with
    // Subsurface and other Bühlmann implementations.

    test('NDL at 12m on air (GF 100) is approximately 178 min', () {
      // Bühlmann ZHL-16C reference (PADI DSAT would be ~147 min)
      final ndl = algo.calculateNdl(depth: 12, gas: Gas.air, gfHigh: 1.0);
      expect(ndl, inInclusiveRange(170, 190));
    });

    test('NDL at 18m on air (GF 100) is approximately 56 min', () {
      // Bühlmann ZHL-16C - similar to PADI at this depth
      final ndl = algo.calculateNdl(depth: 18, gas: Gas.air, gfHigh: 1.0);
      expect(ndl, inInclusiveRange(50, 65));
    });

    test('NDL at 30m on air (GF 100) is approximately 16-20 min', () {
      // Bühlmann ZHL-16C: ~15-20 min depending on implementation details
      // (descent rate, water vapor pressure handling, etc.)
      final ndl = algo.calculateNdl(depth: 30, gas: Gas.air, gfHigh: 1.0);
      expect(ndl, inInclusiveRange(14, 22));
    });

    test('NDL at 40m on air (GF 100) is approximately 9 min', () {
      // Bühlmann ZHL-16C - similar to PADI at this depth
      final ndl = algo.calculateNdl(depth: 40, gas: Gas.air, gfHigh: 1.0);
      expect(ndl, inInclusiveRange(7, 12));
    });

    test('NDL decreases with lower GF High', () {
      final ndlGf100 = algo.calculateNdl(depth: 30, gas: Gas.air, gfHigh: 1.0);
      final ndlGf85 = algo.calculateNdl(depth: 30, gas: Gas.air, gfHigh: 0.85);
      final ndlGf70 = algo.calculateNdl(depth: 30, gas: Gas.air, gfHigh: 0.70);

      expect(ndlGf85, lessThan(ndlGf100));
      expect(ndlGf70, lessThan(ndlGf85));
    });

    test('NDL on nitrox is longer than air at same depth', () {
      final ndlAir = algo.calculateNdl(depth: 30, gas: Gas.air, gfHigh: 1.0);
      final ndlEan32 = algo.calculateNdl(depth: 30, gas: Gas.nitrox(32), gfHigh: 1.0);

      expect(ndlEan32, greaterThan(ndlAir));
    });

    test('existing helium loading lowers NDL (He must affect NDL)', () {
      final baseline = DiverState.surfaceSaturated();
      final heLoaded = DiverState.fromCompartments(
        baseline.compartments
            .map(
              (c) => TissueCompartment(
                data: c.data,
                pN2: c.pN2,
                pHe: c.pHe + 0.40,
              ),
            )
            .toList(),
      );

      final ndlBaseline = algo.calculateNdl(
        depth: 30,
        gas: Gas.air,
        gfHigh: 1.0,
        initialState: baseline,
      );
      final ndlWithHe = algo.calculateNdl(
        depth: 30,
        gas: Gas.air,
        gfHigh: 1.0,
        initialState: heLoaded,
      );

      expect(ndlWithHe, lessThan(ndlBaseline));
    });

    test('NDL is close to deco transition in full schedule', () {
      final ndl = algo.calculateNdl(depth: 30, gas: Gas.air, gfHigh: 1.0);
      final from = math.max(0.0, ndl - 8.0);
      final to = ndl + 8.0;

      double? firstDecoTime;
      for (var t = from; t <= to; t += 0.25) {
        final plan = algo.calculateDecoSchedule(DivePlanInput(
          depth: 30,
          bottomTime: t,
          gfLow: 1.0,
          gfHigh: 1.0,
          gases: [const GasSwitch(gas: Gas.air)],
        ),);
        if (plan.requiresDeco) {
          firstDecoTime = t;
          break;
        }
      }

      expect(firstDecoTime, isNotNull);
      // Full schedule is slightly more conservative (3m stop grid + minute stop
      // quantization), but transition should stay close to NDL estimate.
      expect((firstDecoTime! - ndl).abs(), lessThanOrEqualTo(3.0));
    });
  });

  group('BuhlmannAlgorithm - Deco Schedule', () {
    const algo = BuhlmannAlgorithm();

    test('shallow no-deco dive has no stops', () {
      // Using GF 100/100 (no gradient factor reduction) for clear no-deco test
      // With conservative GF like 30/85, even NDL dives may require stops
      final result = algo.calculateDecoSchedule(const DivePlanInput(
        depth: 18,
        bottomTime: 30,
        gfLow: 1.0,
        gfHigh: 1.0,
        gases: [GasSwitch(gas: Gas.air)],
      ),);

      expect(result.requiresDeco, isFalse);
      expect(result.decoStops, isEmpty);
    });

    test('deep dive with bottom time > NDL requires deco', () {
      final result = algo.calculateDecoSchedule(const DivePlanInput(
        depth: 40,
        bottomTime: 25,
        gfLow: 0.30,
        gfHigh: 0.70,
        gases: [GasSwitch(gas: Gas.air)],
      ),);

      expect(result.requiresDeco, isTrue);
      expect(result.decoStops, isNotEmpty);
    });

    test('conservative GF results in longer deco', () {
      final conservative = algo.calculateDecoSchedule(const DivePlanInput(
        depth: 40,
        bottomTime: 20,
        gfLow: 0.30,
        gfHigh: 0.70,
        gases: [GasSwitch(gas: Gas.air)],
      ),);

      final aggressive = algo.calculateDecoSchedule(const DivePlanInput(
        depth: 40,
        bottomTime: 20,
        gfLow: 0.50,
        gfHigh: 0.85,
        gases: [GasSwitch(gas: Gas.air)],
      ),);

      expect(conservative.totalDecoTime, greaterThanOrEqualTo(aggressive.totalDecoTime));
    });

    test('deco gas reduces total deco time', () {
      final airOnly = algo.calculateDecoSchedule(const DivePlanInput(
        depth: 40,
        bottomTime: 25,
        gfLow: 0.30,
        gfHigh: 0.70,
        gases: [GasSwitch(gas: Gas.air)],
      ),);

      final withDecoGas = algo.calculateDecoSchedule(DivePlanInput(
        depth: 40,
        bottomTime: 25,
        gfLow: 0.30,
        gfHigh: 0.70,
        gases: [
          const GasSwitch(gas: Gas.air, type: GasType.bottom),
          GasSwitch(gas: Gas.nitrox(50), type: GasType.deco, switchDepth: 21),
        ],
      ),);

      expect(withDecoGas.totalDecoTime, lessThan(airOnly.totalDecoTime));
    });

    test('all segments are sequential', () {
      final result = algo.calculateDecoSchedule(const DivePlanInput(
        depth: 35,
        bottomTime: 20,
        gfLow: 0.30,
        gfHigh: 0.70,
        gases: [GasSwitch(gas: Gas.air)],
      ),);

      for (int i = 1; i < result.segments.length; i++) {
        expect(
          result.segments[i].startRuntime,
          closeTo(result.segments[i - 1].endRuntime, 0.01),
          reason: 'Segments must be sequential',
        );
      }
    });

    test('dive ends at surface', () {
      final result = algo.calculateDecoSchedule(const DivePlanInput(
        depth: 35,
        bottomTime: 20,
        gfLow: 0.30,
        gfHigh: 0.70,
        gases: [GasSwitch(gas: Gas.air)],
      ),);

      expect(result.segments.last.endDepth, equals(0.0));
    });
  });

  group('External reference profile comparisons', () {
    const algo = BuhlmannAlgorithm();

    test('Reference 1 (Subsurface): 20m/20min* air GF30/70 fresh', () {
      // Source:
      // https://github.com/NeoTech-Software/Abysner#compared-to-other-planners
      // Table values shown for Subsurface 6.0.5214-CICD-release.
      // In that table "20m/20min*" means 4 min descent + 16 min at depth.
      final result = algo.calculateDecoSchedule(const DivePlanInput(
        depth: 20,
        bottomTime: 16,
        gfLow: 0.30,
        gfHigh: 0.70,
        descentRate: 5,
        ascentRate: 5,
        lastStopDepth: 3,
        waterDensity: WaterDensity.fresh,
        gases: [GasSwitch(gas: Gas.air, type: GasType.bottom)],
      ),);

      expect(result.requiresDeco, isFalse);
      expect(result.runtime, closeTo(24.0, 1.0)); // reference: 24 min
      expect(result.tts, closeTo(4.0, 1.0)); // reference: 4 min
    });

    test('Reference 2 (Subsurface): 30m/30min* + EAN50 GF30/70 salt', () {
      // Source:
      // https://github.com/NeoTech-Software/Abysner#compared-to-other-planners
      // Reference plan 2, Subsurface table.
      // "30m/30min*" in table is 6 min descent + 24 min at depth.
      final result = algo.calculateDecoSchedule(DivePlanInput(
        depth: 30,
        bottomTime: 24,
        gfLow: 0.30,
        gfHigh: 0.70,
        descentRate: 5,
        ascentRate: 5,
        lastStopDepth: 6,
        waterDensity: WaterDensity.salt,
        gases: [
          const GasSwitch(gas: Gas.air, type: GasType.bottom),
          GasSwitch(gas: Gas.nitrox(50), type: GasType.deco, switchDepth: 21),
        ],
      ),);

      final decoAt9m = decoMinutesAtDepth(result, 9);
      final decoAt6m = decoMinutesAtDepth(result, 6);
      final shallowDeco = result.decoStops
          .where((s) => s.startDepth <= 9.0)
          .fold(0.0, (sum, s) => sum + s.duration);

      expect(result.runtime, inInclusiveRange(47.0, 52.0)); // ref: 48 min
      expect(result.requiresDeco, isTrue);
      // Our planner may skip a 9m stop and move that time to 6m/shallower.
      expect(decoAt9m, inInclusiveRange(0.0, 5.0)); // ref: 3 min
      expect(decoAt6m, inInclusiveRange(8.0, 14.0)); // ref: 11 min
      expect(shallowDeco, inInclusiveRange(10.0, 15.0)); // ref: ~14 min at <=9m
    });

    test('Reference 3 (Subsurface): 45m/15min* Tx21/35 + EAN50 GF30/70', () {
      // Source:
      // https://github.com/NeoTech-Software/Abysner#compared-to-other-planners
      // Reference plan 3, Subsurface table.
      // "45m/15min*" in table is 9 min descent + 6 min at depth.
      final result = algo.calculateDecoSchedule(DivePlanInput(
        depth: 45,
        bottomTime: 6,
        gfLow: 0.30,
        gfHigh: 0.70,
        descentRate: 5,
        ascentRate: 5,
        lastStopDepth: 3,
        waterDensity: WaterDensity.salt,
        gases: [
          GasSwitch(gas: Gas.trimix(21, 35), type: GasType.bottom),
          GasSwitch(gas: Gas.nitrox(50), type: GasType.deco, switchDepth: 21),
        ],
      ),);

      final decoAt6m = decoMinutesAtDepth(result, 6);
      final decoAt3m = decoMinutesAtDepth(result, 3);
      final shallowDeco = result.decoStops
          .where((s) => s.startDepth <= 6.0)
          .fold(0.0, (sum, s) => sum + s.duration);

      expect(result.runtime, inInclusiveRange(31.0, 34.5)); // ref: 32 min
      expect(result.requiresDeco, isTrue);
      // Stop distribution can shift by ~1 minute between implementations.
      expect(decoAt6m, inInclusiveRange(1.5, 6.5)); // ref: 5 min
      expect(decoAt3m, inInclusiveRange(3.0, 7.0)); // ref: 5 min
      expect(shallowDeco, inInclusiveRange(6.0, 12.0)); // ref: ~10 min at <=6m
    });
  });

  group('Compartment calculations', () {
    test('M-value increases with ambient pressure', () {
      final diver = DiverState.surfaceSaturated();
      final compartment = diver.compartments[0];

      final mAtSurface = compartment.mValue(1.0);
      final mAt30m = compartment.mValue(4.0);

      expect(mAt30m, greaterThan(mAtSurface));
    });

    test('tissue loading increases at depth', () {
      var diver = DiverState.surfaceSaturated();
      final initialLoading = diver.compartments[0].pN2;

      diver = diver.loadConstantDepth(
        depth: 30,
        minutes: 10,
        gas: Gas.air,
      );

      expect(diver.compartments[0].pN2, greaterThan(initialLoading));
    });

    test('tissue off-gassing at surface', () {
      // First load tissues at depth
      var diver = DiverState.surfaceSaturated();
      diver = diver.loadConstantDepth(depth: 30, minutes: 30, gas: Gas.air);
      final loadedN2 = diver.compartments[0].pN2;

      // Then surface and wait
      diver = diver.loadConstantDepth(depth: 0, minutes: 60, gas: Gas.air);

      expect(diver.compartments[0].pN2, lessThan(loadedN2));
    });
  });

  // ==========================================
  // COEFFICIENT VERIFICATION
  // Reference: https://github.com/dmaziuk/diy-zhl
  // ==========================================
  group('ZHL-16C Coefficients verification', () {
    test('N2 half-times match reference', () {
      // Reference: diy-zhl (MIT), streit.cc
      const referenceN2HalfTimes = [
        4.0, 8.0, 12.5, 18.5, 27.0, 38.3, 54.3, 77.0,
        109.0, 146.0, 187.0, 239.0, 305.0, 390.0, 498.0, 635.0,
      ];

      final diver = DiverState.surfaceSaturated();
      for (int i = 0; i < 16; i++) {
        expect(
          diver.compartments[i].data.n2HalfTime,
          equals(referenceN2HalfTimes[i]),
          reason: 'Compartment ${i + 1} N2 half-time mismatch',
        );
      }
    });

    test('He half-times match reference', () {
      // Reference: diy-zhl (MIT)
      const referenceHeHalfTimes = [
        1.51, 3.02, 4.72, 6.99, 10.21, 14.48, 20.53, 29.11,
        41.20, 55.19, 70.69, 90.34, 115.29, 147.42, 188.24, 240.03,
      ];

      final diver = DiverState.surfaceSaturated();
      for (int i = 0; i < 16; i++) {
        expect(
          diver.compartments[i].data.heHalfTime,
          equals(referenceHeHalfTimes[i]),
          reason: 'Compartment ${i + 1} He half-time mismatch',
        );
      }
    });

    test('N2 a-coefficients match ZHL-16C reference', () {
      // Reference: streit.cc (ZHL-16C "computer" column)
      const referenceN2A = [
        1.2599, 1.0000, 0.8618, 0.7562, 0.6200, 0.5043, 0.4410, 0.4000,
        0.3750, 0.3500, 0.3295, 0.3065, 0.2835, 0.2610, 0.2480, 0.2327,
      ];

      final diver = DiverState.surfaceSaturated();
      for (int i = 0; i < 16; i++) {
        expect(
          diver.compartments[i].data.n2A,
          closeTo(referenceN2A[i], 0.0001),
          reason: 'Compartment ${i + 1} N2 a-coefficient mismatch',
        );
      }
    });

    test('N2 b-coefficients match reference', () {
      // Reference: diy-zhl, streit.cc
      const referenceN2B = [
        0.5050, 0.6514, 0.7222, 0.7825, 0.8126, 0.8434, 0.8693, 0.8910,
        0.9092, 0.9222, 0.9319, 0.9403, 0.9477, 0.9544, 0.9602, 0.9653,
      ];

      final diver = DiverState.surfaceSaturated();
      for (int i = 0; i < 16; i++) {
        expect(
          diver.compartments[i].data.n2B,
          closeTo(referenceN2B[i], 0.0001),
          reason: 'Compartment ${i + 1} N2 b-coefficient mismatch',
        );
      }
    });

    test('He a-coefficients match reference', () {
      // Reference: diy-zhl (same for all ZHL-16 variants)
      const referenceHeA = [
        1.7424, 1.3830, 1.1919, 1.0458, 0.9220, 0.8205, 0.7305, 0.6502,
        0.5950, 0.5545, 0.5333, 0.5189, 0.5181, 0.5176, 0.5172, 0.5119,
      ];

      final diver = DiverState.surfaceSaturated();
      for (int i = 0; i < 16; i++) {
        expect(
          diver.compartments[i].data.heA,
          closeTo(referenceHeA[i], 0.0001),
          reason: 'Compartment ${i + 1} He a-coefficient mismatch',
        );
      }
    });

    test('He b-coefficients match reference', () {
      // Reference: diy-zhl
      const referenceHeB = [
        0.4245, 0.5747, 0.6527, 0.7223, 0.7582, 0.7957, 0.8279, 0.8553,
        0.8757, 0.8903, 0.8997, 0.9073, 0.9122, 0.9171, 0.9217, 0.9267,
      ];

      final diver = DiverState.surfaceSaturated();
      for (int i = 0; i < 16; i++) {
        expect(
          diver.compartments[i].data.heB,
          closeTo(referenceHeB[i], 0.0001),
          reason: 'Compartment ${i + 1} He b-coefficient mismatch',
        );
      }
    });

    test('uses ZHL-16C variant (4.0 min first compartment, not 5.0)', () {
      // ZHL-16C uses 4.0 min, ZHL-16B uses 5.0 min
      final diver = DiverState.surfaceSaturated();
      expect(diver.compartments[0].data.n2HalfTime, equals(4.0));
    });
  });

  // ==========================================
  // KNOWN DIVE PROFILES - Cross-validation
  // These should be verified against Subsurface or MultiDeco
  // ==========================================
  group('Known dive profiles (for manual verification)', () {
    const algo = BuhlmannAlgorithm();

    test('Profile: 30m/20min air GF30/70 - print for verification', () {
      final result = algo.calculateDecoSchedule(const DivePlanInput(
        depth: 30,
        bottomTime: 20,
        gfLow: 0.30,
        gfHigh: 0.70,
        gases: [GasSwitch(gas: Gas.air)],
      ),);

      // Print for manual comparison with Subsurface
      // ignore: avoid_print
      print('\n=== 30m/20min Air GF30/70 ===');
      // ignore: avoid_print
      print('Runtime: ${result.runtime.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('TTS: ${result.tts.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('Deco stops: ${result.decoStops.map((s) => '${s.startDepth.toInt()}m(${s.duration.toInt()}min)').join(', ')}');
      // ignore: avoid_print
      print('All segments:');
      for (final s in result.segments) {
        // ignore: avoid_print
        print('  $s');
      }

      // Basic sanity checks
      expect(result.runtime, greaterThan(20)); // Must be longer than bottom time
      expect(result.segments.last.endDepth, equals(0)); // Must end at surface
    });

    test('Profile: 30m/20min air GF100/100 (no GF) - should be near NDL', () {
      final result = algo.calculateDecoSchedule(const DivePlanInput(
        depth: 30,
        bottomTime: 20,
        gfLow: 1.0,
        gfHigh: 1.0,
        gases: [GasSwitch(gas: Gas.air)],
      ),);

      // ignore: avoid_print
      print('\n=== 30m/20min Air GF100/100 ===');
      // ignore: avoid_print
      print('Runtime: ${result.runtime.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('TTS: ${result.tts.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('Deco stops: ${result.decoStops.map((s) => '${s.startDepth.toInt()}m(${s.duration.toInt()}min)').join(', ')}');

      // With GF 100/100, 30m/20min should be close to NDL (minimal or no deco)
      expect(result.tts, lessThan(10)); // Should be very short ascent
    });

    test('DEBUG: First stop calculation for 40m/25min Tx21/35', () {
      // Simulate dive manually to see tissue state
      var diver = DiverState.surfaceSaturated();
      final gas = Gas.trimix(21, 35);

      // Descent
      diver = diver.loadDepthChange(
        startDepth: 0,
        endDepth: 40,
        rate: 20,
        gas: gas,
      );

      // Bottom time
      diver = diver.loadConstantDepth(depth: 40, minutes: 25, gas: gas);

      // Check ceiling at various GF
      // ignore: avoid_print
      print('\n=== DEBUG: Tissue state after 40m/25min Tx21/35 ===');
      // ignore: avoid_print
      print('Ceiling at GF 100%: ${diver.ceilingDepth(1.0).toStringAsFixed(1)}m -> stop at ${diver.ceilingStop(1.0)}m');
      // ignore: avoid_print
      print('Ceiling at GF 70%: ${diver.ceilingDepth(0.7).toStringAsFixed(1)}m -> stop at ${diver.ceilingStop(0.7)}m');
      // ignore: avoid_print
      print('Ceiling at GF 30%: ${diver.ceilingDepth(0.3).toStringAsFixed(1)}m -> stop at ${diver.ceilingStop(0.3)}m');

      // Check each compartment
      // ignore: avoid_print
      print('\nPer-compartment ceiling at GF 30%:');
      for (int i = 0; i < 16; i++) {
        final c = diver.compartments[i];
        final ceiling = c.ceilingDepth(0.3);
        // ignore: avoid_print
        print('  C${i + 1}: pN2=${c.pN2.toStringAsFixed(2)}, pHe=${c.pHe.toStringAsFixed(2)}, '
            'pInert=${c.pInert.toStringAsFixed(2)}, ceiling=${ceiling.toStringAsFixed(1)}m');
      }

      // First stop should be around 21m based on MultiDeco
      final firstStop = diver.ceilingStop(0.3);
      // ignore: avoid_print
      print('\nFirst stop depth: ${firstStop}m (MultiDeco gives 21m)');
    });

    test('Profile: 40m/25min Tx21/35 + EAN50 GF30/70 - print for verification', () {
      final result = algo.calculateDecoSchedule(DivePlanInput(
        depth: 40,
        bottomTime: 25,
        gfLow: 0.30,
        gfHigh: 0.70,
        gases: [
          GasSwitch(gas: Gas.trimix(21, 35), type: GasType.bottom),
          GasSwitch(gas: Gas.nitrox(50), type: GasType.deco, switchDepth: 21),
        ],
      ),);

      // Print for manual comparison
      // ignore: avoid_print
      print('\n=== 40m/25min Tx21/35 + EAN50 GF30/70 ===');
      // ignore: avoid_print
      print('Runtime: ${result.runtime.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('TTS: ${result.tts.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('Deco stops: ${result.decoStops.map((s) => '${s.startDepth.toInt()}m(${s.duration.toInt()}min)').join(', ')}');

      // Sanity checks
      expect(result.requiresDeco, isTrue);
      expect(result.runtime, greaterThan(40)); // Significant deco expected
    });

    test('Profile: 30m/25min Air + EAN32 GF30/70 - recreational tech dive', () {
      final result = algo.calculateDecoSchedule(DivePlanInput(
        depth: 30,
        bottomTime: 25,
        gfLow: 0.30,
        gfHigh: 0.70,
        gases: [
          const GasSwitch(gas: Gas.air, type: GasType.bottom),
          GasSwitch(gas: Gas.nitrox(32), type: GasType.deco, switchDepth: 10), // MOD ~33m at 1.4 ppO2
        ],
      ),);

      // ignore: avoid_print
      print('\n=== 30m/25min Air + EAN32 GF30/70 ===');
      // ignore: avoid_print
      print('Runtime: ${result.runtime.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('TTS: ${result.tts.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('Total deco: ${result.totalDecoTime.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('Deco stops: ${result.decoStops.map((s) => '${s.startDepth.toInt()}m(${s.duration.toInt()}min)').join(', ')}');
      // ignore: avoid_print
      print('\nAll segments:');
      for (final s in result.segments) {
        // ignore: avoid_print
        print('  $s');
      }

      // Sanity checks
      expect(result.requiresDeco, isTrue);
      expect(result.segments.last.endDepth, equals(0)); // Must end at surface

      // With GF 30/70, this dive should require deco
      // EAN32 as deco gas should help reduce shallow stop time
      expect(result.totalDecoTime, greaterThan(0));
    });

    test('Profile: 30m/25min Air only GF30/70 - compare without deco gas', () {
      final result = algo.calculateDecoSchedule(const DivePlanInput(
        depth: 30,
        bottomTime: 25,
        gfLow: 0.30,
        gfHigh: 0.70,
        gases: [
          GasSwitch(gas: Gas.air),
        ],
      ),);

      // ignore: avoid_print
      print('\n=== 30m/25min Air only GF30/70 ===');
      // ignore: avoid_print
      print('Runtime: ${result.runtime.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('TTS: ${result.tts.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('Total deco: ${result.totalDecoTime.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('Deco stops: ${result.decoStops.map((s) => '${s.startDepth.toInt()}m(${s.duration.toInt()}min)').join(', ')}');

      expect(result.requiresDeco, isTrue);
    });

    test('Profile: 45m/25min Air + EAN32 GF30/70 - deep air dive', () {
      // EAN32 MOD at 1.6 ppO2 = 40m, so switch at 40m or shallower
      // Using 33m as safe switch depth (MOD at 1.4 ppO2)
      final result = algo.calculateDecoSchedule(DivePlanInput(
        depth: 45,
        bottomTime: 25,
        gfLow: 0.30,
        gfHigh: 0.70,
        gases: [
          const GasSwitch(gas: Gas.air, type: GasType.bottom),
          GasSwitch(gas: Gas.nitrox(32), type: GasType.deco, switchDepth: 30), // Safe switch depth
        ],
      ),);

      // ignore: avoid_print
      print('\n=== 45m/25min Air + EAN32 GF30/70 ===');
      // ignore: avoid_print
      print('Runtime: ${result.runtime.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('TTS: ${result.tts.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('Total deco: ${result.totalDecoTime.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('Deco stops: ${result.decoStops.map((s) => '${s.startDepth.toInt()}m(${s.duration.toInt()}min)').join(', ')}');
      // ignore: avoid_print
      print('\nAll segments:');
      for (final s in result.segments) {
        // ignore: avoid_print
        print('  $s');
      }

      // Sanity checks
      expect(result.requiresDeco, isTrue);
      expect(result.segments.last.endDepth, equals(0));

      // 45m/25min on air is a serious deco dive
      // Expect significant deco obligation
      expect(result.totalDecoTime, greaterThan(15));
    });

    test('Multi-level: 25m/10min then 35m/15min Air GF30/70', () {
      final result = algo.calculateDecoSchedule(const DivePlanInput.multiLevel(
        levels: [
          DiveLevel(depth: 25, time: 10),
          DiveLevel(depth: 35, time: 15),
        ],
        gfLow: 0.30,
        gfHigh: 0.70,
        gases: [GasSwitch(gas: Gas.air)],
      ),);

      // ignore: avoid_print
      print('\n=== Multi-level: 25m/10min → 35m/15min Air GF30/70 ===');
      // ignore: avoid_print
      print('Runtime: ${result.runtime.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('TTS: ${result.tts.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('Total deco: ${result.totalDecoTime.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('Deco stops: ${result.decoStops.map((s) => '${s.startDepth.toInt()}m(${s.duration.toInt()}min)').join(', ')}');
      // ignore: avoid_print
      print('\nAll segments:');
      for (final s in result.segments) {
        // ignore: avoid_print
        print('  $s');
      }

      // Sanity checks
      expect(result.segments.last.endDepth, equals(0));
      expect(result.input.isMultiLevel, isTrue);
      expect(result.input.depth, equals(35)); // Max depth
      expect(result.input.bottomTime, equals(25)); // Total bottom time
    });

    test('Multi-level reverse: 35m/15min then 25m/10min Air GF30/70', () {
      // Classic reverse profile - deeper first, then shallower
      final result = algo.calculateDecoSchedule(const DivePlanInput.multiLevel(
        levels: [
          DiveLevel(depth: 35, time: 15),
          DiveLevel(depth: 25, time: 10),
        ],
        gfLow: 0.30,
        gfHigh: 0.70,
        gases: [GasSwitch(gas: Gas.air)],
      ),);

      // ignore: avoid_print
      print('\n=== Multi-level reverse: 35m/15min → 25m/10min Air GF30/70 ===');
      // ignore: avoid_print
      print('Runtime: ${result.runtime.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('TTS: ${result.tts.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('Total deco: ${result.totalDecoTime.toStringAsFixed(0)} min');
      // ignore: avoid_print
      print('Deco stops: ${result.decoStops.map((s) => '${s.startDepth.toInt()}m(${s.duration.toInt()}min)').join(', ')}');
      // ignore: avoid_print
      print('\nAll segments:');
      for (final s in result.segments) {
        // ignore: avoid_print
        print('  $s');
      }

      // Sanity checks
      expect(result.segments.last.endDepth, equals(0));
      // Reverse profile should require less deco (off-gassing at shallower depth)
    });

    test('Multi-level uses explicit level gas when provided', () {
      final ean32 = Gas.nitrox(32);
      final result = algo.calculateDecoSchedule(DivePlanInput.multiLevel(
        levels: [
          const DiveLevel(depth: 20, time: 5, gas: Gas.air),
          DiveLevel(depth: 20, time: 5, gas: ean32),
        ],
        gfLow: 1.0,
        gfHigh: 1.0,
        gases: [
          const GasSwitch(gas: Gas.air, type: GasType.travel),
          GasSwitch(gas: ean32, type: GasType.bottom),
        ],
      ),);

      final levelSwitches = result.segments
          .where((s) =>
              s.type == SegmentType.gasSwitch &&
              s.gas == ean32 &&
              s.startDepth == 20 &&
              s.endDepth == 20,)
          .toList();

      expect(levelSwitches, isNotEmpty);
      expect(
        result.segments.where((s) => s.type == SegmentType.bottom).last.gas,
        equals(ean32),
      );
    });
  });
}
