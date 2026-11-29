// POS 1.7.13 — AYAR KAYNAGI: "panel varsayilani / bu kasaya ozel" modeli.
//
// KURAL: gecerli deger HER ZAMAN bugunku SharedPreferences anahtarinda durur (okuyan hicbir kod degismez —
// fis kodu dahil). Panel varsayilani o anahtara YAZILARAK uygulanir; hangi ayarin "bu kasaya ozel" oldugu
// ayri bir listede tutulur. Panel kilidi yok: kasa her ayari degistirebilir, degistirince o ayar kasaya ozel olur.
//
// GUNCELLEMEYLE HICBIR KASANIN FISI KENDILIGINDEN DEGISMEZ: 1.7.13'e guncellenen (mevcut) kasada 5 fis ayari
// "kasaya ozel" sayilir (dondurulur); yalniz kasada "Panel varsayilanina don"e basilirsa paneli izler.
// Kasanin daha once dokundugu satis ayarlari da kasaya ozel sayilir. Yeni kurulan kasa paneli izler.
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'local_db_service.dart';
import 'storage_service.dart';
import 'sync_service.dart';

class AyarAlani {
  final String ad; // panel pos_defaults alan adi
  final String anahtar; // SharedPreferences anahtari
  final bool sabit; // kodda sabit varsayilan (anahtar yokken)
  final bool fis; // fis ayari (mevcut kasada dondurulur)
  const AyarAlani(this.ad, this.anahtar, this.sabit, {this.fis = false});
}

class AyarKaynagi extends ChangeNotifier {
  AyarKaynagi._();
  static final AyarKaynagi instance = AyarKaynagi._();

  static const String ozelListeAnahtari = 'ayar_kasaya_ozel';
  static const String gocAnahtari = 'ayar_goc_v1';

  /// Panel api/pos-settings.js ALANLAR tablosu ile BIREBIR (ad + varsayilan).
  static const List<AyarAlani> alanlar = [
    AyarAlani('barcode_field', StorageService.barkodAlaniKey, true),
    AyarAlani('search_name_only', StorageService.yalnizAdAraKey, true),
    AyarAlani('show_images', 'show_product_images', true),
    AyarAlani('variant_on_tap', StorageService.variantOnTapKey, false),
    AyarAlani('quick_sale_button', StorageService.quickSaleEnabledKey, false),
    AyarAlani('failed_print_popup', StorageService.failedPrintAutoPopupKey, true, fis: true),
    AyarAlani('cash_waiter_time', StorageService.showWaiterTimeCashKey, true, fis: true),
    AyarAlani('kitchen_waiter_time', StorageService.showWaiterTimeKitchenKey, true, fis: true),
    AyarAlani('kitchen_group_titles', StorageService.showGroupTitlesKitchenKey, true, fis: true),
    AyarAlani('print_time', StorageService.showKitchenPrintTimeKey, true, fis: true),
  ];
  static AyarAlani alan(String ad) => alanlar.firstWhere((a) => a.ad == ad);

  SharedPreferences? _prefs;
  bool _basladi = false;
  Future<void>? _baslatma;
  Map<String, bool> _panel = const {}; // son bilinen panel varsayilanlari
  bool favGoster = false;
  int favAdet = 0;

  /// SADECE HIZLI SATIS (panel > POS Ayarlari; KASADAN DEGISTIRILEMEZ — kritik): acikken masalar ekrani yerine
  /// kasa secim ekrani gelir. Sunucu: settings.quick_only = {flutter: bool, webpos: bool}. Bilinmiyorsa kapali.
  bool yalnizHizliSatis = false;

  bool get hazir => _basladi;

  Future<void> baslat() => _baslatma ??= _baslat();

  Future<void> _baslat() async {
    try {
      final p = await SharedPreferences.getInstance();
      _prefs = p;
      if (p.getBool(gocAnahtari) != true) {
        await p.setStringList(ozelListeAnahtari, gocListesi(p.getKeys(), mevcutKurulum: true));
        await p.setBool(gocAnahtari, true);
      }
      _basladi = true;
      // cevrimdisi acilis: onbellekteki panel ayarlari
      try {
        final db = LocalDbService();
        final m = <String, dynamic>{};
        final pd = await db.getCachedSettingJson('pos_defaults');
        if (pd != null) m['pos_defaults'] = pd;
        final fav = await db.getCachedSettingJson('favorites');
        if (fav != null) m['favorites'] = fav;
        final qo = await db.getCachedSettingJson('quick_only');
        if (qo != null) m['quick_only'] = qo;
        final hepsi = await db.getCachedSettings();
        if (hepsi['barcode_field'] != null) m['barcode_field'] = hepsi['barcode_field'].toString() == 'true';
        await panelAyarlariGeldi(m);
      } catch (_) {}
      try {
        SyncService().addSettingsListener(_dinle);
      } catch (_) {}
      notifyListeners();
    } catch (e) {
      debugPrint('[AyarKaynagi] baslatilamadi: $e');
    }
  }

  void _dinle(Map<String, dynamic> s) {
    panelAyarlariGeldi(s);
  }

