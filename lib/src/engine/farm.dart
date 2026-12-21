import '../animals/animal.dart';
import '../animals/animal_event.dart';
import '../animals/animal_kind.dart';
import '../animals/animal_outcome.dart';
import '../economy/pricing.dart';
import '../economy/season.dart';
import '../processing/inventory.dart';
import '../processing/processing_batch_outcome.dart';
import '../processing/processing_event.dart';
import '../processing/processing_queue.dart';
import '../processing/processing_recipe.dart';
import '../weather/weather_provider.dart';
import 'crop.dart';
import 'crop_family.dart';
import 'farm_event.dart';
import 'field.dart';

/// Top-level facade. Host apps interact with this class; the
/// individual subsystems are exposed as properties for advanced
/// callers that need direct access.
///
/// A `Farm` is mutable. The kit does not impose any concurrency
/// model; callers that need thread safety wrap operations on the
/// host side.
///
/// ## Events
///
/// The farm accumulates `FarmEvent` instances as actions happen
/// (turn advances, plantings, harvests). Hosts pull them with
/// `drainEvents()` after each call. The engine never decides how
/// events are presented; that's the host's responsibility.
class Farm {
  /// Fields managed by this farm. Order is stable after construction.
  final List<Field> fields;

  /// Weather data source consumed each turn.
  final WeatherProvider weather;

  /// Economy strategy. Defaults to `LinearQualityPricing`.
  final EconomyProvider economy;

  /// Total turns elapsed since the farm started. Increments on every
  /// successful `advanceTurn()` call.
  int _turn = 0;

  /// Public read-only view of the elapsed turn count.
  int get turn => _turn;

  /// Cumulative count of harvests across all fields. Drives
  /// `harvestMilestone` events.
  int _totalHarvests = 0;
  int get totalHarvests => _totalHarvests;

  /// Whether the farm has ever harvested a nitrogen-fixing crop.
  /// First-time event uses this flag.
  bool _firstNitrogenFixerSeen = false;

  /// Internal: tracks the longest running rotation streak per field
  /// so we can emit `rotationStreak` only when the streak grows.
  final Map<String, int> _rotationLength = {};

  /// Internal: tracks the most recently emitted fertility band per
  /// field, so warning / critical / restored events fire exactly
  /// once on transition instead of every turn.
  final Map<String, _FertilityBand> _lastFertilityBand = {};

  /// Internal: tracks the most recently emitted pest band per field,
  /// for the same single-fire reason as the fertility band.
  final Map<String, _PestBand> _lastPestBand = {};

  /// Buffered events. Hosts pull and clear with `drainEvents()`.
  final List<FarmEvent> _events = [];

  /// Maximum actions the player can take per turn. `null` disables
  /// the budget (every action is free, behaviour identical to
  /// pre-0.7 farms). Default `null` for backwards compatibility —
  /// hosts adopt the budget by passing a positive integer.
  final int? actionsPerTurn;

  /// Remaining actions in the current turn. Decremented by `plant`,
  /// `harvest`, `treat`. Refilled to `actionsPerTurn` on
  /// `advanceTurn`. When `actionsPerTurn` is `null`, this stays
  /// `null` and no checks are made.
  int? _actionsRemaining;
  int? get actionsRemaining => _actionsRemaining;

  /// If `true`, the season calendar is shifted six months so summer
  /// lines up with the December-February window typical of southern
  /// hemisphere countries (Paraguay, Argentina, southern Brazil,
  /// Australia). Defaults to `false` for backwards compatibility.
  /// See `seasonForTurn` in `economy/season.dart` for the underlying
  /// rule.
  final bool southernHemisphere;

  /// Growth quality multiplier applied per turn when the planted crop
  /// has a non-empty `preferredSeasons` and the current season is not
  /// in that set. Default `0.6` (40% slower growth and quality
  /// accumulation). Set to `1.0` to disable the penalty while keeping
  /// the `plantedOffSeason` event for warnings only.
  final double offSeasonGrowthFactor;

