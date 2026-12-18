import 'package:sint/sint.dart';
import 'package:vrlizate_commons/vrlizate_commons.dart';

/// Translation keys and display labels for `vrlizate` core diagnostics and
/// universal device capability tiers.
abstract final class VrCoreTranslationConstants {
  static const String tierUltraFlagshipLabel = 'vrTierUltraFlagship';
  static const String tierBalancedMidRangeLabel = 'vrTierBalancedMidRange';
  static const String tierAccessibleEntryLevelLabel =
      'vrTierAccessibleEntryLevel';
  static const String tierSinglePhoneStandaloneLabel =
      'vrTierSinglePhoneStandalone';
  static const String ecosystemTagline = 'vrEcosystemUniversalTagline';

  static const String debugFpsPrefix = 'FPS';
  static const String debugFramePrefix = 'Frame';
  static const String debugRenderedPrefix = 'Rendered';
  static const String debugCulledPrefix = 'Culled';
  static const String debugPosPrefix = 'Pos';

  static const Map<String, String> esTranslations = <String, String>{
    tierUltraFlagshipLabel: 'Ultra Flagship (90–120 FPS)',
    tierBalancedMidRangeLabel: 'Equilibrado Gama Media (60 FPS)',
    tierAccessibleEntryLevelLabel: 'Accesible Gama de Entrada',
    tierSinglePhoneStandaloneLabel: 'Modo 1 Teléfono Portátil',
    ecosystemTagline: 'VR abierta para cualquier smartphone con Flutter',
  };

  static const Map<String, String> enTranslations = <String, String>{
    tierUltraFlagshipLabel: 'Ultra Flagship (90–120 FPS)',
    tierBalancedMidRangeLabel: 'Balanced Mid-Range (60 FPS)',
    tierAccessibleEntryLevelLabel: 'Accessible Entry-Level',
    tierSinglePhoneStandaloneLabel: 'Single-Phone Handheld Mode',
    ecosystemTagline: 'Open VR for any smartphone powered by Flutter',
  };

  /// Registers `vrlizate` ES/EN strings into SINT's [VrTranslationRegistry].
  static void registerTranslations() {
    VrTranslationRegistry.registerModule(
      moduleId: 'vrlizate',
      es: esTranslations,
      en: enTranslations,
    );
  }

  /// Resolves a core key through SINT's reactive `.tr` lookup.
  static String localized(String key) {
    registerTranslations();
    return key.tr;
  }
}
