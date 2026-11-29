// POS 1.7.13 — Kurulum ekranindan gecince "kasaya ozel" liste: AYNI anahtar yeniden girilirse fis ayarlari donuk kalir.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncresto_pos/services/ayar_kaynagi.dart';

void main() {
  const donuk = ['failed_print_popup', 'cash_waiter_time', 'kitchen_waiter_time', 'kitchen_group_titles', 'print_time'];

  test('goc yapilmis kasa + ayni isletme: liste KORUNUR', () async {
    SharedPreferences.setMockInitialValues({AyarKaynagi.gocAnahtari: true, AyarKaynagi.ozelListeAnahtari: donuk});
    await AyarKaynagi.kurulumSonrasi(farkliIsletme: false);
    final p = await SharedPreferences.getInstance();
    expect(p.getStringList(AyarKaynagi.ozelListeAnahtari), donuk);
  });
  test('goc yapilmamis ama ayari olan eski kasa + ayni/ozetsiz anahtar: DOKUNULMAZ (goc sonra dondurur)', () async {
    SharedPreferences.setMockInitialValues({'show_waiter_time_kitchen': false});
    await AyarKaynagi.kurulumSonrasi(farkliIsletme: false);
    final p = await SharedPreferences.getInstance();
    expect(p.getBool(AyarKaynagi.gocAnahtari), isNull);
    expect(p.getStringList(AyarKaynagi.ozelListeAnahtari), isNull);
  });
  test('hic ayari olmayan ilk kurulum: yeni kurulum (panel izlenir)', () async {
    SharedPreferences.setMockInitialValues({});
    await AyarKaynagi.kurulumSonrasi(farkliIsletme: false);
    final p = await SharedPreferences.getInstance();
    expect(p.getBool(AyarKaynagi.gocAnahtari), isTrue);
    expect(p.getStringList(AyarKaynagi.ozelListeAnahtari), isEmpty);
  });
  test('farkli isletme: liste bosalir', () async {
    SharedPreferences.setMockInitialValues({AyarKaynagi.gocAnahtari: true, AyarKaynagi.ozelListeAnahtari: donuk});
    await AyarKaynagi.kurulumSonrasi(farkliIsletme: true);
    final p = await SharedPreferences.getInstance();
    expect(p.getStringList(AyarKaynagi.ozelListeAnahtari), isEmpty);
  });
}
