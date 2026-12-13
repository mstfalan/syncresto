// 13 Ara 2026 (Mustafa) — KISISEL DIZILIM: satis ekraninda "Duzenle" ile kategorilerin, kategori
// icindeki urunlerin ve sagdaki islem dugmelerinin sirasi BU BILGISAYARA OZEL degistirilir.
// - Yalniz bu cihazda saklanir (SharedPreferences); panele/sunucuya HICBIR SEY gitmez, garsona bagli degil.
// - Yalniz GORUNUM sirasi: hangi dugmenin gorunecegi/aktif olacagi (yetki, kosul) DEGISMEZ.
// - Kayitta olmayan (yeni eklenen) oge listenin SONUNA, kendi varsayilan sirasiyla duser; kayitta
//   olup artik olmayan (silinmis) oge sessizce yok sayilir -> dizilim hicbir zaman bozulmaz.
// Saf fonksiyonlar (uygula/tasi) test edilir: test/kisisel_dizilim_test.dart
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class KisiselDizilim {
  KisiselDizilim._();

  static const String _anahtar = 'kisisel_dizilim_v1';

  // Bolum adlari (kayit icindeki alt anahtarlar)
  static const String kategoriler = 'kategoriler';
  static const String gruplar = 'gruplar'; // sagdaki islem panelinde GRUPLARIN sirasi (urun/adisyon/odeme/iptal)
  static String urunler(int kategoriId) => 'urunler_$kategoriId';
  static String dugmeler(String grup) => 'dugmeler_$grup';

  /// [ogeler]'i [sira]ya gore dizer. Sirada olmayanlar varsayilan sirayla SONA eklenir.
  /// Ayni anahtar iki kez gelirse ilk gorunen kullanilir (yinelenen oge kaybolmaz, cogaltilmaz).
  static List<T> uygula<T>(List<T> ogeler, List<String>? sira, String Function(T) anahtar) {
    if (sira == null || sira.isEmpty || ogeler.length < 2) return List<T>.of(ogeler);
    final konum = <String, int>{};
    for (var i = 0; i < sira.length; i++) {
      konum.putIfAbsent(sira[i], () => i);
    }
    final bilinen = <MapEntry<int, int>>[]; // (sira konumu, orijinal indeks)
    final yeni = <int>[];
    for (var i = 0; i < ogeler.length; i++) {
      final k = konum[anahtar(ogeler[i])];
      if (k == null) {
        yeni.add(i);
      } else {
        bilinen.add(MapEntry(k, i));
      }
    }
    // Kararli siralama: ayni konum (yinelenen anahtar) orijinal sirayi korur.
    bilinen.sort((a, b) => a.key != b.key ? a.key.compareTo(b.key) : a.value.compareTo(b.value));
    return [
      for (final e in bilinen) ogeler[e.value],
      for (final i in yeni) ogeler[i],
    ];
  }

  /// [suruklenen] ogeyi [hedef]in yerine tasir (hedef ve sonrasi bir kayar). Biri yoksa liste aynen doner.
  static List<String> tasi(List<String> sira, String suruklenen, String hedef) {
    if (suruklenen == hedef) return List<String>.of(sira);
    final from = sira.indexOf(suruklenen);
    final to = sira.indexOf(hedef);
    if (from < 0 || to < 0) return List<String>.of(sira);
    final yeni = List<String>.of(sira)..removeAt(from);
    yeni.insert(to, suruklenen);
    return yeni;
  }

  /// Surukle-birak sonucu KAYDEDILECEK sirayi uretir. [kayitli]: daha once saklanan sira (o an GORUNMEYEN
  /// ogeleri de icerebilir: cevrimdisinda gizlenen Ikram/Zayi, yetkisi olmayan garsonun gormedigi dugme,
  /// yuklenemeyen odeme yontemi, pasif urun). [gorunen]: ekranda o an gorunen sira.
  /// Gorunmeyen ogelerin kayitli konumu SILINMEZ: taban = kayitli + (kayitta olmayan gorunenler, sonda);
  /// tasima bu taban uzerinde yapilir. Suruklenen, gorunen ogeler arasinda hedefin hemen yanina gelir.
  static List<String> birlestirTasi(List<String>? kayitli, List<String> gorunen, String suruklenen, String hedef) {
    final taban = <String>[];
    final gorulen = <String>{};
    for (final k in [...?kayitli, ...gorunen]) {
      if (gorulen.add(k)) taban.add(k);
    }
    return tasi(taban, suruklenen, hedef);
  }

  // ---------------- islem dugmeleri: gruplar ARASI yerlesim ----------------
  // Ayri bir "dugme -> grup" kaydi YOK: bir dugmenin grubu, hangi grubun sira listesinde
  // ('dugmeler_<grup>') yazili olduguna bakilarak bulunur. Hicbir listede yoksa VARSAYILAN grubunda,
  // sonda durur. Gorunmeyen (yetkisiz / cevrimdisinda gizli / yuklenemeyen) dugme listede kaldigi icin
  // yerlesimi de sirasi da korunur.

  /// Gorunen dugmeleri gruplara dagitir. [gruplar]: bilinen grup anahtarlari (varsayilan sirayla).
  /// [varsayilan]: grup -> o grubun GORUNEN dugme anahtarlari (kod sirasiyla).
  /// Donus: her grup icin (bos olabilir) ekranda gosterilecek sirali anahtar listesi.
  static Map<String, List<String>> yerlestir({
    required List<String> gruplar,
    required Map<String, List<String>> varsayilan,
    required Map<String, List<String>> dizilim,
  }) {
    final yer = <String, String>{}; // dugme -> kayitli grubu (ilk gorulen kazanir)
    for (final g in gruplar) {
      for (final d in dizilim[dugmeler(g)] ?? const <String>[]) {
        yer.putIfAbsent(d, () => g);
      }
    }
    final ham = <String, List<String>>{for (final g in gruplar) g: <String>[]};
    for (final g in gruplar) {
      for (final d in varsayilan[g] ?? const <String>[]) {
        (ham[yer[d] ?? g] ?? ham[g]!).add(d);
      }
    }
    return {
      for (final g in gruplar) g: uygula<String>(ham[g]!, dizilim[dugmeler(g)], (x) => x),
    };
  }

  /// [suruklenen] dugmeyi [hedefGrup]a tasir ve YENI dizilimi doner (girdi degismez).
  /// [hedefDugme] verilirse onun yanina (ayni grupta: tasi kurali; baska gruptan geliyorsa ONUNE),
  /// verilmezse grubun SONUNA konur. [hedefGorunen]: hedef grupta o an gorunen sira.
  /// Dugme diger tum grup listelerinden cikarilir (tek yerde durur); o listelerdeki gizli ogeler kalir.
  static Map<String, List<String>> dugmeTasi(
    Map<String, List<String>> dizilim, {
    required List<String> gruplar,
    required String suruklenen,
    required String hedefGrup,
    String? hedefDugme,
    required List<String> hedefGorunen,
  }) {
    if (!gruplar.contains(hedefGrup) || suruklenen == hedefDugme) return dizilim;
    final yeni = <String, List<String>>{for (final e in dizilim.entries) e.key: List<String>.of(e.value)};
    final ayniGrup = hedefGorunen.contains(suruklenen);
    final bolum = dugmeler(hedefGrup);
    if (ayniGrup && hedefDugme != null) {
      yeni[bolum] = birlestirTasi(yeni[bolum], hedefGorunen, suruklenen, hedefDugme);
    } else {
      final taban = <String>[];
      final gorulen = <String>{suruklenen};
      for (final x in [...?yeni[bolum], ...hedefGorunen]) {
        if (gorulen.add(x)) taban.add(x);
      }
      final i = hedefDugme == null ? -1 : taban.indexOf(hedefDugme);
      if (i < 0) {
        taban.add(suruklenen);
      } else {
        taban.insert(i, suruklenen);
      }
      yeni[bolum] = taban;
    }
    for (final g in gruplar) {
      if (g == hedefGrup) continue;
      yeni[dugmeler(g)]?.remove(suruklenen);
    }
    return yeni;
  }

  // ---------------- saklama (yalniz bu cihaz) ----------------

  static Map<String, List<String>> coz(String? ham) {
    final sonuc = <String, List<String>>{};
    if (ham == null || ham.isEmpty) return sonuc;
    try {
      final j = jsonDecode(ham);
      if (j is! Map) return sonuc;
      j.forEach((k, v) {
        if (v is List) sonuc[k.toString()] = v.map((x) => x.toString()).toList();
      });
    } catch (_) {
      // Bozuk kayit: varsayilan dizilim (hata ekrani bozmaz)
    }
    return sonuc;
  }

  static Future<Map<String, List<String>>> yukle() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // 13 Ara 2026 denetim: prefs.reload() KALDIRILDI. reload() bellekteki TUM ayarlari diskten yeniden
      // yukler; dosya o an bos/kilitli ise (11 Ara 0 bayt ayar dosyasi olayi) API anahtari dahil her sey
      // bellekte silinir. Ayni PC'de iki kopya nadir: son yazan kazanir, kabul.
      return coz(prefs.getString(_anahtar));
    } catch (_) {
      return <String, List<String>>{};
    }
  }

  static Future<void> kaydet(Map<String, List<String>> dizilim) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_anahtar, jsonEncode(dizilim));
    } catch (_) {}
  }

  static Future<void> sifirla() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_anahtar);
    } catch (_) {}
  }
}
