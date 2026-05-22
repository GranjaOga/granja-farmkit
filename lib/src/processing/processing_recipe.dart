/// A production recipe: a deterministic conversion of input
/// commodities into a finished product. The kit is intentionally
/// agnostic about WHAT the inputs and outputs represent — they are
/// just stable string ids that the host app maps to its own product
/// catalog (raw crops, intermediate stock, retail products).
///
/// Two-step production chains (e.g. cassava → cassava flour → chipa)
/// are expressed as two recipes. Each step takes inputs from the
/// `Inventory`, runs for a number of turns inside a `ProcessingQueue`,
/// and deposits the output back into the inventory when finished.
///
/// The engine does not validate the economic balance of a recipe;
/// hosts are expected to tune `outputBasePrice` against the input
/// costs so that processing is profitable but not free. See
/// `EconomyProvider` for the final sell price modulation.
class ProcessingRecipe {
  /// Stable identifier across saves. Lowercase snake_case recommended.
  /// Examples: `flour_from_cassava`, `chipa_from_flour`.
  final String id;

  /// Human-readable label. Display only, never used for logic.
  final String displayName;

  /// Inventory items consumed by one batch. Keys are commodity ids
  /// (typically the source crop's `Crop.id` or another recipe's
  /// `outputId`); values are the units demanded.
  ///
  /// Example for cassava flour:
  /// ```dart
  /// inputs: { 'cassava': 2.0 }
  /// ```
  /// Example for chipa (uses flour plus other ingredients):
  /// ```dart
  /// inputs: { 'cassava_flour': 0.5, 'cheese': 0.3, 'egg': 1.0 }
  /// ```
  final Map<String, double> inputs;

  /// Stable id of the produced commodity. Goes back into the
  /// inventory when the batch finishes.
  final String outputId;

  /// Units of [outputId] produced per batch. Defaults to `1.0`.
  final double outputAmount;

  /// Number of farm turns from start to ready. `1` means the batch
  /// finishes on the next `advanceTurn`. Must be `>= 1`.
  final int turnsToProcess;

  /// Suggested sell price for one unit of the output, in the host's
  /// abstract currency. The kit's `EconomyProvider` multiplies it by
  /// quality if the host tracks quality per batch (not done by
  /// default — processed goods land in the inventory at quality 1.0
  /// and the host can override).
  final double outputBasePrice;

  const ProcessingRecipe({
    required this.id,
    required this.displayName,
    required this.inputs,
    required this.outputId,
    this.outputAmount = 1.0,
    required this.turnsToProcess,
    required this.outputBasePrice,
  })  : assert(turnsToProcess >= 1, 'turnsToProcess must be >= 1'),
        assert(outputAmount > 0, 'outputAmount must be > 0');

  /// Cassava flour: 2 units of cassava → 1 unit of flour in 1 turn.
  /// Modelled on the Paraguayan/Brazilian rural staple of milling
  /// fresh cassava root into starch and flour.
  static const ProcessingRecipe flourFromCassava = ProcessingRecipe(
    id: 'flour_from_cassava',
    displayName: 'Cassava flour',
    inputs: {'cassava': 2.0},
    outputId: 'cassava_flour',
    turnsToProcess: 1,
    outputBasePrice: 22.0,
  );

  /// Chipa (Paraguayan cassava-flour cheese bread): 0.5 units of
  /// cassava flour, 0.3 cheese, 1 egg → 1 batch of chipa in 1 turn.
  /// Two-step chain example: chain `flourFromCassava` first, then
  /// this recipe consumes the resulting flour.
  static const ProcessingRecipe chipaFromFlour = ProcessingRecipe(
    id: 'chipa_from_flour',
    displayName: 'Chipa',
    inputs: {'cassava_flour': 0.5, 'cheese': 0.3, 'egg': 1.0},
    outputId: 'chipa',
    turnsToProcess: 1,
    outputBasePrice: 45.0,
  );

  /// Default library shipped with the kit. Hosts may ignore it and
  /// declare their own recipes through the `ProcessingRecipe`
  /// constructor.
  static const List<ProcessingRecipe> defaultLibrary = [
    flourFromCassava,
    chipaFromFlour,
  ];

  @override
  bool operator ==(Object other) =>
      other is ProcessingRecipe && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
