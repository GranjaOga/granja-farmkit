import 'animal_kind.dart';

/// A single living animal in the farm. Mutable: hunger, production
/// timer and alive flag change as turns advance and the player feeds
/// / collects. Identity is the `id` field — hosts choose how to mint
/// ids (uuid, slug, autoincrement).
class Animal {
  /// Stable id, unique within the farm. Used as the key in
  /// `Farm.animals`.
  final String id;

  /// Static rules for this species. Read frequently; never mutated
  /// after construction.
  final AnimalKind kind;

  /// Turn count when this animal joined the farm. Drives the first
  /// production cycle (`bornAtTurn + kind.productionEveryTurns`).
  final int bornAtTurn;

  /// 0.0 = full, 1.0 = starving. Climbs by `kind.hungerPerTurn` each
  /// turn; drops to 0 on `feedAnimal`. An animal that ends a turn at
  /// 1.0 hunger dies on the following turn unless fed.
  double hunger;

  /// Last turn when production was collected (or `bornAtTurn` if
  /// never collected). Next production cycle finishes at
  /// `lastProductionTurn + kind.productionEveryTurns`.
  int lastProductionTurn;

  /// Becomes `false` after the animal starves. A dead animal stays in
  /// `Farm.animals` so hosts can render a grave / cleanup prompt; it
  /// no longer eats, produces or receives events.
  bool alive;

  Animal({
    required this.id,
    required this.kind,
    required this.bornAtTurn,
    this.hunger = 0,
    int? lastProductionTurn,
    this.alive = true,
  }) : lastProductionTurn = lastProductionTurn ?? bornAtTurn;

  /// Whether production is ready to collect at [currentTurn]. Pure
  /// derived value; collecting resets `lastProductionTurn`.
  bool isProductionReady(int currentTurn) {
    if (!alive) return false;
    return currentTurn >= lastProductionTurn + kind.productionEveryTurns;
  }

  /// Serialize to a plain map for `Hive.put` / JSON. Mirrors
  /// `Inventory.toJson` style — no nested objects, only primitives
  /// plus the kind id (hosts re-link to the registered `AnimalKind`
  /// catalog on hydrate).
  Map<String, dynamic> toJson() => {
        'id': id,
        'kindId': kind.id,
        'bornAtTurn': bornAtTurn,
        'hunger': hunger,
        'lastProductionTurn': lastProductionTurn,
        'alive': alive,
      };

  /// Rebuild from a previous `toJson` map. Requires the host's
  /// `AnimalKind` registry so the kind reference is rehydrated to the
  /// same instance the farm uses.
  static Animal fromJson(
    Map<String, dynamic> json,
    Map<String, AnimalKind> kindRegistry,
  ) {
    final kindId = json['kindId'] as String;
    final kind = kindRegistry[kindId];
    if (kind == null) {
      throw StateError(
        'AnimalKind "$kindId" missing from registry. '
        'Hosts must register every kind referenced by persisted animals '
        'before calling Animal.fromJson.',
      );
    }
    return Animal(
      id: json['id'] as String,
      kind: kind,
      bornAtTurn: json['bornAtTurn'] as int,
      hunger: (json['hunger'] as num).toDouble(),
      lastProductionTurn: json['lastProductionTurn'] as int,
      alive: json['alive'] as bool? ?? true,
    );
  }
}