  /// Shared inventory used by the processing pipeline. Hosts that do
  /// not use processing leave it `null` (default) — every processing
  /// call then returns `unknownQueue` / `unknownRecipe`. Hosts that
  /// opt in pass a fresh `Inventory()` or one rehydrated from save.
  /// Mutated in-place by `startProcessing` and `advanceTurn`.
  final Inventory? inventory;

  /// Registered processing recipes keyed by `ProcessingRecipe.id`.
  /// Empty (default) means no recipes available — the host must
  /// register at least one to call `startProcessing`.
  final Map<String, ProcessingRecipe> processingRecipes;

  /// Registered processing stations keyed by `ProcessingQueue.id`.
  /// Empty (default) means no stations. Each station is independent
  /// and has its own `maxParallel` capacity.
  final Map<String, ProcessingQueue> processingQueues;

  final List<ProcessingEvent> _processingEvents = [];

  /// Live animals on the farm, keyed by id. Empty (default) means the
  /// host did not adopt the husbandry subsystem — every animal call
  /// short-circuits with `unknownAnimal` and `advanceTurn` skips the
  /// husbandry drain. Mutated in-place by `adoptAnimal`, `feedAnimal`,
  /// `collectProduction` and `advanceTurn`.
  final Map<String, Animal> animals;

  /// Registered animal kinds, keyed by `AnimalKind.id`. Built-ins
  /// (`chicken`, `cow`, `pig`) are auto-registered for convenience;
  /// hosts can override or add more by passing `animalKinds`.
  final Map<String, AnimalKind> animalKinds;

  final List<AnimalEvent> _animalEvents = [];

  /// Per-animal tracking so the hungry / starving / production-ready
  /// events fire exactly once per crossing instead of every turn.
  final Map<String, _HungerBand> _lastHungerBand = {};
  final Map<String, bool> _productionReadyAnnounced = {};

  Farm({
    required this.fields,
    required this.weather,
    EconomyProvider? economy,
    this.actionsPerTurn,
    this.southernHemisphere = false,
    this.offSeasonGrowthFactor = 0.6,
    this.inventory,
    List<ProcessingRecipe>? processingRecipes,
    List<ProcessingQueue>? processingQueues,
    List<Animal>? initialAnimals,
    List<AnimalKind>? animalKinds,
  })  : economy = economy ?? const LinearQualityPricing(),
        processingRecipes = {
          for (final r in processingRecipes ?? const <ProcessingRecipe>[])
            r.id: r,
        },
        processingQueues = {
          for (final q in processingQueues ?? const <ProcessingQueue>[])
            q.id: q,
        },
        animals = {
          for (final a in initialAnimals ?? const <Animal>[]) a.id: a,
        },
        animalKinds = {
          // Built-ins first so host overrides win on collision.
          AnimalKind.chicken.id: AnimalKind.chicken,
          AnimalKind.cow.id: AnimalKind.cow,
          AnimalKind.pig.id: AnimalKind.pig,
          for (final k in animalKinds ?? const <AnimalKind>[]) k.id: k,
        } {
    for (final f in fields) {
      _lastFertilityBand[f.id] = _bandOf(f.fertility);
      _lastPestBand[f.id] = _pestBandOf(f.pestPressure);
    }
    for (final a in animals.values) {
      _lastHungerBand[a.id] = _hungerBandOf(a.hunger);
      _productionReadyAnnounced[a.id] = false;
    }
    _actionsRemaining = actionsPerTurn;
  }

  /// Throws `OutOfActionsError` if the action budget is enabled and
  /// hits zero before the action runs. Hosts that catch this can
  /// nudge the player ("se te acabaron las acciones esta semana").
  void _consumeAction() {
    if (actionsPerTurn == null) return;
    final remaining = _actionsRemaining ?? 0;
    if (remaining <= 0) {
      throw OutOfActionsError(
          'No hay acciones disponibles esta semana. Pasá la semana.');
    }
    _actionsRemaining = remaining - 1;
  }

