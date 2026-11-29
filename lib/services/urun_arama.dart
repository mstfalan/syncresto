// POS 1.7.13 — URUN ARAMA (saf Dart). "Yalniz urun adinda ara" ayari + Turkce harf duyarsizligi.
// Dart'ta 'I'.toLowerCase() == 'i' ve 'İ'.toLowerCase() == 'i̇' (birlesik nokta) oldugu icin
// "ISLAK" adli urun "ıslak" yazinca bulunmuyordu; dort i-harfi tek harfe indirilir.
class UrunArama {
  static String katla(String? s) {
    if (s == null || s.isEmpty) return '';
    return s
        .replaceAll('İ', 'i')
        .replaceAll('I', 'i')
        .replaceAll('ı', 'i')
        .toLowerCase()
        .replaceAll('̇', '');
  }

  /// [yalnizAd] true: yalniz `name`; false: `name` + `description` (1.7.12 ve oncesi kapsam).
  static bool eslesir(Map urun, String sorgu, {required bool yalnizAd}) {
    final q = katla(sorgu.trim());
    if (q.isEmpty) return true;
    if (katla(urun['name']?.toString()).contains(q)) return true;
    if (yalnizAd) return false;
    return katla(urun['description']?.toString()).contains(q);
  }
}
