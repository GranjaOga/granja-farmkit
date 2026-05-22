import 'package:flutter_test/flutter_test.dart';
import 'package:oksigenia_farmkit/oksigenia_farmkit.dart';

// A crop classified as a summer-only nightshade, so the season
// machinery has something to act on. Mirrors what a tomato-only-in-
// summer host would declare.
const summerCrop = Crop(
  id: 'summer_test',
  displayName: 'Summer test',
  turnsToMature: 4,
  preferredSoils: {SoilType.loam},
  basePrice: 10.0,
  family: CropFamily.nightshade,
  preferredSeasons: {Season.summer},
);

// A crop with empty preferredSeasons — the pre-0.8 default. Should
// behave identically across all seasons (no off-season penalty,
// no plantedOffSeason event).
const allSeasonCrop = Crop(
  id: 'allseason_test',
  displayName: 'Allseason test',
  turnsToMature: 4,
  preferredSoils: {SoilType.loam},
  basePrice: 10.0,
);

Farm makeFarm({bool southern = false, double offSeason = 0.6}) => Farm(
      fields: [Field(id: 'f', size: 1.0, soil: SoilType.loam)],
      weather: const MockWeatherProvider.seasonal(),
      southernHemisphere: southern,
      offSeasonGrowthFactor: offSeason,
    );