  /// Resolved season for the current turn, taking
  /// `southernHemisphere` into account. Pure derived value — callers
  /// may read it freely each frame.
  Season get currentSeason =>
      seasonForTurn(_turn, southernHemisphere: southernHemisphere);

  /// Look up a field by id. Throws `StateError` if no such field
  /// exists — consumers expected to know which ids are present.
  Field field(String id) {
    return fields.firstWhere(
      (f) => f.id == id,
      orElse: () => throw StateError('No field with id "$id".'),
    );
  }

  /// Plant a crop on a specific field. Convenience method that
  /// delegates to `Field.plant`. Emits `monoCultureWarning` /
  /// `monoCultureCritical` if the same family piles up on the field.
  ///
  /// Consumes one action from the per-turn budget if `actionsPerTurn`
  /// is set; throws `OutOfActionsError` when the budget is exhausted.
  void plant({required String fieldId, required Crop crop}) {
    _consumeAction();
    final f = field(fieldId);
    f.plant(crop);
    // Off-season warning: emitted only when the crop opted in to
    // season classification (non-empty preferredSeasons) and the
    // current season is not in that set. Hosts decide how to surface
    // it (toast, banner, or ignore for tutorials).
    if (crop.preferredSeasons.isNotEmpty && !crop.isInSeason(currentSeason)) {
      _events.add(FarmEvent(
        kind: FarmEventKind.plantedOffSeason,
        fieldId: fieldId,
        crop: crop,
        family: crop.family,
        metadata: {
          'season': currentSeason,
          'preferredSeasons': crop.preferredSeasons.toList(),
        },
      ));
    }
    final streak = f.consecutiveSameFamily;
    if (streak == 1) {
      _events.add(FarmEvent(
        kind: FarmEventKind.monoCultureWarning,
        fieldId: fieldId,
        crop: crop,
        family: crop.family,
        metadata: {'streak': streak + 1},
      ));
    } else if (streak >= 2) {
      _events.add(FarmEvent(
        kind: FarmEventKind.monoCultureCritical,
        fieldId: fieldId,
        crop: crop,
        family: crop.family,
        metadata: {'streak': streak + 1},
      ));
    }

    // Detect rotation streaks: count fields where the planted crop
    // family differs from `lastHarvestedFamily`. Pure rotation
    // increments the per-field counter; mono-culture resets it.
    final lastFam = f.lastHarvestedFamily;
    if (lastFam != null && lastFam != crop.family && crop.family != CropFamily.other) {
      final newLen = (_rotationLength[fieldId] ?? 0) + 1;
      _rotationLength[fieldId] = newLen;
      if (newLen >= 3) {
        _events.add(FarmEvent(
          kind: FarmEventKind.rotationStreak,
          fieldId: fieldId,
          crop: crop,
          family: crop.family,
          metadata: {'length': newLen},
        ));
      }
    } else {
      _rotationLength[fieldId] = 0;
    }
  }

  /// Advance the simulation by one turn. Pulls a fresh weather
  /// sample and applies it uniformly to every planted field. Returns
  /// the weather factor used so callers can display it.
  ///
  /// After advancing, scans every field for fertility-band crossings
  /// and emits the corresponding events.
  double advanceTurn() {
    _turn += 1;
    // Recargar el presupuesto de acciones para el nuevo turno. Si
    // el budget está deshabilitado (`actionsPerTurn == null`), esto
    // se queda en null y `_consumeAction` no chequea nada.
    _actionsRemaining = actionsPerTurn;
    final w = weather.sample(turn: _turn);
    final season = currentSeason;
    for (final f in fields) {
      // Off-season growth penalty applies only when the planted crop
      // declares preferred seasons and the current one is not in the
      // set. Empty (default) and matching seasons get the neutral
      // factor 1.0, preserving the pre-0.8 behaviour exactly.
      final c = f.crop;
      final seasonFactor = (c != null && !c.isInSeason(season))
          ? offSeasonGrowthFactor
          : 1.0;
      f.advance(
        weatherFactor: w.growthFactor,
        pestRisk: w.pestRisk,
        seasonFactor: seasonFactor,
      );
      _checkFertilityBand(f);
      _checkPestBand(f);
    }
    _drainProcessing();
    _advanceAnimals();
    return w.growthFactor;
  }

