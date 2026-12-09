import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/style.dart';
import 'package:piggybank/theme/atena-palette.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _contrast(Color foreground, Color background) {
  final a = foreground.computeLuminance();
  final b = background.computeLuminance();
  final lighter = a > b ? a : b;
  final darker = a > b ? b : a;
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Atena scheme', () {
    test('dark is amber on the ink base', () {
      final scheme = AtenaPalette.colorScheme(Brightness.dark);

      expect(scheme.brightness, Brightness.dark);
      expect(scheme.primary, AtenaPalette.amber);
      expect(scheme.onPrimary, AtenaPalette.onAmber);
      expect(scheme.surface, AtenaPalette.darkBackground);
      expect(scheme.surfaceContainer, AtenaPalette.darkSurface);
      expect(scheme.surfaceContainerHighest, AtenaPalette.darkSurfaceHigh);
      expect(scheme.onSurface, AtenaPalette.darkText);
      expect(scheme.onSurfaceVariant, AtenaPalette.darkTextSoft);
      expect(scheme.error, AtenaPalette.redDark);
    });

    test('light is the deep amber on the paper base', () {
      final scheme = AtenaPalette.colorScheme(Brightness.light);

      expect(scheme.brightness, Brightness.light);
      expect(scheme.primary, AtenaPalette.amberDeep);
      expect(scheme.onPrimary, Colors.white);
      expect(scheme.surface, AtenaPalette.lightBackground);
      expect(scheme.surfaceContainer, AtenaPalette.lightSurface);
      expect(scheme.surfaceContainerHighest, AtenaPalette.lightSurfaceHigh);
      expect(scheme.onSurface, AtenaPalette.lightText);
      expect(scheme.onSurfaceVariant, AtenaPalette.lightTextSoft);
      expect(scheme.error, AtenaPalette.redLight);
    });

    test('every text pair keeps at least AA contrast', () {
      for (final scheme in [
        AtenaPalette.darkScheme,
        AtenaPalette.lightScheme,
      ]) {
        final pairs = <String, List<Color>>{
          'onSurface/surface': [scheme.onSurface, scheme.surface],
          'onSurfaceVariant/surface': [scheme.onSurfaceVariant, scheme.surface],
          'onPrimary/primary': [scheme.onPrimary, scheme.primary],
          'onPrimaryContainer/primaryContainer': [
            scheme.onPrimaryContainer,
            scheme.primaryContainer,
          ],
          'onSecondaryContainer/secondaryContainer': [
            scheme.onSecondaryContainer,
            scheme.secondaryContainer,
          ],
          'onError/error': [scheme.onError, scheme.error],
        };

        pairs.forEach((name, colors) {
          expect(
            _contrast(colors[0], colors[1]),
            greaterThanOrEqualTo(4.5),
            reason: '$name must stay readable in ${scheme.brightness}',
          );
        });
      }
    });

    test('the default theme uses the Atena scheme', () {
      expect(
        MaterialThemeInstance.getDefaultColorScheme(Brightness.dark),
        AtenaPalette.darkScheme,
      );
      expect(
        MaterialThemeInstance.getDefaultColorScheme(Brightness.light),
        AtenaPalette.lightScheme,
      );
      expect(MaterialThemeInstance.defaultSeedColor, AtenaPalette.amber);
    });

    test('the default theme fills the primary action with amber', () async {
      SharedPreferences.setMockInitialValues({});
      ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();

      final theme = await MaterialThemeInstance.getMaterialThemeData(
        Brightness.dark,
      );

      expect(theme.useMaterial3, isTrue);
      expect(
        theme.floatingActionButtonTheme.backgroundColor,
        AtenaPalette.amber,
      );
      expect(
        theme.floatingActionButtonTheme.foregroundColor,
        AtenaPalette.onAmber,
      );
      expect(
        theme.navigationBarTheme.indicatorColor,
        AtenaPalette.darkScheme.primaryContainer,
      );
    });
  });
}
