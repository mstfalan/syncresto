// 25 Ara 2026 — Varyant penceresindeki kutucugun fiyat bolumu. Yalniz GORUNTU: adisyona yazilan fiyati etkilemez.
// Urun o an flash/indirimli saat fiyatindaysa eski fiyat ustu cizili olarak usttedir.
import 'package:flutter/material.dart';

class VaryantFiyati extends StatelessWidget {
  const VaryantFiyati({super.key, required this.fiyat, this.eski, required this.renk, required this.yazi, required this.kucukYazi});
  final double fiyat;
  final double? eski;
  final Color renk;
  final double yazi, kucukYazi;

  /// Tam sayi ise kurussuz, degilse iki hane: 384 -> "384", 129.5 -> "129.50" (129.5 "130" gorunmesin).
  static String metin(double d) {
    final k = (d * 100).round();
    return k % 100 == 0 ? (k ~/ 100).toString() : (k / 100).toStringAsFixed(2);
  }

  /// Kutucukta ustu cizili gosterilecek kampanyasiz fiyat; urun o an kampanya fiyatinda degilse null. [fark] = varyant farki
  /// (kampanya varyanti da indiriyorsa asil fark `asil_fark`tadir).
  static double? eskiFiyat(Map urun, {Map? varyant, double fark = 0}) {
    if (urun['flash_aktif'] != true) return null;
    double? d(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
    final asil = d(urun['flash_original_price']), yeni = d(urun['restaurant_price']);
    if (asil == null || yeni == null || asil - yeni < 0.01) return null;
    return asil + (d(varyant?['asil_fark']) ?? fark);
  }

  @override
  Widget build(BuildContext context) {
    final yeni = Text('₺${metin(fiyat)}', maxLines: 1, style: TextStyle(fontSize: yazi, fontWeight: FontWeight.bold, height: 1.1));
    if (eski == null) return yeni;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
      Text('₺${metin(eski!)}', maxLines: 1,
          style: TextStyle(fontSize: kucukYazi, fontWeight: FontWeight.w500, height: 1.1, color: renk, decoration: TextDecoration.lineThrough, decorationColor: renk)),
      yeni,
    ]);
  }
}
