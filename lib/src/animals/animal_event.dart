/// Discriminator for events emitted by the animal subsystem. Mirrors
/// the pattern in `processing_event.dart` — hosts pattern-match on
/// `kind` and route the event to whatever UI surface they want
/// (toast, log, particle effect, sound).
enum AnimalEventKind {
  /// A new animal was added to the farm via `Farm.adoptAnimal`.
  adopted,

  /// The player fed an animal and the meal succeeded — hunger reset.
  fed,

  /// `feedAnimal` failed because the inventory does not hold enough
  /// of `kind.feedId`. The animal still gets hungrier this turn.
  feedFailedInsufficientStock,

  /// First turn this animal crosses into the hungry band (hunger ≥
  /// 0.5). Fires once per crossing, like the fertility band events.
  hungry,

  /// Hunger reached 1.0 — the animal will die on the next turn
  /// unless fed before `advanceTurn`. Single fire on crossing.
  starving,

  /// The animal died from sustained hunger. Fires exactly once when
  /// `alive` flips to `false`.
  died,

  /// Production is ready to collect via `Farm.collectProduction`.
  productionReady,

  /// `collectProduction` succeeded — output was deposited into the
  /// inventory. Metadata carries `outputId` and `units`.
  productionCollected,
}

/// One event emitted by the animal subsystem. Read-only snapshot —
/// the engine never reuses instances. Hosts copy fields they need
/// before discarding.
class AnimalEvent {
  /// Discriminator. Hosts switch on this.
  final AnimalEventKind kind;

  /// Animal that triggered the event. Null for events that are not
  /// scoped to a specific animal (none today; reserved for future
  /// flock-wide events).
  final String? animalId;

  /// Free-form metadata. Conventional keys:
  /// - `feedId`, `feedAmount` for `fed` / `feedFailedInsufficientStock`
  /// - `outputId`, `units` for `productionCollected`
  /// - `hunger` for `hungry` / `starving`
  final Map<String, dynamic> metadata;

  const AnimalEvent({
    required this.kind,
    this.animalId,
    this.metadata = const {},
  });
}
