/// [ms] since the epoch as a time, kept within the range a date can hold.
DateTime dateFromMs(int ms) => DateTime.fromMillisecondsSinceEpoch(
  ms.clamp(-8640000000000000, 8640000000000000),
);
