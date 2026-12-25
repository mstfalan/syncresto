import 'dart:convert';

/// 25 Ara 2026 — BİR ÜRÜNE BİRDEN FAZLA YAZICI (çevrimdışı mutfak fişi). Kurallar sunucudaki _ekYazici.js ile AYNI:
/// birinci yazıcı (printer_id) boşsa ekler sayılmaz; ek yazıcının önbellekte kaydı ve IP'si olmalı;
/// aynı yazıcı ya da aynı ip:port'a aynı kalem iki kez gitmez. Hiçbir işlev hata fırlatmaz.
class EkYazici {
  /// Sunucudan gelen dizi, SQLite'taki JSON metin veya null -> tam sayı listesi.
  static List<int> idler(dynamic v) {
    try {
      dynamic d = v;
      if (d is String) d = d.trim().isEmpty ? const [] : jsonDecode(d);
      if (d is! List) return const [];
      return d.map((e) => e is int ? e : int.tryParse(e.toString())).whereType<int>().where((e) => e > 0).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Önbelleğe yazılacak değer: ek yoksa NULL.
  static String? metin(dynamic v) {
    final l = idler(v);
    return l.isEmpty ? null : jsonEncode(l);
  }

  static String _adres(Map<String, dynamic> y) {
    final port = int.tryParse((y['port'] ?? '').toString());
    return '${(y['ip_address'] ?? '').toString().trim()}:${port == null || port == 0 ? 9100 : port}';
  }

  /// Birinci yazıcı dışındaki hedefler (yazıcı satırları). [birinci] önbellekte yoksa yalnız id ile elenir.
  static List<Map<String, dynamic>> hedefler({
    required int birinciId,
    required Map<String, dynamic>? birinci,
    required List<int> ekler,
    required Map<int, Map<String, dynamic>> yazicilar,
  }) {
    if (ekler.isEmpty) return const [];
    final idler = <int>{birinciId};
    final adresler = <String>{
      if (birinci != null && (birinci['ip_address'] ?? '').toString().trim().isNotEmpty) _adres(birinci),
    };
    final sonuc = <Map<String, dynamic>>[];
    for (final id in ekler) {
      final y = yazicilar[id];
      if (y == null || (y['ip_address'] ?? '').toString().trim().isEmpty) continue;
      if (idler.contains(id) || adresler.contains(_adres(y))) continue;
      idler.add(id);
      adresler.add(_adres(y));
      sonuc.add(y);
    }
    return sonuc;
  }
}
