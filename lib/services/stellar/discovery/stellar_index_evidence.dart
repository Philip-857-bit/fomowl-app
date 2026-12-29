enum LegacyEvidence { positive, negative, pending }

enum Existence { found, absent, unavailable }

enum Activity { found, absent, limited, unavailable }

typedef IndexActivity = ({Existence existence, Activity history});
const unavailableActivity = (
  existence: Existence.unavailable,
  history: Activity.unavailable,
);

enum IndexDecision {
  saved,
  excluded,
  used,
  unused,
  limited,
  legacyPending,
  stellarPending,
  bothPending;

  bool get unusedGap => this == unused || this == limited;
  bool get retryLegacy => this == legacyPending || this == bothPending;
  bool get retryStellar => this == stellarPending || this == bothPending;
}

/// Null Stellar evidence means the network was not admitted for this scan.
IndexDecision evaluateIndex({
  required bool saved,
  required bool excluded,
  required LegacyEvidence legacy,
  required IndexActivity? stellar,
}) {
  if (saved) return IndexDecision.saved;
  if (excluded) return IndexDecision.excluded;
  if (legacy == LegacyEvidence.positive ||
      stellar?.existence == Existence.found ||
      stellar?.history == Activity.found) {
    return IndexDecision.used;
  }
  final unknown =
      stellar?.existence == Existence.unavailable ||
      stellar?.history == Activity.unavailable;
  if (legacy == LegacyEvidence.pending) {
    return unknown ? IndexDecision.bothPending : IndexDecision.legacyPending;
  }
  if (unknown) return IndexDecision.stellarPending;
  return stellar?.history == Activity.limited
      ? IndexDecision.limited
      : IndexDecision.unused;
}
