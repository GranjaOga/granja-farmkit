/// Public entrypoint of the kit. Host apps import only this file:
///
///     import 'package:oksigenia_farmkit/oksigenia_farmkit.dart';
///
/// Anything under `lib/src/` is private and can change without notice.
library;

export 'src/engine/crop.dart';
export 'src/engine/crop_family.dart';
export 'src/engine/farm.dart';
export 'src/engine/farm_event.dart';
export 'src/engine/field.dart';
export 'src/engine/growth_stage.dart';
export 'src/engine/soil.dart';
export 'src/economy/pricing.dart';
export 'src/economy/season.dart';
export 'src/economy/seasonal_dynamic_pricing.dart';
export 'src/weather/climate_preset.dart';
export 'src/weather/mock_weather_provider.dart';
export 'src/weather/weather_provider.dart';
export 'src/weather/weekly_weather.dart';
export 'src/persistence/serialization.dart';
export 'src/processing/inventory.dart';
export 'src/processing/processing_batch_outcome.dart';
export 'src/processing/processing_event.dart';
export 'src/processing/processing_queue.dart';
export 'src/processing/processing_recipe.dart';
export 'src/animals/animal.dart';
export 'src/animals/animal_event.dart';
export 'src/animals/animal_kind.dart';
export 'src/animals/animal_outcome.dart';
