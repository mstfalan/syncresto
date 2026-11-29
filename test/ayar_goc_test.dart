// POS 1.7.13 — AYAR MODELI: "guncellemeyle hicbir kasanin fisi kendiliginden degismez" sarti.
// Fis kodu ayarlari ham prefs'ten okur: prefs.getBool(anahtar) ?? true. Bu test ayni ifadeyi kullanir.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncresto_pos/services/ayar_kaynagi.dart';

const fisAnahtarlari = ['show_waiter_time_cash', 'show_waiter_time_kitchen', 'show_group_titles_kitchen', 'fis_basim_zamani_goster', 'failed_print_auto_popup'];
// panel her alani kodda sabit varsayilanin TERSINE cevirmis olsun (en kotu durum)
final tersPanel = {for (final a in AyarKaynagi.alanlar) a.ad: !a.sabit};

void main() {
  test('goc listesi: mevcut kasada 5 fis ayari + dokunulmus ayarlar kasaya ozel', () {
    expect(AyarKaynagi.gocListesi(<String>{}, mevcutKurulum: true).toSet(),
        {'failed_print_popup', 'cash_waiter_time', 'kitchen_waiter_time', 'kitchen_group_titles', 'print_time'});
    final l = AyarKaynagi.gocListesi({'variant_dialog_on_tap', 'show_product_images', 'baska'}, mevcutKurulum: true);
    expect(l.contains('variant_on_tap'), isTrue);
    expect(l.contains('show_images'), isTrue);
    expect(l.contains('quick_sale_button'), isFalse);
    expect(AyarKaynagi.gocListesi({'variant_dialog_on_tap'}, mevcutKurulum: false), isEmpty);
  });

  test('panel alan tablosu: 10 alan, adlar tekil', () {
    expect(AyarKaynagi.alanlar.length, 10);
    expect(AyarKaynagi.alanlar.map((a) => a.ad).toSet().length, 10);
    expect(AyarKaynagi.alanlar.where((a) => a.fis).length, 5);
  });

  // Tekil servis: senaryolar TEK testte sirayla (mevcut kasa -> panel ters -> elle degisiklik -> panele don)
  test('mevcut kasa: panel ne derse desin fis ayarlari DEGISMEZ; kasada degisen ayar korunur; panele don calisir', () async {
    SharedPreferences.setMockInitialValues({
      'show_waiter_time_kitchen': false, // kasa daha once kapatmis
      'variant_dialog_on_tap': true, // kasa daha once acmis
    });
    final p = await SharedPreferences.getInstance();
    bool fis(String k) => p.getBool(k) ?? true; // printer_service ile AYNI okuma
    final once = {for (final k in fisAnahtarlari) k: fis(k)};
    final k = AyarKaynagi.instance;
    await k.baslat();
    expect(p.getBool(AyarKaynagi.gocAnahtari), isTrue);
    for (final a in fisAnahtarlari) {
      expect(fis(a), once[a], reason: 'goc sonrasi $a');
    }
    // panel her seyi ters cevirir
    await k.panelAyarlariGeldi({'pos_defaults': tersPanel});
    for (final a in fisAnahtarlari) {
      expect(fis(a), once[a], reason: 'panel ters cevirdi ama $a DEGISMEMELI');
    }
    expect(p.getBool('variant_dialog_on_tap'), isTrue, reason: 'kasada dokunulmus satis ayari korunur');
    // dokunulmamis satis ayarlari paneli izler (onayli model)
    expect(p.getBool('quick_sale_enabled'), isTrue);
    expect(p.getBool('barkod_alani'), isFalse);
    expect(k.kasayaOzel('quick_sale_button'), isFalse);
    // pos_defaults YOK (eski sunucu): hicbir sey yazilmaz
    final anlik = {for (final key in p.getKeys()) key: p.get(key)};
    await k.panelAyarlariGeldi({'table_poll_sec': 5});
    expect({for (final key in p.getKeys()) key: p.get(key)}, anlik);
    // kasada elle degistir -> kasaya ozel; panel artik ezemez
    await k.kasaDegistir('quick_sale_button', false);
    expect(k.kasayaOzel('quick_sale_button'), isTrue);
    await k.panelAyarlariGeldi({'pos_defaults': tersPanel});
    expect(p.getBool('quick_sale_enabled'), isFalse);
    // bir fis satirinda "Panel varsayilanina don" -> BILINCLI eylem, panel degeri uygulanir
    await k.panelVarsayilaninaDon('print_time');
    expect(k.kasayaOzel('print_time'), isFalse);
    expect(fis('fis_basim_zamani_goster'), isFalse);
    // diger 4 fis ayari hala ayni
    for (final a in fisAnahtarlari.where((x) => x != 'fis_basim_zamani_goster')) {
      expect(fis(a), once[a], reason: a);
    }
    // yeni kurulum / isletme degisimi: ozel liste bosalir
    await AyarKaynagi.yeniKurulum();
    expect(p.getStringList(AyarKaynagi.ozelListeAnahtari), isEmpty);
  });
}