  /// Register a new animal with the farm. Hosts mint the id (uuid,
  /// slug, autoincrement — the kit does not impose a scheme). Emits
  /// an `adopted` event so UIs can celebrate the new resident.
  ///
  /// Throws `StateError` if [id] is already taken — adopting twice is
  /// always a programming error.
  void adoptAnimal({required String id, required AnimalKind kind}) {
    if (animals.containsKey(id)) {
      throw StateError('Animal with id "$id" already adopted.');
    }
    if (!animalKinds.containsKey(kind.id)) {
      // Auto-register kinds passed inline so hosts don't have to
      // declare them up-front. Mirrors the lax processing recipe lookup
      // — convenience over strictness for solo developers.
      animalKinds[kind.id] = kind;
    }
    final animal = Animal(id: id, kind: kind, bornAtTurn: _turn);
    animals[id] = animal;
    _lastHungerBand[id] = _HungerBand.healthy;
    _productionReadyAnnounced[id] = false;
    _animalEvents.add(AnimalEvent(
      kind: AnimalEventKind.adopted,
      animalId: id,
      metadata: {'kindId': kind.id, 'bornAtTurn': _turn},
    ));
  }

  /// Feed an animal one meal (`kind.feedPerMeal * amount` units of
  /// `kind.feedId` from the inventory). On success, hunger resets to
  /// zero and an `fed` event fires. On insufficient stock, an
  /// `feedFailedInsufficientStock` event fires and hunger is
  /// unaffected — the animal stays where it was.
  ///
  /// Returns an [AnimalActionResult] mirroring the outcome so callers
  /// can branch without subscribing to the event stream.
  AnimalActionResult feedAnimal(String animalId, {int amount = 1}) {
    assert(amount >= 1, 'amount must be >= 1');
    final inv = inventory;
    if (inv == null) {
      return const AnimalActionResult.failed(
        AnimalOutcome.inventoryNotConfigured,
        'Inventory is not configured on this Farm; animal husbandry is disabled.',
      );
    }
    final animal = animals[animalId];
    if (animal == null) {
      return AnimalActionResult.failed(
        AnimalOutcome.unknownAnimal,
        'Unknown animal "$animalId".',
      );
    }
    if (!animal.alive) {
      return const AnimalActionResult.failed(
        AnimalOutcome.animalDead,
        'Animal is dead; feeding is a no-op.',
      );
    }
    final cost = animal.kind.feedPerMeal * amount;
    final needs = <String, double>{animal.kind.feedId: cost};
    if (!inv.canConsume(needs)) {
      _animalEvents.add(AnimalEvent(
        kind: AnimalEventKind.feedFailedInsufficientStock,
        animalId: animalId,
        metadata: {'feedId': animal.kind.feedId, 'needs': cost},
      ));
      return const AnimalActionResult.failed(
        AnimalOutcome.insufficientFeed,
        'Inventory does not cover the feed cost.',
      );
    }
    inv.consume(needs);
    animal.hunger = 0;
    _lastHungerBand[animalId] = _HungerBand.healthy;
    _animalEvents.add(AnimalEvent(
      kind: AnimalEventKind.fed,
      animalId: animalId,
      metadata: {'feedId': animal.kind.feedId, 'feedAmount': cost},
    ));
    return const AnimalActionResult.ok();
  }

