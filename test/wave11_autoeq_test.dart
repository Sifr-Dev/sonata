import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/domain/autoeq.dart';

AutoEqFilter _pk(double freqHz, double gainDb, {double q = 1.41}) =>
    AutoEqFilter(type: 'PK', freqHz: freqHz, q: q, gainDb: gainDb);

AutoEqProfile _profile(List<AutoEqFilter> filters, {double preampDb = 0}) =>
    AutoEqProfile(preampDb: preampDb, filters: filters);

void main() {
  group('parseAutoEq', () {
    test('parses a realistic EqualizerAPO snippet', () {
      const text = '''
# AutoEQ profile (comment line)

Preamp: -6.5 dB

# Bass shelf-ish bell, canonical token order
Filter 1: ON PK Fc 105 Hz Gain 4.5 dB Q 1.41
# Token order deliberately shuffled: Q, then Gain, then Fc
Filter 2: ON PK Q 0.80 Gain -2.5 dB Fc 3000 Hz
Filter 3: OFF PK Fc 250 Hz Gain 9 dB Q 1.0
Filter 4: ON PK Gain 3.0 dB Fc 8000 Hz Q 2.0
Filter 5: ON HP Fc 40 Hz Q 0.71

# Trailing comment
''';
      final profile = parseAutoEq(text);

      expect(profile.preampDb, closeTo(-6.5, 0.001));
      // Filter 3 is OFF and must be skipped; comment/blank lines ignored.
      expect(profile.filters, hasLength(4));
      expect(profile.filters.map((f) => f.freqHz).toList(), [
        closeTo(105, 0.001),
        closeTo(3000, 0.001),
        closeTo(8000, 0.001),
        closeTo(40, 0.001),
      ]);

      final first = profile.filters[0];
      expect(first.type, 'PK');
      expect(first.gainDb, closeTo(4.5, 0.001));
      expect(first.q, closeTo(1.41, 0.001));

      final shuffled = profile.filters[1];
      expect(shuffled.type, 'PK');
      expect(shuffled.gainDb, closeTo(-2.5, 0.001));
      expect(shuffled.q, closeTo(0.80, 0.001));

      final gainFirst = profile.filters[2];
      expect(gainFirst.type, 'PK');
      expect(gainFirst.gainDb, closeTo(3.0, 0.001));
      expect(gainFirst.q, closeTo(2.0, 0.001));

      // HP filters carry no Gain token: gain defaults to 0.
      final hp = profile.filters[3];
      expect(hp.type, 'HP');
      expect(hp.gainDb, closeTo(0.0, 0.001));
      expect(hp.q, closeTo(0.71, 0.001));
    });

    test('parses a negative preamp value', () {
      final profile = parseAutoEq(
        'Preamp: -7.25 dB\n'
        'Filter 1: ON PK Fc 1000 Hz Gain 6 dB Q 1.41',
      );
      expect(profile.preampDb, closeTo(-7.25, 0.001));
      expect(profile.filters, hasLength(1));
    });

    test('missing preamp defaults to 0', () {
      final profile = parseAutoEq(
        'Filter 1: ON PK Fc 1000 Hz Gain 6 dB Q 1.41',
      );
      expect(profile.preampDb, closeTo(0.0, 0.001));
      expect(profile.filters, hasLength(1));
    });

    test('garbage and empty text yield empty filters without throwing', () {
      expect(() => parseAutoEq(''), returnsNormally);
      expect(() => parseAutoEq('not an apo profile\n???\n'), returnsNormally);

      final empty = parseAutoEq('');
      expect(empty.filters, isEmpty);
      expect(empty.preampDb, closeTo(0.0, 0.001));

      final garbage = parseAutoEq(
        'hello world\n'
        'this is not a filter\n'
        'Filter 1: ON PK\n'
        'Filter :\n'
        'Preamp: not-a-number dB\n',
      );
      expect(garbage.filters, isEmpty);
      expect(garbage.preampDb, closeTo(0.0, 0.001));
    });

    test('parses LS and HS shelf filters with gain', () {
      final profile = parseAutoEq(
        'Filter 1: ON LS Fc 250 Hz Gain 3.0 dB Q 0.71\n'
        'Filter 2: ON HS Fc 8000 Hz Gain -4.5 dB Q 0.90',
      );

      expect(profile.filters, hasLength(2));

      final ls = profile.filters[0];
      expect(ls.type, 'LS');
      expect(ls.freqHz, closeTo(250, 0.001));
      expect(ls.gainDb, closeTo(3.0, 0.001));
      expect(ls.q, closeTo(0.71, 0.001));

      final hs = profile.filters[1];
      expect(hs.type, 'HS');
      expect(hs.freqHz, closeTo(8000, 0.001));
      expect(hs.gainDb, closeTo(-4.5, 0.001));
      expect(hs.q, closeTo(0.90, 0.001));
    });
  });

  group('autoEqGainAt', () {
    test('single PK peaks at its center and decays a decade away', () {
      // RBJ reference (Fs = 48 kHz): exactly +6 dB at 1000 Hz,
      // about +0.03 dB at 100 Hz and +0.02 dB at 10 kHz.
      final profile = _profile([_pk(1000, 6, q: 1.41)]);

      expect(autoEqGainAt(profile, 1000), closeTo(6.0, 0.5));
      expect(autoEqGainAt(profile, 100), closeTo(0.0, 0.6));
      expect(autoEqGainAt(profile, 10000), closeTo(0.0, 0.6));
    });

    test('negative PK reaches its negative gain at center', () {
      final profile = _profile([_pk(3000, -4, q: 1.41)]);

      expect(autoEqGainAt(profile, 3000), closeTo(-4.0, 0.5));
    });

    test('two same-sign PKs sum at their overlap region', () {
      final low = _pk(500, 6, q: 1.41);
      final high = _pk(2000, 4, q: 1.41);
      final combined = _profile([low, high]);
      // Geometric midpoint of 500 Hz and 2000 Hz.
      const mid = 1000.0;

      final lowAtMid = autoEqGainAt(_profile([low]), mid);
      final highAtMid = autoEqGainAt(_profile([high]), mid);
      final bothAtMid = autoEqGainAt(combined, mid);

      // RBJ reference: ~+1.14 dB and ~+0.74 dB individually,
      // ~+1.87 dB summed at 1000 Hz.
      expect(bothAtMid, closeTo(lowAtMid + highAtMid, 0.5));
      expect(bothAtMid, closeTo(1.87, 0.6));
      expect(bothAtMid, greaterThan(lowAtMid));
      expect(bothAtMid, greaterThan(highAtMid));
      expect(bothAtMid, lessThan(6.0 + 4.0));
    });

    test(
      'opposite-sign PKs at midpoint lie between their individual gains',
      () {
        final positive = _pk(500, 6, q: 1.41);
        final negative = _pk(2000, -6, q: 1.41);
        const mid = 1000.0;

        final positiveAtMid = autoEqGainAt(_profile([positive]), mid);
        final negativeAtMid = autoEqGainAt(_profile([negative]), mid);
        final bothAtMid = autoEqGainAt(_profile([positive, negative]), mid);

        // RBJ reference: ~+1.14 dB and ~-1.13 dB individually,
        // so the summed response at 1000 Hz is between them (~0 dB).
        expect(bothAtMid, greaterThan(negativeAtMid));
        expect(bothAtMid, lessThan(positiveAtMid));
        expect(bothAtMid, closeTo(0.0, 0.6));
      },
    );

    test('empty profile is 0 dB everywhere', () {
      final profile = _profile(const []);
      for (final freq in [20.0, 100.0, 1000.0, 10000.0, 20000.0]) {
        expect(autoEqGainAt(profile, freq), closeTo(0.0, 0.001));
      }
    });
  });

  group('fitAutoEqToBands', () {
    const bands = [60.0, 230.0, 910.0, 3600.0, 14000.0];

    test('samples the profile at each band, peaking on a matching band', () {
      // A single PK sitting exactly on the 910 Hz band center.
      final profile = _profile([_pk(910, 5, q: 1.41)]);
      final fitted = fitAutoEqToBands(profile, bands);

      expect(fitted, hasLength(bands.length));
      expect(fitted[2], closeTo(5.0, 0.5));
      // Bands away from the bell stay near 0 dB.
      expect(fitted[0], closeTo(0.0, 0.6));
      expect(fitted[1], closeTo(0.0, 0.6));
      expect(fitted[3], closeTo(0.0, 0.6));
      expect(fitted[4], closeTo(0.0, 0.6));
    });

    test('clamps extreme gains to the default -15/+15 dB bounds', () {
      final hot = fitAutoEqToBands(_profile([_pk(1000, 30)]), const [1000.0]);
      final cold = fitAutoEqToBands(_profile([_pk(1000, -30)]), const [1000.0]);

      expect(hot.single, closeTo(15.0, 0.001));
      expect(cold.single, closeTo(-15.0, 0.001));
    });

    test('clamps extreme gains to custom bounds', () {
      final hot = fitAutoEqToBands(
        _profile([_pk(1000, 30)]),
        const [1000.0],
        minDb: -6,
        maxDb: 9,
      );
      final cold = fitAutoEqToBands(
        _profile([_pk(1000, -30)]),
        const [1000.0],
        minDb: -6,
        maxDb: 9,
      );

      expect(hot.single, closeTo(9.0, 0.001));
      expect(cold.single, closeTo(-6.0, 0.001));
    });

    test('preamp does not affect fitted gains', () {
      const filtersText =
          'Filter 1: ON PK Fc 910 Hz Gain 5 dB Q 1.41\n'
          'Filter 2: ON PK Fc 3600 Hz Gain -3 dB Q 1.0';
      final withPreamp = parseAutoEq('Preamp: -12 dB\n$filtersText');
      final withoutPreamp = parseAutoEq(filtersText);

      expect(withPreamp.preampDb, closeTo(-12.0, 0.001));
      expect(withoutPreamp.preampDb, closeTo(0.0, 0.001));
      expect(
        fitAutoEqToBands(withPreamp, bands),
        equals(fitAutoEqToBands(withoutPreamp, bands)),
      );
    });
  });
}
