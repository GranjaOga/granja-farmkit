/// Static descriptor of an animal species. Holds the rules — what it
/// eats, how often, what it produces, on what cadence — that drive
/// every individual `Animal` of this kind.
///
/// Hosts can register custom kinds (e.g. `goat`, `duck`, `sheep`) by
/// constructing this class with their own ids. Two built-in examples
/// — `chicken`, `cow`, `pig` — mirror the Granja Óga catalog and act
/// as worked examples for integrators.
class AnimalKind {
  /// Stable id used to reference the kind across saves. Hosts may use
  /// any string; the built-ins use `chicken`, `cow`, `pig`.
  final String id;

  /// Inventory id of the feed this kind consumes. Hosts pre-register
  /// the feed item in the inventory (e.g. via processing recipes or
  /// direct `Inventory.add`).
  final String feedId;

  /// Units of feed consumed per `feedAnimal` call. The default `1`
  /// keeps the math simple; hosts can declare heavier eaters by
  /// raising this number.
  final double feedPerMeal;

  /// Hunger accumulated per turn that the animal goes unfed. Clamped
  /// between 0 and 1; once hunger reaches 1.0 the animal is starving
  /// and dies on the following turn unless fed.
  final double hungerPerTurn;

  /// Inventory id deposited when production is collected. Eggs for
  /// chickens, milk for cows, meat for pigs in the built-ins.
  final String productionId;

  /// Units of production added on each `collectProduction` call.
  final double productionAmount;

  /// Number of turns between production cycles. The animal becomes
  /// `productionReady` every `productionEveryTurns` turns since the
  /// last collection (or adoption).
  final int productionEveryTurns;

  /// Optional human-readable label. Hosts can localize this on their
  /// own; the kit only uses it for `toString`.
  final String label;

  const AnimalKind({
    required this.id,
    required this.feedId,
    required this.productionId,
    required this.productionAmount,
    required this.productionEveryTurns,
    this.feedPerMeal = 1.0,
    this.hungerPerTurn = 0.2,
    this.label = '',
  })  : assert(productionEveryTurns >= 1,
            'productionEveryTurns must be >= 1'),
        assert(feedPerMeal > 0, 'feedPerMeal must be > 0'),
        assert(hungerPerTurn >= 0 && hungerPerTurn <= 1,
            'hungerPerTurn must be between 0 and 1');

  /// Worked example: laying hen. Eats `chicken_feed`, lays one `egg`
  /// per turn. Tuned so a player who feeds every 2-3 turns keeps her
  /// alive and productive.
  static const AnimalKind chicken = AnimalKind(
    id: 'chicken',
    feedId: 'chicken_feed',
    productionId: 'egg',
    productionAmount: 1,
    productionEveryTurns: 1,
    feedPerMeal: 1,
    hungerPerTurn: 0.25,
    label: 'Gallina ponedora',
  );

  /// Worked example: dairy cow. Eats `forage`, yields `milk` every
  /// three turns. Heavier eater than the chicken, slower output but
  /// higher per-cycle volume.
  static const AnimalKind cow = AnimalKind(
    id: 'cow',
    feedId: 'forage',
    productionId: 'milk',
    productionAmount: 8,
    productionEveryTurns: 3,
    feedPerMeal: 3,
    hungerPerTurn: 0.15,
    label: 'Vaca lechera',
  );

  /// Worked example: fattening pig. Eats `pig_feed`, yields `pork`
  /// every six turns (one slaughter cycle). Steady eater, long cycle.
  static const AnimalKind pig = AnimalKind(
    id: 'pig',
    feedId: 'pig_feed',
    productionId: 'pork',
    productionAmount: 20,
    productionEveryTurns: 6,
    feedPerMeal: 2,
    hungerPerTurn: 0.2,
    label: 'Cerdo de engorde',
  );

  @override
  String toString() => label.isEmpty ? id : '$label ($id)';
}
