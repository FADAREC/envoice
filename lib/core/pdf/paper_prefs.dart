import 'package:shared_preferences/shared_preferences.dart';

const _kPrintWidthMm = 'envoice_print_width_mm';

/// Thermal roll width for Print. Share/PDF preview stays A4.
class PaperPrefs {
  /// Default print width: 80mm thermal.
  static const int defaultPrintWidthMm = 80;

  static Future<int> printWidthMm() async {
    final prefs = await SharedPreferences.getInstance();
    final v = prefs.getInt(_kPrintWidthMm);
    if (v == 58 || v == 80) return v!;
    return defaultPrintWidthMm;
  }

  static Future<void> setPrintWidthMm(int mm) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kPrintWidthMm, mm == 58 ? 58 : 80);
  }
}
