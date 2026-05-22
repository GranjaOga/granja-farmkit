/// Mutable bag of commodity stocks keyed by stable id. Used by the
/// processing pipeline to track raw crops, intermediate stock and
/// finished products without imposing a class hierarchy on the host.
///
/// Quantities are doubles to allow recipes that operate on fractional
/// units (e.g. `0.5` of a cheese wheel). Negative balances are not
/// allowed; the engine clamps `consume` to throw rather than overdraw
/// silently — overdrafts are programming errors, not gameplay choices.
class Inventory {
  final Map<String, double> _items;

  Inventory([Map<String, double>? initial]) : _items = {...?initial};

  /// Read-only view of the current stocks. Iteration order is
  /// insertion order (Map default).
  Map<String, double> get items => Map.unmodifiable(_items);

  /// Current stock of [id]. Missing ids return `0.0`.
  double get(String id) => _items[id] ?? 0.0;

  /// Adds [amount] of [id]. `amount` must be non-negative; pass a
  /// recipe to `consume` if you need to take stock out.
  void add(String id, double amount) {
    if (amount < 0) {
      throw ArgumentError(
          'Inventory.add requires amount >= 0; got $amount for "$id".');
    }
    if (amount == 0) return;
    _items[id] = (_items[id] ?? 0.0) + amount;
  }

  /// Whether the inventory holds enough of every key in [needs] to
  /// satisfy a transaction. Useful as a pre-check before calling
  /// `consume`, which throws on shortage.
  bool canConsume(Map<String, double> needs) {
    for (final entry in needs.entries) {
      if (get(entry.key) < entry.value) return false;
    }
    return true;
  }

  /// Removes [needs] from the inventory atomically. If any entry is
  /// short, the method throws `StateError` and leaves the inventory
  /// untouched. Hosts that want a non-throwing path call `canConsume`
  /// first.
  void consume(Map<String, double> needs) {
    if (!canConsume(needs)) {
      final missing = <String>[];
      for (final entry in needs.entries) {
        final stock = get(entry.key);
        if (stock < entry.value) {
          missing.add('${entry.key}: need ${entry.value}, have $stock');
        }
      }
      throw StateError('Inventory shortage: ${missing.join('; ')}.');
    }
    for (final entry in needs.entries) {
      final remaining = _items[entry.key]! - entry.value;
      if (remaining <= 1e-9) {
        _items.remove(entry.key);
      } else {
        _items[entry.key] = remaining;
      }
    }
  }

  /// Serialises the inventory to a plain map for persistence.
  Map<String, double> toJson() => Map<String, double>.from(_items);

  /// Rehydrates from a previously serialised map. Non-numeric values
  /// are silently dropped to keep deserialisation forgiving.
  static Inventory fromJson(Map<String, dynamic> j) {
    final inv = Inventory();
    for (final entry in j.entries) {
      final v = entry.value;
      if (v is num && v > 0) {
        inv.add(entry.key, v.toDouble());
      }
    }
    return inv;
  }
}
