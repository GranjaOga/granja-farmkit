import 'processing_batch_outcome.dart';

/// Kinds of events emitted by the processing pipeline. Distinct from
/// `FarmEventKind` to keep the engine's event stream typed; hosts can
/// merge both streams or display them separately.
enum ProcessingEventKind {
  /// A new batch started successfully. Metadata carries the queue id,
  /// recipe id, batch size and the turn it will finish on.
  batchStarted,

  /// A batch finished and its output was deposited into the inventory.
  /// Metadata carries the queue id, recipe id, output id and the
  /// total units added (`outputAmount * batch.amount`).
  batchFinished,

  /// A `startProcessing` call failed because the inventory could not
  /// cover the inputs. Metadata carries the recipe id and the
  /// shortage details.
  batchFailedInsufficientStock,

  /// A `startProcessing` call failed because the queue was full.
  /// Metadata carries the queue id and the `maxParallel` cap.
  batchFailedQueueFull,
}

/// A single event emitted by the processing pipeline. Pulled from
/// `Farm.drainProcessingEvents()` after every call.
class ProcessingEvent {
  final ProcessingEventKind kind;
  final String? queueId;
  final String? recipeId;
  final Map<String, dynamic> metadata;

  const ProcessingEvent({
    required this.kind,
    this.queueId,
    this.recipeId,
    this.metadata = const {},
  });
}

/// Outcome returned synchronously by `Farm.startProcessing`. Lets
/// callers decide whether the action was accepted without having to
/// drain events. The engine still emits the matching
/// `ProcessingEvent` so log-based hosts can pick it up.
class ProcessingStartResult {
  final bool ok;
  final ProcessingBatchOutcome outcome;
  final String? message;

  const ProcessingStartResult.ok()
      : ok = true,
        outcome = ProcessingBatchOutcome.started,
        message = null;

  const ProcessingStartResult.failed(this.outcome, this.message) : ok = false;
}