  /// GOC (saf, testli): 1.7.13'un ilk acilisinda hangi alanlar "kasaya ozel" sayilir.
  ///  mevcut kurulum: anahtari bulunan her alan (kasa o dugmeye dokunmus) + 5 fis alani (anahtar olmasa da).
  ///  yeni kurulum  : hicbiri (hepsi paneli izler).
  static List<String> gocListesi(Set<String> prefsAnahtarlari, {required bool mevcutKurulum}) {
    if (!mevcutKurulum) return <String>[];
    return alanlar.where((a) => a.fis || prefsAnahtarlari.contains(a.anahtar)).map((a) => a.ad).toList();
  }

  /// Kurulum ekraninda anahtar kaydedildikten sonra. "Guncellemeyle/yeniden baglanmayla fis degismez" sarti:
  ///  - FARKLI isletme (anahtar ozeti degisti)            -> yeni kurulum (panel izlenir)
  ///  - goc hic yapilmamis VE 10 ayarin hicbiri prefs'te yok -> gercek ilk kurulum (panel izlenir)
  ///  - diger her durum (ayni anahtar yeniden girildi, ozeti olmayan eski kasa...) -> DOKUNULMAZ
  static Future<void> kurulumSonrasi({required bool farkliIsletme}) async {
    try {
      final p = await SharedPreferences.getInstance();
      final ilkKurulum = p.getBool(gocAnahtari) != true && !alanlar.any((a) => p.containsKey(a.anahtar));
      if (farkliIsletme || ilkKurulum) await yeniKurulum();
    } catch (_) {}
  }

  /// Yeni kurulum / isletme (API anahtari) degisimi: hicbir ayar kasaya ozel degil -> panel izlenir.
  static Future<void> yeniKurulum() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(ozelListeAnahtari, <String>[]);
      await p.setBool(gocAnahtari, true);
      instance._panel = const {};
      instance.notifyListeners();
    } catch (_) {}
  }

  List<String> get _ozel => _prefs?.getStringList(ozelListeAnahtari) ?? const <String>[];

  bool deger(String ad) {
    final a = alan(ad);
    return _prefs?.getBool(a.anahtar) ?? a.sabit; // okuyan diger kodlarla AYNI ifade
  }

  bool kasayaOzel(String ad) => _ozel.contains(ad);
  bool? panelVarsayilani(String ad) => _panel[ad];

  Future<void> kasaDegistir(String ad, bool v) async {
    final p = _prefs;
    if (p == null) return;
    await p.setBool(alan(ad).anahtar, v);
    final l = List<String>.from(_ozel);
    if (!l.contains(ad)) {
      l.add(ad);
      await p.setStringList(ozelListeAnahtari, l);
    }
    notifyListeners();
  }

  Future<void> panelVarsayilaninaDon(String ad) async {
    final p = _prefs;
    if (p == null) return;
    final a = alan(ad);
    final l = List<String>.from(_ozel)..remove(ad);
    await p.setStringList(ozelListeAnahtari, l);
    final hedef = _panel[ad] ?? a.sabit;
    if ((p.getBool(a.anahtar) ?? a.sabit) != hedef || !p.containsKey(a.anahtar)) {
      await p.setBool(a.anahtar, hedef);
    }
    notifyListeners();
  }

  /// /api/pos/settings cevabi (ya da onbellegi). pos_defaults yoksa (eski sunucu) yalniz kokteki
  /// barcode_field dikkate alinir; baska HICBIR sey yazilmaz.
  Future<void> panelAyarlariGeldi(Map<String, dynamic> s) async {
    final p = _prefs;
    if (p == null) return;
    final yeni = <String, bool>{};
    final pd = s['pos_defaults'];
    if (pd is Map) {
      for (final a in alanlar) {
        final v = pd[a.ad];
        if (v is bool) yeni[a.ad] = v;
      }
    } else if (s['barcode_field'] is bool) {
      yeni['barcode_field'] = s['barcode_field'] as bool;
    }
    final fav = s['favorites'];
    var degisti = false;
    if (fav is Map) {
      final g = fav['flutter'] == true;
      final n = fav['product_ids'] is List ? (fav['product_ids'] as List).length : 0;
      if (g != favGoster || n != favAdet) degisti = true;
      favGoster = g;
      favAdet = n;
    }
    final qo = s['quick_only'];
    if (qo is Map) {
      final y = qo['flutter'] == true;
      if (y != yalnizHizliSatis) degisti = true;
      yalnizHizliSatis = y;
    }
    if (yeni.isEmpty && !degisti) return;
    if (yeni.isNotEmpty) {
      _panel = {..._panel, ...yeni};
      final ozel = _ozel;
      for (final e in yeni.entries) {
        if (ozel.contains(e.key)) continue; // kasaya ozel: DOKUNULMAZ
        final a = alan(e.key);
        if ((p.getBool(a.anahtar) ?? a.sabit) != e.value) {
          await p.setBool(a.anahtar, e.value); // yalniz deger farkliysa yazilir
        }
      }
    }
    notifyListeners();
  }
}