  /// Collect the production cycle of an animal. Adds
  /// `kind.productionAmount` units of `kind.productionId` to the
  /// inventory and resets the production timer. No-op if the cycle
  /// has not completed yet — callers can poll `Animal.isProductionReady`
  /// to know in advance.
  AnimalActionResult collectProduction(String animalId) {
    final inv = inventory;
    if (inv == null) {
      return const AnimalActionResult.failed(
        AnimalOutcome.inventoryNotConfigured,
      );
    }
    final animal = animals[animalId];
    if (animal == null) {
      return const AnimalActionResult.failed(AnimalOutcome.unknownAnimal);
    }
    if (!animal.alive) {
      return const AnimalActionResult.failed(AnimalOutcome.animalDead);
    }
    if (!animal.isProductionReady(_turn)) {
      return const AnimalActionResult.failed(
        AnimalOutcome.productionNotReady,
        'Animal has not finished its production cycle yet.',
      );
    }
    inv.add(animal.kind.productionId, animal.kind.productionAmount);
    animal.lastProductionTurn = _turn;
    _productionReadyAnnounced[animalId] = false;
    _animalEvents.add(AnimalEvent(
      kind: AnimalEventKind.productionCollected,
      animalId: animalId,
      metadata: {
        'outputId': animal.kind.productionId,
        'units': animal.kind.productionAmount,
      },
    ));
    return const AnimalActionResult.ok();
  }

  /// Pull every animal event accumulated since the last call. Mirrors
  /// `drainEvents` and `drainProcessingEvents`.
  List<AnimalEvent> drainAnimalEvents() {
    if (_animalEvents.isEmpty) return const [];
    final copy = List<AnimalEvent>.unmodifiable(_animalEvents);
    _animalEvents.clear();
    return copy;
  }

  /// Per-turn animal tick. Order matters:
  ///   1. Kill animals that finished the previous turn at full hunger
  ///      and were not fed before this turn (gives the player a full
  ///      turn of grace after the `starving` event fires).
  ///   2. Apply this turn's hunger increment.
  ///   3. Re-check the hunger band so hungry / starving events fire
  ///      exactly once per crossing.
  ///   4. Announce productionReady if the cycle just completed.
  void _advanceAnimals() {
    if (animals.isEmpty) return;
    for (final animal in animals.values) {
      if (!animal.alive) continue;
      if (animal.hunger >= 1.0) {
        animal.alive = false;
        _animalEvents.add(AnimalEvent(
          kind: AnimalEventKind.died,
          animalId: animal.id,
          metadata: {'cause': 'starvation', 'turn': _turn},
        ));
        continue;
      }
      final newHunger = (animal.hunger + animal.kind.hungerPerTurn)
          .clamp(0.0, 1.0);
      animal.hunger = newHunger;
      _checkHungerBand(animal);
      if (animal.isProductionReady(_turn) &&
          !(_productionReadyAnnounced[animal.id] ?? false)) {
        _productionReadyAnnounced[animal.id] = true;
        _animalEvents.add(AnimalEvent(
          kind: AnimalEventKind.productionReady,
          animalId: animal.id,
          metadata: {
            'outputId': animal.kind.productionId,
            'units': animal.kind.productionAmount,
          },
        ));
      }
    }
  }

  void _checkHungerBand(Animal animal) {
    final newBand = _hungerBandOf(animal.hunger);
    final oldBand = _lastHungerBand[animal.id] ?? _HungerBand.healthy;
    if (newBand == oldBand) return;
    _lastHungerBand[animal.id] = newBand;
    switch (newBand) {
      case _HungerBand.hungry:
        if (oldBand == _HungerBand.healthy) {
          _animalEvents.add(AnimalEvent(
            kind: AnimalEventKind.hungry,
            animalId: animal.id,
            metadata: {'hunger': animal.hunger},
          ));
        }
        break;
      case _HungerBand.starving:
        _animalEvents.add(AnimalEvent(
          kind: AnimalEventKind.starving,
          animalId: animal.id,
          metadata: {'hunger': animal.hunger},
        ));
        break;
      case _HungerBand.healthy:
        // No event on the way down — `fed` already covers that.
        break;
    }
  }

