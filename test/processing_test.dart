import 'package:flutter_test/flutter_test.dart';
import 'package:oksigenia_farmkit/oksigenia_farmkit.dart';

Farm makeProcessingFarm({
  Inventory? inv,
  int slots = 1,
  List<ProcessingRecipe>? recipes,
}) =>
    Farm(
      fields: [Field(id: 'f', size: 1.0, soil: SoilType.loam)],
      weather: const MockWeatherProvider.seasonal(),
      inventory: inv ?? Inventory({'cassava': 10.0}),
      processingRecipes: recipes ?? const [ProcessingRecipe.flourFromCassava],
      processingQueues: [
        ProcessingQueue(id: 'mill', maxParallel: slots),
      ],
    );

void main() {
  group('Inventory', () {
    test('add accumulates and consume deducts', () {
      final inv = Inventory();
      inv.add('cassava', 3);
      inv.add('cassava', 2);
      expect(inv.get('cassava'), 5);
      inv.consume({'cassava': 2});
      expect(inv.get('cassava'), 3);
    });

    test('canConsume false on shortage, true on exact match', () {
      final inv = Inventory({'cassava': 5});
      expect(inv.canConsume({'cassava': 5}), isTrue);
      expect(inv.canConsume({'cassava': 6}), isFalse);
      expect(inv.canConsume({'unknown': 1}), isFalse);
    });

    test('consume throws on shortage and leaves inventory untouched', () {
      final inv = Inventory({'cassava': 1});
      expect(
        () => inv.consume({'cassava': 5}),
        throwsStateError,
      );
      expect(inv.get('cassava'), 1);
    });

    test('add rejects negative amounts', () {
      final inv = Inventory();
      expect(() => inv.add('cassava', -1), throwsArgumentError);
    });

    test('toJson / fromJson round-trips', () {
      final inv = Inventory({'cassava': 4.0, 'cheese': 0.5});
      final raw = inv.toJson();
      final restored = Inventory.fromJson(raw);
      expect(restored.get('cassava'), 4.0);
      expect(restored.get('cheese'), 0.5);
    });
  });

  group('ProcessingQueue', () {
    test('enforces maxParallel cap', () {
      final q = ProcessingQueue(id: 'mill', maxParallel: 2);
      q.enqueue(const ProcessingBatch(recipeId: 'r', startedAtTurn: 0));
      q.enqueue(const ProcessingBatch(recipeId: 'r', startedAtTurn: 0));
      expect(q.hasFreeSlot, isFalse);
      expect(
        () => q.enqueue(const ProcessingBatch(recipeId: 'r', startedAtTurn: 0)),
        throwsStateError,
      );
    });

    test('drainReadyAt returns only matured batches', () {
      const recipe = ProcessingRecipe.flourFromCassava; // turnsToProcess = 1
      final q = ProcessingQueue(id: 'mill', maxParallel: 3);
      q.enqueue(ProcessingBatch(recipeId: recipe.id, startedAtTurn: 0));
      q.enqueue(ProcessingBatch(recipeId: recipe.id, startedAtTurn: 2));
      final ready = q.drainReadyAt(1, {recipe.id: recipe});
      expect(ready, hasLength(1));
      expect(ready.first.startedAtTurn, 0);
      expect(q.active, hasLength(1));
      expect(q.active.first.startedAtTurn, 2);
    });
  });

  group('Farm.startProcessing', () {
    test('happy path: consumes inputs, enqueues batch, emits event', () {
      final inv = Inventory({'cassava': 5});
      final farm = makeProcessingFarm(inv: inv);
      final result = farm.startProcessing(
        queueId: 'mill',
        recipeId: ProcessingRecipe.flourFromCassava.id,
      );
      expect(result.ok, isTrue);
      expect(inv.get('cassava'), 3); // 5 - 2
      expect(farm.processingQueues['mill']!.active, hasLength(1));
      final events = farm.drainProcessingEvents();
      expect(events.first.kind, ProcessingEventKind.batchStarted);
    });

    test('insufficient stock leaves inventory untouched and reports', () {
      final inv = Inventory({'cassava': 1});
      final farm = makeProcessingFarm(inv: inv);
      final result = farm.startProcessing(
        queueId: 'mill',
        recipeId: ProcessingRecipe.flourFromCassava.id,
      );
      expect(result.ok, isFalse);
      expect(result.outcome, ProcessingBatchOutcome.insufficientStock);
      expect(inv.get('cassava'), 1);
      expect(farm.processingQueues['mill']!.active, isEmpty);
      final events = farm.drainProcessingEvents();
      expect(events.first.kind,
          ProcessingEventKind.batchFailedInsufficientStock);
    });

    test('queue full rejects without consuming inputs', () {
      final inv = Inventory({'cassava': 100});
      final farm = makeProcessingFarm(inv: inv, slots: 1);
      farm.startProcessing(
        queueId: 'mill',
        recipeId: ProcessingRecipe.flourFromCassava.id,
      );
      farm.drainProcessingEvents();
      final beforeStock = inv.get('cassava');
      final result = farm.startProcessing(
        queueId: 'mill',
        recipeId: ProcessingRecipe.flourFromCassava.id,
      );
      expect(result.ok, isFalse);
      expect(result.outcome, ProcessingBatchOutcome.queueFull);
      expect(inv.get('cassava'), beforeStock);
    });

    test('unknown queue and recipe fail gracefully', () {
      final farm = makeProcessingFarm();
      expect(
        farm
            .startProcessing(queueId: 'missing', recipeId: 'flour_from_cassava')
            .outcome,
        ProcessingBatchOutcome.unknownQueue,
      );
      expect(
        farm.startProcessing(queueId: 'mill', recipeId: 'missing').outcome,
        ProcessingBatchOutcome.unknownRecipe,
      );
    });

    test('amount > 1 scales inputs and output proportionally', () {
      final inv = Inventory({'cassava': 10});
      final farm = makeProcessingFarm(inv: inv);
      final result = farm.startProcessing(
        queueId: 'mill',
        recipeId: ProcessingRecipe.flourFromCassava.id,
        amount: 3,
      );
      expect(result.ok, isTrue);
      expect(inv.get('cassava'), 4); // 10 - 2*3
      farm.advanceTurn();
      expect(inv.get('cassava_flour'), 3.0); // 1 * 3
    });
  });

  group('advanceTurn drains ready batches', () {
    test('output lands in inventory after turnsToProcess', () {
      final inv = Inventory({'cassava': 4});
      final farm = makeProcessingFarm(inv: inv);
      farm.startProcessing(
        queueId: 'mill',
        recipeId: ProcessingRecipe.flourFromCassava.id,
      );
      expect(inv.get('cassava_flour'), 0);
      farm.advanceTurn(); // turn 1, recipe.turnsToProcess = 1 → ready
      expect(inv.get('cassava_flour'), 1.0);
      expect(farm.processingQueues['mill']!.active, isEmpty);
      final events = farm.drainProcessingEvents();
      final finished = events
          .where((e) => e.kind == ProcessingEventKind.batchFinished)
          .toList();
      expect(finished, hasLength(1));
      expect(finished.first.metadata['outputId'], 'cassava_flour');
    });

    test('two-step chain: cassava → flour → chipa', () {
      // Bootstrap inventory with cassava plus the other chipa inputs
      // the host would supply (cheese, egg) outside the kit.
      final inv = Inventory({'cassava': 6, 'cheese': 1.0, 'egg': 5});
      final farm = Farm(
        fields: [Field(id: 'f', size: 1.0, soil: SoilType.loam)],
        weather: const MockWeatherProvider.seasonal(),
        inventory: inv,
        processingRecipes: const [
          ProcessingRecipe.flourFromCassava,
          ProcessingRecipe.chipaFromFlour,
        ],
        processingQueues: [
          ProcessingQueue(id: 'mill', maxParallel: 2),
          ProcessingQueue(id: 'oven', maxParallel: 1),
        ],
      );
      // Step 1: mill 2 batches of flour (4 cassava → 2 flour).
      farm.startProcessing(
        queueId: 'mill',
        recipeId: 'flour_from_cassava',
        amount: 2,
      );
      farm.advanceTurn();
      expect(inv.get('cassava_flour'), 2.0);
      // Step 2: bake 1 batch of chipa (consumes 0.5 flour + 0.3 cheese + 1 egg).
      final res = farm.startProcessing(
        queueId: 'oven',
        recipeId: 'chipa_from_flour',
      );
      expect(res.ok, isTrue);
      expect(inv.get('cassava_flour'), closeTo(1.5, 1e-9));
      farm.advanceTurn();
      expect(inv.get('chipa'), 1.0);
    });
  });
}
