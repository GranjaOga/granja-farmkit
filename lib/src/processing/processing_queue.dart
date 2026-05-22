import 'processing_recipe.dart';

/// A single batch of a `ProcessingRecipe` currently running inside a
/// `ProcessingQueue`. Immutable record. Hosts inspect the active
/// batches to render progress bars and ETA.
class ProcessingBatch {
  /// Recipe being executed. Must exist in the farm's recipe catalog
  /// at finish time, otherwise the drain throws.
  final String recipeId;

  /// Turn (farm.turn) at which the batch was started. Combined with
  /// the recipe's `turnsToProcess` to compute readiness.
  final int startedAtTurn;

  /// Batch size multiplier. `1` is one application of the recipe;
  /// higher values run the recipe N times in a single batch (same
  /// inputs × N, same duration, output × N). Useful for kitchens
  /// processing several pans at once.
  final int amount;

  const ProcessingBatch({
    required this.recipeId,
    required this.startedAtTurn,
    this.amount = 1,
  }) : assert(amount >= 1, 'amount must be >= 1');

  /// Turn at which the batch finishes for the given recipe.
  int finishesAtTurn(ProcessingRecipe recipe) =>
      startedAtTurn + recipe.turnsToProcess;

  /// Whether the batch is ready to be drained at `currentTurn`.
  bool isReadyAt(int currentTurn, ProcessingRecipe recipe) =>
      currentTurn >= finishesAtTurn(recipe);

  Map<String, dynamic> toJson() => {
        'recipeId': recipeId,
        'startedAtTurn': startedAtTurn,
        'amount': amount,
      };

  factory ProcessingBatch.fromJson(Map<String, dynamic> j) => ProcessingBatch(
        recipeId: j['recipeId'] as String,
        startedAtTurn: j['startedAtTurn'] as int,
        amount: (j['amount'] as int?) ?? 1,
      );
}

/// A processing station with a fixed parallel-batch capacity. The
/// queue is just bookkeeping: it does not run any timer of its own,
/// `Farm.advanceTurn` is responsible for ticking it.
class ProcessingQueue {
  /// Stable id within a single `Farm`. Lowercase recommended.
  final String id;

  /// How many batches can run in parallel. Increase to model upgrades
  /// (extra mortar, second oven, third vat).
  final int maxParallel;

  final List<ProcessingBatch> _active = [];

  ProcessingQueue({required this.id, this.maxParallel = 1})
      : assert(maxParallel >= 1, 'maxParallel must be >= 1');

  /// Read-only view of the active batches.
  List<ProcessingBatch> get active => List.unmodifiable(_active);

  /// Slots that are still free for a new batch.
  int get freeSlots => maxParallel - _active.length;

  /// True if there is room for another batch.
  bool get hasFreeSlot => _active.length < maxParallel;

  /// Adds a batch to the queue. Throws `StateError` if the queue is
  /// already at capacity — the caller should have checked `hasFreeSlot`.
  void enqueue(ProcessingBatch batch) {
    if (!hasFreeSlot) {
      throw StateError(
          'ProcessingQueue "$id" is full ($maxParallel slots).');
    }
    _active.add(batch);
  }

  /// Removes and returns every batch whose recipe has matured at or
  /// before [currentTurn]. The caller is responsible for depositing
  /// the recipe outputs into the inventory.
  List<ProcessingBatch> drainReadyAt(
    int currentTurn,
    Map<String, ProcessingRecipe> recipes,
  ) {
    if (_active.isEmpty) return const [];
    final ready = <ProcessingBatch>[];
    final remaining = <ProcessingBatch>[];
    for (final b in _active) {
      final recipe = recipes[b.recipeId];
      if (recipe == null) {
        // Unknown recipe — drop the batch (the host removed the recipe
        // mid-save). Hosts that want stricter handling can check
        // `active` before draining.
        continue;
      }
      if (b.isReadyAt(currentTurn, recipe)) {
        ready.add(b);
      } else {
        remaining.add(b);
      }
    }
    _active
      ..clear()
      ..addAll(remaining);
    return ready;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'maxParallel': maxParallel,
        'active': _active.map((b) => b.toJson()).toList(),
      };

  static ProcessingQueue fromJson(Map<String, dynamic> j) {
    final q = ProcessingQueue(
      id: j['id'] as String,
      maxParallel: j['maxParallel'] as int,
    );
    final active = (j['active'] as List?) ?? const [];
    for (final raw in active) {
      q._active.add(ProcessingBatch.fromJson(raw as Map<String, dynamic>));
    }
    return q;
  }
}
