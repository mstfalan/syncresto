/// 21 Ara 2026 TOPLU BOL (Mustafa: "kaca boldurduyse 1. odeme secili gelsin, odesin sonra kalanlar direkt secili gelsin",
/// "garsonun isi kolaylassin"). Secili kalemler N'ye bolunur; her kalemin k. parcasi "k. odeme"dir.
/// Saf hesap: hangi odeme sirada ve hangi parca id'leri secilmeli.
class TopluBolme {
  /// [gruplar]: her bolunen kalem icin {seq -> parca id}. [odenmemisIdler]: listede gorunen, odenmemis kalem id'leri.
  /// Donen: (sira: k, ids) — en kucuk k ki o sirada odenmemis parca var; hic yoksa null.
  static ({int sira, Set<int> ids})? siradakiOdeme(List<Map<int, int>> gruplar, Set<int> odenmemisIdler) {
    if (gruplar.isEmpty) return null;
    final enBuyuk = gruplar.fold<int>(0, (a, g) => g.keys.fold<int>(a, (b, k) => k > b ? k : b));
    for (var k = 1; k <= enBuyuk; k++) {
      final ids = <int>{
        for (final g in gruplar)
          if (g[k] != null && odenmemisIdler.contains(g[k])) g[k]!,
      };
      if (ids.isNotEmpty) return (sira: k, ids: ids);
    }
    return null;
  }

  /// Sunucu yaniti groups: [{parent_id, parts:[{id, seq, amount}]}] -> [{seq -> id}]
  static List<Map<int, int>> yanittanGruplar(dynamic groups) {
    final sonuc = <Map<int, int>>[];
    if (groups is! List) return sonuc;
    for (final g in groups.whereType<Map>()) {
      final m = <int, int>{};
      final parts = g['parts'];
      if (parts is List) {
        for (final p in parts.whereType<Map>()) {
          final id = (p['id'] as num?)?.toInt();
          final seq = (p['seq'] as num?)?.toInt();
          if (id != null && seq != null) m[seq] = id;
        }
      }
      if (m.isNotEmpty) sonuc.add(m);
    }
    return sonuc;
  }
}
