import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:piggybank/theme/atena-palette.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      PreferencesKeys.colorizeAmounts: true,
      PreferencesKeys.defaultCurrency: 'EUR',
      PreferencesKeys.currencyConversionRates: '{"USD_EUR": 0.9}',
    });
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
  });

  /// Pumps [widget] and returns the color of every Text in the tree, in
  /// paint order (so [0] is the primary/converted line, [1] the secondary/
  /// original line, for the two-line currency conversion layout).
  Future<List<Color?>> _pumpAndGetTextColors(
      WidgetTester tester, Widget widget) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Align(alignment: Alignment.topRight, child: widget)),
    ));
    return tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.style?.color)
        .toList();
  }

  group('buildAmountWithCurrencyWidget - transfer color neutrality', () {
    testWidgets(
      'neutralColor: true keeps the secondary currency line uncolored '
      '(regression: it used to color itself by sign regardless of the '
      'transfer context the primary line already respects)',
      (tester) async {
        final widget = buildAmountWithCurrencyWidget(
          -100.0,
          'USD',
          mainStyle: const TextStyle(fontSize: 18, color: null),
          brightness: Brightness.dark,
          neutralColor: true,
        );

        final colors = await _pumpAndGetTextColors(tester, widget);
        expect(colors.length, 2,
            reason: 'USD -> EUR conversion should render two lines');
        // Neither line should be colored red/green; the secondary line
        // falls back to the same muted color used when colorization is
        // disabled entirely, not a sign-based red.
        expect(colors[1], isNot(equals(AtenaPalette.redDark)));
        expect(colors[1], isNot(equals(AtenaPalette.greenDark)));
      },
    );

    testWidgets(
      'neutralColor: false (default) still colors the secondary line by '
      'sign, for non-transfer records',
      (tester) async {
        final widget = buildAmountWithCurrencyWidget(
          -100.0,
          'USD',
          mainStyle: const TextStyle(fontSize: 18),
          brightness: Brightness.dark,
        );

        final colors = await _pumpAndGetTextColors(tester, widget);
        expect(colors.length, 2);
        expect(colors[1], equals(AtenaPalette.redDark),
            reason: 'a negative, non-transfer amount should color red');
      },
    );

    testWidgets(
      'neutralColor: true also applies to positive (income-shaped) transfer amounts',
      (tester) async {
        final widget = buildAmountWithCurrencyWidget(
          100.0,
          'USD',
          mainStyle: const TextStyle(fontSize: 18),
          brightness: Brightness.dark,
          neutralColor: true,
        );

        final colors = await _pumpAndGetTextColors(tester, widget);
        expect(colors[1], isNot(equals(AtenaPalette.greenDark)));
      },
    );

    testWidgets(
      'a single-side transfer view (neutralColor: false) colors both the '
      'converted and original-currency lines consistently, matching sign',
      (tester) async {
        // Simulates records-per-day-card.dart's call: the caller already
        // resolved the color (e.g. red, only the source wallet is in view)
        // and baked it into mainStyle; the secondary line must match it,
        // not compute an independent (possibly different) color.
        final widget = buildAmountWithCurrencyWidget(
          -100.0,
          'USD',
          mainStyle: TextStyle(fontSize: 18, color: AtenaPalette.redDark),
          brightness: Brightness.dark,
          neutralColor: false,
        );

        final colors = await _pumpAndGetTextColors(tester, widget);
        expect(colors, [AtenaPalette.redDark, AtenaPalette.redDark]);
      },
    );

    testWidgets(
      'a single-side transfer view for the destination wallet colors both '
      'lines green',
      (tester) async {
        final widget = buildAmountWithCurrencyWidget(
          100.0,
          'USD',
          mainStyle: TextStyle(fontSize: 18, color: AtenaPalette.greenDark),
          brightness: Brightness.dark,
          neutralColor: false,
        );

        final colors = await _pumpAndGetTextColors(tester, widget);
        expect(colors, [AtenaPalette.greenDark, AtenaPalette.greenDark]);
      },
    );
  });
}