void main() {
  group('Crop.isInSeason', () {
    test('empty preferredSeasons matches every season', () {
      for (final s in Season.values) {
        expect(allSeasonCrop.isInSeason(s), isTrue, reason: 'season=$s');
      }
    });

    test('non-empty preferredSeasons only matches declared seasons', () {
      expect(summerCrop.isInSeason(Season.summer), isTrue);
      expect(summerCrop.isInSeason(Season.spring), isFalse);
      expect(summerCrop.isInSeason(Season.autumn), isFalse);
      expect(summerCrop.isInSeason(Season.winter), isFalse);
    });
  });

  group('Farm.currentSeason', () {
    test('starts at summer in northern hemisphere (turn 0)', () {
      final farm = makeFarm();
      expect(farm.currentSeason, Season.summer);
    });

    test('starts at winter in southern hemisphere (turn 0)', () {
      // Calendar shifted 26 weeks: turn 0 northern summer maps to
      // turn 26 in southern, which lands in the winter slot.
      final farm = makeFarm(southern: true);
      expect(farm.currentSeason, Season.winter);
    });

    test('rotates through all four seasons in 52 turns', () {
      final farm = makeFarm();
      final seen = <Season>{farm.currentSeason};
      for (var i = 0; i < 52; i++) {
        farm.advanceTurn();
        seen.add(farm.currentSeason);
      }
      expect(seen, hasLength(4));
    });
  });

  group('plantedOffSeason event', () {
    test('not emitted when crop has empty preferredSeasons', () {
      final farm = makeFarm();
      farm.plant(fieldId: 'f', crop: allSeasonCrop);
      final events = farm.drainEvents();
      expect(
        events.where((e) => e.kind == FarmEventKind.plantedOffSeason),
        isEmpty,
      );
    });

    test('not emitted when planting in a preferred season', () {
      final farm = makeFarm(); // starts in summer
      farm.plant(fieldId: 'f', crop: summerCrop);
      final events = farm.drainEvents();
      expect(
        events.where((e) => e.kind == FarmEventKind.plantedOffSeason),
        isEmpty,
      );
    });

    test('emitted when planting in a non-preferred season', () {
      final farm = makeFarm();
      // Move out of summer into autumn (13 turns).
      for (var i = 0; i < 13; i++) {
        farm.advanceTurn();
        farm.drainEvents(); // discard noise from turn advances
      }
      expect(farm.currentSeason, Season.autumn);
      farm.plant(fieldId: 'f', crop: summerCrop);
      final events = farm.drainEvents();
      final offSeason = events
          .where((e) => e.kind == FarmEventKind.plantedOffSeason)
          .toList();
      expect(offSeason, hasLength(1));
      expect(offSeason.first.crop, summerCrop);
      expect(offSeason.first.metadata['season'], Season.autumn);
    });
  });

  group('off-season growth penalty', () {
    test('off-season crop yields lower quality than in-season', () {
      // Two identical farms with the same crop. One planted in
      // summer (the crop's preferred season), the other in autumn.
      // After turnsToMature turns we expect lower quality on the
      // off-season run.
      final inSeasonFarm = makeFarm(); // starts in summer
      inSeasonFarm.plant(fieldId: 'f', crop: summerCrop);
      for (var i = 0; i < summerCrop.turnsToMature; i++) {
        inSeasonFarm.advanceTurn();
      }
      final inSeasonQuality = inSeasonFarm.field('f').quality;

      final offSeasonFarm = makeFarm();
      // Advance to autumn first so the crop is planted off-season
      // and the entire growth window stays off-season.
      for (var i = 0; i < 13; i++) {
        offSeasonFarm.advanceTurn();
      }
      offSeasonFarm.plant(fieldId: 'f', crop: summerCrop);
      for (var i = 0; i < summerCrop.turnsToMature; i++) {
        offSeasonFarm.advanceTurn();
      }
      final offSeasonQuality = offSeasonFarm.field('f').quality;

      expect(offSeasonQuality, lessThan(inSeasonQuality));
    });

    test('penalty disabled when offSeasonGrowthFactor = 1.0', () {
      // Same setup but with the penalty knob neutralised. Both
      // qualities should land in the same neighbourhood (within 5%).
      final inSeasonFarm = makeFarm(offSeason: 1.0);
      inSeasonFarm.plant(fieldId: 'f', crop: summerCrop);
      for (var i = 0; i < summerCrop.turnsToMature; i++) {
        inSeasonFarm.advanceTurn();
      }
      final inSeasonQuality = inSeasonFarm.field('f').quality;

      final offSeasonFarm = makeFarm(offSeason: 1.0);
      for (var i = 0; i < 13; i++) {
        offSeasonFarm.advanceTurn();
      }
      offSeasonFarm.plant(fieldId: 'f', crop: summerCrop);
      for (var i = 0; i < summerCrop.turnsToMature; i++) {
        offSeasonFarm.advanceTurn();
      }
      final offSeasonQuality = offSeasonFarm.field('f').quality;

      // Different seasons still yield slightly different weather,
      // but the off-season penalty itself is disabled. We tolerate
      // a small delta from the underlying weather variation.
      final delta = (inSeasonQuality - offSeasonQuality).abs();
      expect(delta, lessThan(0.20));
    });

    test('crops with empty preferredSeasons get no penalty', () {
      // The same allSeasonCrop, planted in summer and in winter,
      // should land at very similar qualities — the season machinery
      // never kicks in for it.
      final summerFarm = makeFarm();
      summerFarm.plant(fieldId: 'f', crop: allSeasonCrop);
      for (var i = 0; i < allSeasonCrop.turnsToMature; i++) {
        summerFarm.advanceTurn();
      }

      final winterFarm = makeFarm();
      // 39 turns lands us in winter (summer 0-12, autumn 13-25,
      // winter 26-38, spring 39-51). Use 30 to be safely inside.
      for (var i = 0; i < 30; i++) {
        winterFarm.advanceTurn();
      }
      winterFarm.plant(fieldId: 'f', crop: allSeasonCrop);
      for (var i = 0; i < allSeasonCrop.turnsToMature; i++) {
        winterFarm.advanceTurn();
      }

      // Both runs use the same crop with no season pref — the only
      // delta comes from weather variance per turn. Should be tight.
      final delta = (summerFarm.field('f').quality -
              winterFarm.field('f').quality)
          .abs();
      expect(delta, lessThan(0.20));
    });
  });
}