  static _HungerBand _hungerBandOf(double hunger) {
    if (hunger >= 1.0) return _HungerBand.starving;
    if (hunger >= 0.5) return _HungerBand.hungry;
    return _HungerBand.healthy;
  }

  /// Start a processing batch in [queueId] for [recipeId], optionally
  /// for several batch units of the same recipe at once. Validates
  /// the queue and recipe exist, the queue has a free slot, and the
  /// inventory holds enough of every input. On success the inputs
  /// are deducted atomically and the batch is enqueued.
  ///
  /// Emits a `ProcessingEvent` matching the outcome regardless of
  /// success — hosts can listen to the event stream to log every
  /// attempt. The return value carries the same outcome synchronously
  /// for callers that prefer a direct branch.
  ///
  /// Returns `unknownQueue` / `unknownRecipe` if `inventory` is `null`
  /// — processing is opt-in, hosts that did not pass an inventory at
  /// construction time are not expected to call this method.
  ProcessingStartResult startProcessing({
    required String queueId,
    required String recipeId,
    int amount = 1,
  }) {
    assert(amount >= 1, 'amount must be >= 1');
    final inv = inventory;
    if (inv == null) {
      return const ProcessingStartResult.failed(
        ProcessingBatchOutcome.unknownQueue,
        'Inventory is not configured on this Farm; processing is disabled.',
      );
    }
    final queue = processingQueues[queueId];
    if (queue == null) {
      return ProcessingStartResult.failed(
        ProcessingBatchOutcome.unknownQueue,
        'Unknown processing queue "$queueId".',
      );
    }
    final recipe = processingRecipes[recipeId];
    if (recipe == null) {
      return ProcessingStartResult.failed(
        ProcessingBatchOutcome.unknownRecipe,
        'Unknown processing recipe "$recipeId".',
      );
    }
    if (!queue.hasFreeSlot) {
      _processingEvents.add(ProcessingEvent(
        kind: ProcessingEventKind.batchFailedQueueFull,
        queueId: queueId,
        recipeId: recipeId,
        metadata: {'maxParallel': queue.maxParallel},
      ));
      return const ProcessingStartResult.failed(
        ProcessingBatchOutcome.queueFull,
        'Queue is at capacity.',
      );
    }
    final scaledInputs = <String, double>{
      for (final entry in recipe.inputs.entries)
        entry.key: entry.value * amount,
    };
    if (!inv.canConsume(scaledInputs)) {
      _processingEvents.add(ProcessingEvent(
        kind: ProcessingEventKind.batchFailedInsufficientStock,
        queueId: queueId,
        recipeId: recipeId,
        metadata: {'needs': scaledInputs},
      ));
      return const ProcessingStartResult.failed(
        ProcessingBatchOutcome.insufficientStock,
        'Inventory does not cover the recipe inputs.',
      );
    }
    inv.consume(scaledInputs);
    final batch = ProcessingBatch(
      recipeId: recipeId,
      startedAtTurn: _turn,
      amount: amount,
    );
    queue.enqueue(batch);
    _processingEvents.add(ProcessingEvent(
      kind: ProcessingEventKind.batchStarted,
      queueId: queueId,
      recipeId: recipeId,
      metadata: {
        'amount': amount,
        'finishesAtTurn': batch.finishesAtTurn(recipe),
      },
    ));
    return const ProcessingStartResult.ok();
  }

