// POS 1.7.13 — ZAYI KURALLARI (saf Dart; testler dogrudan bunu kullanir).
//
// ZAYI = adisyondaki kalemi "zayi" isaretleme (dustu / yandi / yanlis yapildi). Musteri ODEMEZ.
// Ikramla AYNI para yolu: zayi kaleminde is_ikram = true KALIR, yalniz tur ayrilir (ikram_type = 'zayi').
// Bu yuzden IkramRules.kalemIkramMi zayi icin de true doner ve para kilitleri (parcali odeme, bolme,
// kapanis, toplam) turu bilmeden dogru calisir. IkramRules.ikramToplami = "toplam dusum" (ikram + zayi).
// FIS: zayi kalemi musteri adisyon / kapanis fisinde BASILMAZ -> fise giden kopyadan cikarilir (fisIcinSuz);
// fis ureten koda dokunulmaz. Mutfak fisi degismez.
import 'ikram_rules.dart';

class ZayiKurallari {
  ZayiKurallari._();

  /// KATI yetki: yalniz permissions Map'inde `zayi: true` (ikram yetkisi zayi yaptirmaz).
  static bool yetkiVarMi(dynamic rawPermissions) {
    if (rawPermissions is! Map) return false;
    return rawPermissions['zayi'] == true;
  }

  static bool kalemZayiMi(dynamic item) =>
      item is Map && IkramRules.kalemIkramMi(item) && (item['ikram_type'] ?? '').toString() == 'zayi';

  /// Tur bos / 'ikram' = ikram (29 Kas 2026 oncesi tum kayitlar).
  static bool kalemGercekIkramMi(dynamic item) => IkramRules.kalemIkramMi(item) && !kalemZayiMi(item);

  static double _sayi(dynamic v, [double varsayilan = 0]) {
    if (v == null) return varsayilan;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? varsayilan;
  }

  /// Iptal olmayan zayi kalemlerinin toplami (unit_price x quantity).
  static double zayiToplami(List<dynamic> items) {
    double t = 0;
    for (final i in items) {
      if (i is! Map) continue;
      if ((i['status'] ?? '').toString() == 'cancelled') continue;
      if (!kalemZayiMi(i)) continue;
      t += _sayi(i['unit_price']) * _sayi(i['quantity'], 1);
    }
    return t;
  }

  /// Zayi sebebi HER ZAMAN zorunlu.
  static bool onaylanabilirMi(String girilen) => girilen.trim().isNotEmpty;

  // ---- sunucu paritesi (tickets.js _yuzdeIndirimTutari / _kapanisTutari ile AYNI islem sirasi) ----
  static double yuzdeIndirimTutari(double subtotalBrut, double dusumToplami, double oran) {
    final taban = (subtotalBrut - dusumToplami) < 0 ? 0.0 : (subtotalBrut - dusumToplami);
    return (taban * oran / 100 * 100).round() / 100;
  }

  static double kapanisTutari(double total, double combo, double dusumToplami) {
    final t = total - combo - dusumToplami;
    return t < 0 ? 0.0 : t;
  }

  /// FISE gidecek adisyon kopyasi: zayi kalemleri YOK, toplamlar zayisiz.
  /// Zayi yoksa AYNI nesneyi dondurur (fis ureticisine giden girdi degismez).
  static Map<String, dynamic> fisIcinSuz(Map<String, dynamic> ticket) {
    final items = ticket['items'];
    if (items is! List) return ticket;
    if (!items.any(kalemZayiMi)) return ticket;
    final zayi = zayiToplami(items);
    final kopya = Map<String, dynamic>.from(ticket);
    kopya['items'] = items.where((i) => !kalemZayiMi(i)).toList();
    if (ticket['ikram_total'] != null) {
      // cevrimici bicim: subtotal BRUT, ikram_total = ikram + zayi
      final ik = _sayi(ticket['ikram_total']);
      kopya['subtotal'] = _sayi(ticket['subtotal']) - zayi;
      kopya['ikram_total'] = (ik - zayi) < 0.005 ? 0.0 : (ik - zayi);
      if (ticket['zayi_total'] != null) kopya['zayi_total'] = 0.0;
    }
    // cevrimdisi bicim (yerel adisyon): subtotal ZATEN dusumsuz, ikram_total yok -> yalniz kalem cikar
    return kopya;
  }
}
