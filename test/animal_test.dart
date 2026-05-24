import 'package:flutter_test/flutter_test.dart';
import 'package:oksigenia_farmkit/oksigenia_farmkit.dart';

Farm makeAnimalFarm({
  Inventory? inv,
  List<Animal>? initialAnimals,
}) =>
    Farm(
      fields: [Field(id: 'f', size: 1.0, soil: SoilType.loam)],
      weather: const MockWeatherProvider.seasonal(),
      inventory: inv,
      initialAnimals: initialAnimals,
    );

void main() {
  group('Backwards compatibility', () {
    test('farm with no animals behaves like pre-0.10', () {
      final farm = Farm(
        fields: [Field(id: 'f', size: 1.0, soil: SoilType.loam)],
        weather: const MockWeatherProvider.seasonal(),
      );
      // No animals, no inventory. Advancing several turns must not
      // throw and must not produce animal events.
      for (var i = 0; i < 5; i++) {
        farm.advanceTurn();
      }
      expect(farm.animals, isEmpty);
      expect(farm.drainAnimalEvents(), isEmpty);
    });

    test('animal methods short-circuit when inventory is null', () {
      final farm = makeAnimalFarm();
      farm.adoptAnimal(id: 'hen-1', kind: AnimalKind.chicken);
      final fed = farm.feedAnimal('hen-1');
      expect(fed.outcome, AnimalOutcome.inventoryNotConfigured);
      final collected = farm.collectProduction('hen-1');
      expect(collected.outcome, AnimalOutcome.inventoryNotConfigured);
    });
  });

  group('Adoption', () {
    test('adoptAnimal emits adopted event and tracks the animal', () {
      final farm = makeAnimalFarm(inv: Inventory());
      farm.adoptAnimal(id: 'hen-1', kind: AnimalKind.chicken);
      expect(farm.animals.containsKey('hen-1'), isTrue);
      final events = farm.drainAnimalEvents();
      expect(events, hasLength(1));
      expect(events.first.kind, AnimalEventKind.adopted);
      expect(events.first.animalId, 'hen-1');
    });

    test('adopting the same id twice throws', () {
      final farm = makeAnimalFarm(inv: Inventory());
      farm.adoptAnimal(id: 'hen-1', kind: AnimalKind.chicken);
      expect(
        () => farm.adoptAnimal(id: 'hen-1', kind: AnimalKind.chicken),
        throwsStateError,
      );
    });

    test('custom AnimalKind is auto-registered on first adoption', () {
      final farm = makeAnimalFarm(inv: Inventory());
      const goat = AnimalKind(
        id: 'goat',
        feedId: 'hay',
        productionId: 'goat_milk',
        productionAmount: 4,
        productionEveryTurns: 2,
      );
      farm.adoptAnimal(id: 'g-1', kind: goat);
      expect(farm.animalKinds.containsKey('goat'), isTrue);
    });
  });

  group('Feeding', () {
    test('feedAnimal consumes feed and resets hunger', () {
      final inv = Inventory({'chicken_feed': 5});
      final farm = makeAnimalFarm(inv: inv);
      farm.adoptAnimal(id: 'hen-1', kind: AnimalKind.chicken);
      farm.advanceTurn(); // hunger climbs to 0.25
      farm.drainAnimalEvents();
      final result = farm.feedAnimal('hen-1');
      expect(result.outcome, AnimalOutcome.ok);
      expect(farm.animals['hen-1']!.hunger, 0);
      expect(inv.get('chicken_feed'), 4);
      final events = farm.drainAnimalEvents();
      expect(events.any((e) => e.kind == AnimalEventKind.fed), isTrue);
    });

    test('feedAnimal without stock emits failure and does not touch hunger',
        () {
      final inv = Inventory(); // empty
      final farm = makeAnimalFarm(inv: inv);
      farm.adoptAnimal(id: 'hen-1', kind: AnimalKind.chicken);
      farm.advanceTurn();
      farm.drainAnimalEvents();
      final hungerBefore = farm.animals['hen-1']!.hunger;
      final result = farm.feedAnimal('hen-1');
      expect(result.outcome, AnimalOutcome.insufficientFeed);
      expect(farm.animals['hen-1']!.hunger, hungerBefore);
      final events = farm.drainAnimalEvents();
      expect(
        events.any((e) =>
            e.kind == AnimalEventKind.feedFailedInsufficientStock),
        isTrue,
      );
    });

    test('feedAnimal on unknown id returns unknownAnimal', () {
      final farm = makeAnimalFarm(inv: Inventory({'chicken_feed': 5}));
      final result = farm.feedAnimal('ghost');
      expect(result.outcome, AnimalOutcome.unknownAnimal);
    });
  });

  group('Hunger and death', () {
    test('hunger climbs per turn until hungry then starving (each fires once)',
        () {
      final farm = makeAnimalFarm(inv: Inventory());
      farm.adoptAnimal(id: 'hen-1', kind: AnimalKind.chicken);
      farm.drainAnimalEvents();
      // chicken hungerPerTurn = 0.25 → 0.25, 0.5 (hungry), 0.75, 1.0 (starving)
      for (var i = 0; i < 4; i++) {
        farm.advanceTurn();
      }
      final events = farm.drainAnimalEvents();
      final hungryCount =
          events.where((e) => e.kind == AnimalEventKind.hungry).length;
      final starvingCount =
          events.where((e) => e.kind == AnimalEventKind.starving).length;
      expect(hungryCount, 1);
      expect(starvingCount, 1);
    });

    test('animal dies on the turn after hitting starving without being fed',
        () {
      final farm = makeAnimalFarm(inv: Inventory());
      farm.adoptAnimal(id: 'hen-1', kind: AnimalKind.chicken);
      // 4 turns → hunger 1.0 (starving). Not yet dead.
      for (var i = 0; i < 4; i++) {
        farm.advanceTurn();
      }
      expect(farm.animals['hen-1']!.alive, isTrue);
      // 5th turn → death, because hunger entered the turn at 1.0.
      farm.advanceTurn();
      expect(farm.animals['hen-1']!.alive, isFalse);
      final events = farm.drainAnimalEvents();
      expect(
        events.any((e) => e.kind == AnimalEventKind.died),
        isTrue,
      );
    });

    test('feeding right after starving saves the animal', () {
      final inv = Inventory({'chicken_feed': 5});
      final farm = makeAnimalFarm(inv: inv);
      farm.adoptAnimal(id: 'hen-1', kind: AnimalKind.chicken);
      for (var i = 0; i < 4; i++) {
        farm.advanceTurn();
      }
      expect(farm.animals['hen-1']!.hunger, 1.0);
      farm.feedAnimal('hen-1'); // reset hunger to 0
      farm.advanceTurn();
      expect(farm.animals['hen-1']!.alive, isTrue);
    });
  });

  group('Production', () {
    test('productionReady fires exactly once per cycle', () {
      final farm = makeAnimalFarm(inv: Inventory({'chicken_feed': 100}));
      farm.adoptAnimal(id: 'hen-1', kind: AnimalKind.chicken);
      // Keep the hen fed so she does not die before producing.
      farm.feedAnimal('hen-1');
      farm.advanceTurn();
      farm.feedAnimal('hen-1');
      farm.advanceTurn();
      final events = farm.drainAnimalEvents();
      final readyCount = events
          .where((e) => e.kind == AnimalEventKind.productionReady)
          .length;
      // Chicken cycle is 1 turn → ready event after each turn (one per cycle).
      // Two advances with no collect means two cycle boundaries reached, but
      // the announcement flag only resets on collectProduction — so only one
      // event fires until the player collects.
      expect(readyCount, 1);
    });

    test('collectProduction deposits output and resets the cycle', () {
      final inv = Inventory({'chicken_feed': 100});
      final farm = makeAnimalFarm(inv: inv);
      farm.adoptAnimal(id: 'hen-1', kind: AnimalKind.chicken);
      farm.feedAnimal('hen-1');
      farm.advanceTurn();
      expect(farm.animals['hen-1']!.isProductionReady(farm.turn), isTrue);
      final result = farm.collectProduction('hen-1');
      expect(result.outcome, AnimalOutcome.ok);
      expect(inv.get('egg'), 1);
      // After collect the cycle resets and ready becomes false until the
      // next productionEveryTurns turns elapse.
      expect(farm.animals['hen-1']!.isProductionReady(farm.turn), isFalse);
    });

    test('collectProduction before cycle completes returns productionNotReady',
        () {
      final farm = makeAnimalFarm(inv: Inventory({'forage': 100}));
      farm.adoptAnimal(id: 'cow-1', kind: AnimalKind.cow);
      // Cow cycle is 3 turns. Try collecting on turn 0.
      final result = farm.collectProduction('cow-1');
      expect(result.outcome, AnimalOutcome.productionNotReady);
    });
  });

  group('Persistence', () {
    test('Animal round-trips through toJson / fromJson', () {
      final hen = Animal(
        id: 'hen-1',
        kind: AnimalKind.chicken,
        bornAtTurn: 3,
        hunger: 0.4,
        lastProductionTurn: 5,
      );
      final json = hen.toJson();
      final restored = Animal.fromJson(json, {
        AnimalKind.chicken.id: AnimalKind.chicken,
      });
      expect(restored.id, hen.id);
      expect(restored.kind.id, hen.kind.id);
      expect(restored.bornAtTurn, hen.bornAtTurn);
      expect(restored.hunger, hen.hunger);
      expect(restored.lastProductionTurn, hen.lastProductionTurn);
      expect(restored.alive, isTrue);
    });

    test('Animal.fromJson throws if the kind is missing from the registry',
        () {
      final json = {
        'id': 'hen-1',
        'kindId': 'unknown',
        'bornAtTurn': 0,
        'hunger': 0.0,
        'lastProductionTurn': 0,
        'alive': true,
      };
      expect(
        () => Animal.fromJson(json, const {}),
        throwsStateError,
      );
    });
  });
}