  /// Drain every queue, depositing finished outputs into the
  /// inventory and emitting `batchFinished` events. Called at the end
  /// of `advanceTurn`. Hosts can also call it manually after
  /// rehydrating from a save where several turns elapsed offline.
  void _drainProcessing() {
    final inv = inventory;
    if (inv == null) return;
    for (final queue in processingQueues.values) {
      final ready = queue.drainReadyAt(_turn, processingRecipes);
      for (final batch in ready) {
        final recipe = processingRecipes[batch.recipeId];
        if (recipe == null) continue;
        final units = recipe.outputAmount * batch.amount;
        inv.add(recipe.outputId, units);
        _processingEvents.add(ProcessingEvent(
          kind: ProcessingEventKind.batchFinished,
          queueId: queue.id,
          recipeId: recipe.id,
          metadata: {
            'outputId': recipe.outputId,
            'units': units,
            'amount': batch.amount,
          },
        ));
      }
    }
  }

  /// Pull every processing event accumulated since the last call.
  /// Mirrors `drainEvents()` but for the processing-specific stream.
  /// Returns an immutable copy and clears the internal buffer.
  List<ProcessingEvent> drainProcessingEvents() {
    if (_processingEvents.isEmpty) return const [];
    final copy = List<ProcessingEvent>.unmodifiable(_processingEvents);
    _processingEvents.clear();
    return copy;
  }

  /// Harvest a single field. See `Field.harvest`. Emits
  /// `perfectQuality`, `firstNitrogenFixerHarvested`, and
  /// `harvestMilestone` events as applicable.
  ///
  /// Consumes one action from the per-turn budget if `actionsPerTurn`
  /// is set; throws `OutOfActionsError` when exhausted.
  double harvest(String fieldId) {
    _consumeAction();
    final f = field(fieldId);
    final crop = f.crop;
    final qualityBefore = f.quality;
    final yieldAmount = f.harvest();
    if (yieldAmount <= 0 || crop == null) return yieldAmount;

    _totalHarvests += 1;

    if (qualityBefore > 0.95) {
      _events.add(FarmEvent(
        kind: FarmEventKind.perfectQuality,
        fieldId: fieldId,
        crop: crop,
        family: crop.family,
        metadata: {
          'quality': qualityBefore,
          'yield': yieldAmount,
        },
      ));
    }

    if (crop.fixesNitrogen && !_firstNitrogenFixerSeen) {
      _firstNitrogenFixerSeen = true;
      _events.add(FarmEvent(
        kind: FarmEventKind.firstNitrogenFixerHarvested,
        fieldId: fieldId,
        crop: crop,
        family: crop.family,
      ));
    }

    if (_totalHarvests == 5 ||
        _totalHarvests == 25 ||
        _totalHarvests == 100 ||
        (_totalHarvests > 100 && _totalHarvests % 100 == 0)) {
      _events.add(FarmEvent(
        kind: FarmEventKind.harvestMilestone,
        metadata: {'total': _totalHarvests},
      ));
    }

    // Harvest may also push fertility above the restored threshold
    // (legume covers add fertility). Re-check the band.
    _checkFertilityBand(f);
    // Cosechar rompe el ciclo de plagas — el pestPressure cae al 30%.
    // Re-emitir el band check para que `pestCleared` se dispare si
    // cruza hacia abajo de 0.1.
    _checkPestBand(f);
    return yieldAmount;
  }

  /// Apply a pest treatment to a single field. Reduces the field's
  /// `pestPressure` by `reduction` (default `0.5`, clamped at 0).
  /// Emits `pestCleared` if the pressure crosses below the healthy
  /// threshold. Consumes one action from the per-turn budget if
  /// `actionsPerTurn` is set; throws `OutOfActionsError` when
  /// exhausted.
  void treat(String fieldId, {double reduction = 0.5}) {
    _consumeAction();
    final f = field(fieldId);
    f.applyTreatment(reduction: reduction);
    _checkPestBand(f);
  }

  /// Pull every event accumulated since the last call. Returns an
  /// immutable copy and clears the internal buffer. Hosts call this
  /// after each engine action and route the events to whatever UI
  /// surface they want.
  List<FarmEvent> drainEvents() {
    if (_events.isEmpty) return const [];
    final copy = List<FarmEvent>.unmodifiable(_events);
    _events.clear();
    return copy;
  }

