# Contributing

Bug reports and pull requests are welcome. People may plan dives with this code,
so changes to the calculations need more evidence than usual.

## Running the checks

```bash
dart pub get
dart analyze
dart test
```

## Changing the calculations

- Add a regression test first, then make the change.
- In the pull request, show the schedule before and after, and explain the difference.
- A change that shortens decompression needs a published source or a comparison
  with an established planner.
- Do not change the ZHL-16C coefficients without citing a source.
- Compare runtime, TTS and total shallow stop time rather than individual stops.
  Planners differ in how they split minutes between 9, 6 and 3 m.

## Code

- Keep the library pure Dart: no Flutter, I/O, clock, randomness or logging.
- Do not port code from GPL projects such as Subsurface. Comparing results is fine.
- Start new files with the copyright and SPDX header used in the existing ones.

Contributions are accepted under the Apache License 2.0, as described in
section 5 of the [license](LICENSE).
