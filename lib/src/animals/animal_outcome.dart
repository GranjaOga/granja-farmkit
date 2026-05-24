/// Synchronous return value for the animal mutation methods on
/// `Farm`. Hosts that prefer pattern-matching on the result over
/// listening to the event stream branch on this. Mirrors
/// `ProcessingBatchOutcome` for the processing pipeline.
enum AnimalOutcome {
  /// The operation completed. Inventory and animal state were
  /// updated atomically.
  ok,

  /// The supplied `animalId` is not registered with the farm. Hosts
  /// usually surface this as a programming error during development.
  unknownAnimal,

  /// The animal is dead. Feeding / collecting from it is a no-op.
  animalDead,

  /// `feedAnimal` could not deduct `kind.feedPerMeal * amount` units
  /// of `kind.feedId` from the inventory. The animal stays hungry.
  insufficientFeed,

  /// `collectProduction` was called before the animal had finished a
  /// cycle. Returns without depositing anything.
  productionNotReady,

  /// The farm was constructed without an inventory. Animal methods
  /// short-circuit because they need one to consume feed and deposit
  /// output.
  inventoryNotConfigured,
}

/// Wrapper that carries both the outcome and a human-readable note
/// for debugging / logging. Identical shape to
/// `ProcessingStartResult`.
class AnimalActionResult {
  final AnimalOutcome outcome;
  final String? note;

  const AnimalActionResult.ok([this.note]) : outcome = AnimalOutcome.ok;
  const AnimalActionResult.failed(this.outcome, [this.note]);

  bool get succeeded => outcome == AnimalOutcome.ok;
}