  /// Internal hook for serialization. Sets the turn counter without
  /// running the loop. Not part of the public API.
  void hydrateTurn(int turn) {
    _turn = turn;
  }

  /// Internal hook for serialization to seed the harvest counter and
  /// nitrogen-fixer flag from persisted state. Not part of the public API.
  void hydrateCounters({required int totalHarvests, required bool firstNitrogenFixerSeen}) {
    _totalHarvests = totalHarvests;
    _firstNitrogenFixerSeen = firstNitrogenFixerSeen;
  }

  // ── Fertility band tracking ──────────────────────────────────────
  void _checkFertilityBand(Field f) {
    final newBand = _bandOf(f.fertility);
    final oldBand = _lastFertilityBand[f.id] ?? _FertilityBand.healthy;
    if (newBand == oldBand) return;
    _lastFertilityBand[f.id] = newBand;
    switch (newBand) {
      case _FertilityBand.warning:
        if (oldBand == _FertilityBand.healthy) {
          _events.add(FarmEvent(
            kind: FarmEventKind.fertilityWarning,
            fieldId: f.id,
            metadata: {'fertility': f.fertility},
          ));
        }
        break;
      case _FertilityBand.critical:
        _events.add(FarmEvent(
          kind: FarmEventKind.fertilityCritical,
          fieldId: f.id,
          metadata: {'fertility': f.fertility},
        ));
        break;
      case _FertilityBand.healthy:
        if (oldBand != _FertilityBand.healthy) {
          _events.add(FarmEvent(
            kind: FarmEventKind.fertilityRestored,
            fieldId: f.id,
            metadata: {'fertility': f.fertility},
          ));
        }
        break;
    }
  }

  static _FertilityBand _bandOf(double fertility) {
    if (fertility < 0.3) return _FertilityBand.critical;
    if (fertility < 0.5) return _FertilityBand.warning;
    return _FertilityBand.healthy;
  }

  // ── Pest band tracking ──────────────────────────────────────────
  void _checkPestBand(Field f) {
    final newBand = _pestBandOf(f.pestPressure);
    final oldBand = _lastPestBand[f.id] ?? _PestBand.healthy;
    if (newBand == oldBand) return;
    _lastPestBand[f.id] = newBand;
    switch (newBand) {
      case _PestBand.outbreak:
        if (oldBand == _PestBand.healthy) {
          _events.add(FarmEvent(
            kind: FarmEventKind.pestOutbreak,
            fieldId: f.id,
            crop: f.crop,
            family: f.crop?.family,
            metadata: {'pestPressure': f.pestPressure},
          ));
        }
        break;
      case _PestBand.critical:
        _events.add(FarmEvent(
          kind: FarmEventKind.pestCritical,
          fieldId: f.id,
          crop: f.crop,
          family: f.crop?.family,
          metadata: {'pestPressure': f.pestPressure},
        ));
        break;
      case _PestBand.healthy:
        if (oldBand != _PestBand.healthy) {
          _events.add(FarmEvent(
            kind: FarmEventKind.pestCleared,
            fieldId: f.id,
            crop: f.crop,
            family: f.crop?.family,
            metadata: {'pestPressure': f.pestPressure},
          ));
        }
        break;
    }
  }

  static _PestBand _pestBandOf(double pestPressure) {
    if (pestPressure > 0.7) return _PestBand.critical;
    if (pestPressure > 0.3) return _PestBand.outbreak;
    return _PestBand.healthy;
  }
}

enum _FertilityBand { healthy, warning, critical }
enum _PestBand { healthy, outbreak, critical }
enum _HungerBand { healthy, hungry, starving }

/// Thrown by `Farm.plant` / `Farm.harvest` / `Farm.treat` when the
/// per-turn action budget has been consumed. Hosts catch this to
/// notify the player that they need to advance the week before
/// taking more actions. Messages are intended for display.
class OutOfActionsError extends StateError {
  OutOfActionsError(super.message);
}
