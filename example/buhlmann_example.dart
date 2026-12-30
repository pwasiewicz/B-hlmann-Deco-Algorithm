// Copyright 2026 Patryk Wasiewicz
// SPDX-License-Identifier: Apache-2.0

// ignore_for_file: avoid_print

import 'package:buhlmann/buhlmann.dart';

void main() {
  const algorithm = BuhlmannAlgorithm();

  final ndl = algorithm.calculateNdl(depth: 30, gas: Gas.air, gfHigh: 0.85);
  print('NDL at 30 m on air, GF high 85: ${ndl.floor()} min\n');

  final plan = algorithm.calculateDecoSchedule(
    DivePlanInput(
      depth: 40,
      bottomTime: 25,
      gfLow: 0.30,
      gfHigh: 0.70,
      gases: [
        GasSwitch(gas: Gas.trimix(21, 35)),
        GasSwitch(gas: Gas.nitrox(50), type: GasType.deco, switchDepth: 21),
      ],
    ),
  );
  print(plan);
}
