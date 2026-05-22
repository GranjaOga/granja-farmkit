/// Synchronous result reason returned by `Farm.startProcessing`.
/// Hosts use it to display a localised toast without having to read
/// the corresponding `ProcessingEvent`.
enum ProcessingBatchOutcome {
  /// Batch enqueued successfully and will finish in
  /// `recipe.turnsToProcess` turns.
  started,

  /// The inventory does not hold enough of one or more inputs. The
  /// inventory is left untouched.
  insufficientStock,

  /// The target queue is at `maxParallel`. The inventory is left
  /// untouched.
  queueFull,

  /// No queue with the given id is registered on the farm.
  unknownQueue,

  /// No recipe with the given id is registered on the farm.
  unknownRecipe,
}
