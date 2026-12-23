// 13 Ara 2026 — KISISEL DIZILIM ekran testi (gercek AddItemModal, sahte ApiService).
// Dogrulanan: (1) duzenleme modunda urun karti / odeme dugmesi / barkod / X hicbir para-fis-kapatma
// islemi tetiklemez; (2) surukle-birak kategori, urun ve dugme sirasini degistirir ve YALNIZ
// SharedPreferences'a yazar (ApiService'e tek cagri gitmez); (3) kayitli sira yeni ekranda uygulanir.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncresto_pos/providers/theme_provider.dart';
import 'package:syncresto_pos/services/api_service.dart';
import 'package:syncresto_pos/widgets/add_item_modal.dart';

class SahteApi implements ApiService {
  final List<String> cagrilar = []; // okuma disi (yan etkili) her cagri burada birikir
  bool cevrimici = true;
  List<Map<String, dynamic>> odemeYontemleri = [
    {'code': 'yemek_karti', 'display_name': 'Yemek Kartı'},
  ];

  final kategoriler = <Map<String, dynamic>>[
    {'id': 1, 'name': 'Corbalar', 'icon': '', 'sort_order': 1},
    {'id': 2, 'name': 'Izgaralar', 'icon': '', 'sort_order': 2},
    {'id': 3, 'name': 'Tatlilar', 'icon': '', 'sort_order': 3},
  ];
  final urunler = <Map<String, dynamic>>[
    {'id': 11, 'category_id': 1, 'name': 'Mercimek', 'price': 100, 'is_active': 1, 'barcode': '8690000000011'},
    {'id': 12, 'category_id': 1, 'name': 'Ezogelin', 'price': 110, 'is_active': 1},
    {'id': 13, 'category_id': 1, 'name': 'Yayla', 'price': 120, 'is_active': 1},
    {'id': 21, 'category_id': 2, 'name': 'Kofte', 'price': 300, 'is_active': 1},
  ];

  @override
  bool get isOnline => cevrimici;
  @override
  String getImageUrl(String? imagePath) => 'http://127.0.0.1:9/$imagePath';
  @override
  Future<List<dynamic>> getCachedCategories() async => kategoriler;
  @override
  Future<List<dynamic>> getCachedProducts() async => urunler;
  @override
  Future<List<dynamic>> getCategories() async => kategoriler;
  @override
  Future<List<dynamic>> getProducts() async => urunler;
  @override
  Future<List<Map<String, dynamic>>> getPaymentMethods() async => odemeYontemleri;
  // 21 Ara 2026: indirim penceresi acilirken okunan listeler (kurum + kasa kampanyasi) — salt okuma, bos
  @override
  Future<List<Map<String, dynamic>>> getAgreements() async => <Map<String, dynamic>>[];
  @override
  List<Map<String, dynamic>> get anlasmaOnbellegi => <Map<String, dynamic>>[];
  @override
  Future<List<Map<String, dynamic>>> anlasmalarOnbellekten() async => <Map<String, dynamic>>[];
  @override
  Future<void> kasaKampanyalariniTazele() async {}
  @override
  Future<Map<String, dynamic>> adisyonKampanyalari({required int ticketId, required int waiterId, String? kod}) async =>
      <String, dynamic>{'success': true, 'kampanyalar': <dynamic>[]};
  @override
  Future<List<Map<String, dynamic>>> kampanyalarOnbellekten() async => <Map<String, dynamic>>[];
  @override
  Future<Map<String, dynamic>?> getTableTicket(int tableId) async => <String, dynamic>{
        'ticket': <String, dynamic>{
          'id': 5,
          'status': 'open',
          'items': <dynamic>[
            <String, dynamic>{'id': 900, 'product_id': 21, 'product_name': 'Kofte', 'quantity': 1, 'unit_price': 300, 'total_price': 300, 'status': 'active', 'printed': 1},
          ],
        },
      };

  @override
  dynamic noSuchMethod(Invocation i) {
    final ad = i.memberName.toString();
    cagrilar.add(ad);
    throw StateError('SahteApi: beklenmeyen cagri $ad');
  }
}

bool gercekYaziTipi = false;

Future<void> barkodOkut(WidgetTester tester, String kod) async {
  await tester.enterText(find.widgetWithText(TextField, 'Barkod okutun'), kod);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> ekraniAc(WidgetTester tester, SahteApi api, {required VoidCallback onClose, Size boyut = const Size(1366, 768), String? anaRenk, bool gorselli = false, bool duzenleYetkisi = true, double yaziOlcek = 1.0}) async {
  if (!gercekYaziTipi) {
    // Roboto yuklenemediyse test yazi tipinin yol actigi (bu ozellikle ilgisiz) tasma hatalari testi dusurmesin.
    final eski = FlutterError.onError;
    FlutterError.onError = (d) {
      if (d.exceptionAsString().contains('overflowed')) return;
      eski?.call(d);
    };
    addTearDown(() => FlutterError.onError = eski);
  }
  tester.view.physicalSize = boyut;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider(
    create: (_) {
      final t = ThemeProvider();
      if (anaRenk != null) t.updateFromSettings({'primary_color': anaRenk});
      return t;
    },
    child: MaterialApp(
      // 14 Ara 2026: isletim sistemi yazi buyutmesi (Windows "metni buyut") benzetimi
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(yaziOlcek)), child: w!),
      home: AddItemModal(
        apiService: api,
        ticketId: 5,
        waiterId: 1,
        tableId: 7,
        table: const {'id': 7, 'table_number': 'M7', 'section_name': 'Salon'},
        waiter: {
          'id': 1,
          'permissions': {'close_ticket': true, 'print_receipt': true, 'apply_discount': true, 'transfer_table': true, 'void_ticket': true, 'ikram': true, 'edit_layout': duzenleYetkisi},
        },
        showProductImages: gorselli,
        onItemAdded: () {},
        onClose: onClose,
      ),
    ),
  ));
  // _init zinciri (prefs, sahte api, yerel db/gorsel onbellek hata verip yakalanir) otursun.
  // Gorsel onbellek / yerel db gercek G/C kullanir: runAsync ile gercek zamanda ilerlet.
  for (var i = 0; i < 40 && find.text('Corbalar').evaluate().isEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Basili tut (uzun basma gecikmesi) + surukle + birak. Titreme surekli oldugu icin pumpAndSettle KULLANILMAZ.
Future<void> surukle(WidgetTester tester, Finder kaynak, Finder hedef) async {
  final g = await tester.startGesture(tester.getCenter(kaynak), kind: PointerDeviceKind.touch);
  await tester.pump(const Duration(milliseconds: 450));
  final son = tester.getCenter(hedef);
  await g.moveBy(const Offset(4, 4));
  await tester.pump(const Duration(milliseconds: 50));
  await g.moveTo(son);
  await tester.pump(const Duration(milliseconds: 50));
  await g.up();
  await tester.pump(const Duration(milliseconds: 200));
}

Map<String, dynamic> kayit(SharedPreferences prefs) =>
    jsonDecode(prefs.getString('kisisel_dizilim_v1') ?? '{}') as Map<String, dynamic>;

double sol(WidgetTester t, String yazi) => t.getTopLeft(find.text(yazi)).dx;
double ust(WidgetTester t, String yazi) => t.getTopLeft(find.text(yazi)).dy;

/// Test ortaminin varsayilan yazi tipi (kare glifler) gercek ekrandan cok genis: tasma kontrolu anlamli
/// olsun diye Flutter'in kendi Roboto dosyalari yuklenir (bulunamazsa test varsayilanla devam eder).
Future<bool> robotoYukle() async {
  final kok = Platform.environment['FLUTTER_ROOT'];
  if (kok == null) return false;
  final yukleyici = FontLoader('Roboto');
  var var_ = false;
  for (final ad in ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf', 'Roboto-Black.ttf']) {
    final f = File('$kok/bin/cache/artifacts/material_fonts/$ad');
    if (!f.existsSync()) continue;
    final b = f.readAsBytesSync();
    yukleyici.addFont(Future.value(ByteData.view(Uint8List.fromList(b).buffer)));
    var_ = true;
  }
  if (var_) await yukleyici.load();
  return var_;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    gercekYaziTipi = await robotoYukle();
  });

  testWidgets('13 Ara: "Ekran Duzenle" yetkisi yoksa Duzenle dugmesi GORUNMEZ', (tester) async {
    await ekraniAc(tester, SahteApi(), onClose: () {}, duzenleYetkisi: false);
    expect(find.text('Corbalar'), findsWidgets);
    expect(find.text('Düzenle'), findsNothing);
    expect(find.byIcon(Icons.edit_rounded), findsNothing);
  });

  testWidgets('varsayilan: panel sirasi, Duzenle dugmesi var, urun eklenebilir durumda', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = SahteApi();
    await ekraniAc(tester, api, onClose: () {});
    expect(find.byIcon(Icons.edit_rounded), findsOneWidget);
    expect(sol(tester, 'Corbalar') < sol(tester, 'Izgaralar'), isTrue);
    expect(find.text('Yemek Kartı Kapat'), findsOneWidget);
    expect(api.cagrilar, isEmpty);

    // KONTROL (testin ayirt ediciligi): duzenleme KAPALIYKEN ayni dokunma / okutma urun eklemeye gider.
    await tester.tap(find.text('Mercimek'));
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    final dokunmaIle = api.cagrilar.length;
    expect(dokunmaIle, greaterThan(0), reason: 'normal modda urun kartina dokunmak ekleme cagrisi yapmali');
    await barkodOkut(tester, '8690000000011');
    expect(api.cagrilar.length, greaterThan(dokunmaIle), reason: 'normal modda barkod okutmak ekleme cagrisi yapmali');
    await tester.pump(const Duration(seconds: 5)); // bildirim/vurgu zamanlayicilari bitsin
  });

  testWidgets('duzenleme modu: barkod okutma urun eklemez; arama sonucu siralanamaz ve kilitli', (tester) async {
    SharedPreferences.setMockInitialValues({
      'kisisel_dizilim_v1': '{"urunler_1":["13","12","11"]}',
    });
    final api = SahteApi();
    await ekraniAc(tester, api, onClose: () {});
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pump(const Duration(milliseconds: 100));

    await barkodOkut(tester, '8690000000011');
    expect(api.cagrilar, isEmpty, reason: 'duzenleme modunda okutulan barkod urun eklememeli');
    expect(find.textContaining('Düzenleme modunda'), findsOneWidget);

    // Kategori secili + arama dolu: kayitli kisisel sira UYGULANMAZ (panel sirasi), surukleme de sira yazmaz
    await tester.tap(find.text('Corbalar'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(sol(tester, 'Yayla') < sol(tester, 'Mercimek'), isTrue); // kategori gorunumu: kisisel sira
    await tester.enterText(find.widgetWithText(TextField, 'Ürün ara...'), 'e');
    await tester.pump(const Duration(milliseconds: 100));
    expect(sol(tester, 'Mercimek') < sol(tester, 'Ezogelin'), isTrue); // arama: varsayilan sira
    await surukle(tester, find.text('Ezogelin'), find.text('Mercimek'));
    await tester.tap(find.text('Mercimek'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 100));
    final prefs = await SharedPreferences.getInstance();
    expect(kayit(prefs)['urunler_1'], ['13', '12', '11'], reason: 'arama sonucunda surukleme sirayi degistirmemeli');
    expect(api.cagrilar, isEmpty);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('duzenleme modu: urun/odeme/X hicbir islem tetiklemez', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = SahteApi();
    var kapandi = 0;
    await ekraniAc(tester, api, onClose: () => kapandi++);

    // Normal modda bu dugmeler/kart dokunmayi ALIR (asagidaki "bulunmaz" kontrolunun karsiligi)
    const kritik = ['Nakit Kapat', 'Kart Kapat', 'Yaz+Nakit', 'Yemek Kartı Kapat', 'Yazdır', 'Adisyon İptal', 'Parçalı Ödeme', 'İndirim', 'İkram', 'Mercimek', 'Tümünü Gör'];
    for (final d in kritik) {
      await tester.ensureVisible(find.text(d));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text(d).hitTestable(), findsOneWidget, reason: '$d normal modda dokunulabilir olmali');
    }

    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byIcon(Icons.check_rounded), findsOneWidget); // Bitti
    // Duzenleme modunda ayni ogeler dokunmayi ALMAZ (AbsorbPointer): onTap'e ulasmak imkansiz
    for (final d in kritik) {
      await tester.ensureVisible(find.text(d));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text(d).hitTestable(), findsNothing, reason: '$d duzenleme modunda dokunmaya kapali olmali');
    }

    // Tumu gorunumu (kategori secili degil): kartlar kilitli
    await tester.tap(find.text('Mercimek'), warnIfMissed: false);
    // Odeme / fis / iptal dugmeleri
    for (final d in ['Nakit Kapat', 'Kart Kapat', 'Yaz+Nakit', 'Yemek Kartı Kapat', 'Yazdır', 'Adisyon İptal', 'Parçalı Ödeme', 'İndirim', 'İkram']) {
      await tester.ensureVisible(find.text(d));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text(d), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 50));
    }
    // Adisyon paneli (Tumunu Gor) kapali
    await tester.tap(find.text('Tümünü Gör'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(AlertDialog), findsNothing);
    expect(api.cagrilar, isEmpty, reason: 'duzenleme modunda ApiService yan etkili cagri almamali');

    // X: ekrani kapatmaz, duzenlemeden cikar
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump(const Duration(milliseconds: 100));
    expect(kapandi, 0);
    expect(find.byIcon(Icons.edit_rounded), findsOneWidget);
    // Ikinci X: normal kapanis
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump(const Duration(milliseconds: 100));
    expect(kapandi, 1);
  });

  testWidgets('kategori surukle-birak: sira degisir, yalniz bu cihaza kaydedilir, kategori secilebilir kalir', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = SahteApi();
    await ekraniAc(tester, api, onClose: () {});
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pump(const Duration(milliseconds: 100));

    await surukle(tester, find.text('Tatlilar'), find.text('Corbalar'));
    final prefs = await SharedPreferences.getInstance();
    expect(kayit(prefs)['kategoriler'], ['3', '1', '2']);
    // 2 sutunlu izgara: Tatlilar artik ilk hucre (Corbalar'in solunda, ayni satir)
    expect(sol(tester, 'Tatlilar') < sol(tester, 'Corbalar'), isTrue);
    expect(ust(tester, 'Izgaralar') > ust(tester, 'Tatlilar'), isTrue);
    expect(api.cagrilar, isEmpty);

    // Kategori duzenlemede de secilebilir -> urunler o kategoriye iner
    await tester.tap(find.text('Corbalar'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Kofte'), findsOneWidget); // yalniz adisyon satirinda (urun kartinda degil)
    expect(find.text('Mercimek'), findsOneWidget);
  });

  testWidgets('urun sirasi yalniz secili kategoride; arama sonucunda uygulanmaz; yeni ekranda korunur', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = SahteApi();
    await ekraniAc(tester, api, onClose: () {});
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Corbalar'));
    await tester.pump(const Duration(milliseconds: 100));

    await surukle(tester, find.text('Yayla'), find.text('Mercimek'));
    final prefs = await SharedPreferences.getInstance();
    expect(kayit(prefs)['urunler_1'], ['13', '11', '12']);
    expect(sol(tester, 'Yayla') < sol(tester, 'Mercimek'), isTrue);
    expect(api.cagrilar, isEmpty, reason: 'surukleme urun eklememeli');

    // Bitti -> artik urun eklenebilir; Tumu gorunumunde panel sirasi (Mercimek once)
    await tester.tap(find.byIcon(Icons.check_rounded));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Tümü'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(sol(tester, 'Mercimek') < sol(tester, 'Yayla'), isTrue);

    // Yeni ekran (uygulama yeniden acildi gibi): kayitli sira kategoride uygulanir
    await tester.pumpWidget(const SizedBox());
    await ekraniAc(tester, SahteApi(), onClose: () {});
    await tester.tap(find.text('Corbalar'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(sol(tester, 'Yayla') < sol(tester, 'Mercimek'), isTrue);
  });

  testWidgets('dugme sirasi: odeme grubunda tasinir; cevrimdisinda gizlenen/eksik dugmenin yeri silinmez', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = SahteApi();
    await ekraniAc(tester, api, onClose: () {});
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pump(const Duration(milliseconds: 100));

    await tester.ensureVisible(find.text('Yemek Kartı Kapat'));
    await tester.pump(const Duration(milliseconds: 50));
    await surukle(tester, find.text('Yemek Kartı Kapat'), find.text('Nakit Kapat'));
    final prefs = await SharedPreferences.getInstance();
    expect(kayit(prefs)['dugmeler_odeme'], ['pm_yemek_karti', 'nakit_kapat', 'kart_kapat', 'yaz_nakit', 'yaz_kart']);
    expect(api.cagrilar, isEmpty, reason: 'dugme suruklemek adisyon kapatmamali');

    // Yeni ekran: odeme yontemi YUKLENEMEDI (liste bos) -> dugme yok; baska bir tasima yapilir
    await tester.pumpWidget(const SizedBox());
    final api2 = SahteApi()..odemeYontemleri = [];
    await ekraniAc(tester, api2, onClose: () {});
    expect(find.text('Yemek Kartı Kapat'), findsNothing);
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.ensureVisible(find.text('Kart Kapat'));
    await tester.pump(const Duration(milliseconds: 50));
    await surukle(tester, find.text('Kart Kapat'), find.text('Nakit Kapat'));
    final sira = (kayit(prefs)['dugmeler_odeme'] as List).cast<String>();
    expect(sira.first, 'pm_yemek_karti', reason: 'gorunmeyen dugmenin kayitli yeri korunmali');
    expect(sira.indexOf('kart_kapat') < sira.indexOf('nakit_kapat'), isTrue);
    expect(api2.cagrilar, isEmpty);
  });

  testWidgets('1024 px ekranda duzenleme modu tasma hatasi vermez', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await ekraniAc(tester, SahteApi(), onClose: () {}, boyut: const Size(1024, 768));
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Corbalar'));
    await tester.pump(const Duration(milliseconds: 300));
    if (gercekYaziTipi) expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.restart_alt_rounded), findsOneWidget);
  });

  testWidgets('uzun liste: kenarda oto kaydirma; parmak oynamadan birakilan bayat hedefe tasima YAPILMAZ', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = SahteApi();
    api.kategoriler
      ..clear()
      ..addAll([for (var i = 1; i <= 40; i++) {'id': i, 'name': 'Kat$i', 'icon': '', 'sort_order': i}]);
    await ekraniAc(tester, api, onClose: () {});
    // ekraniAc 'Corbalar' bekler; burada yok -> yukleme icin biraz daha ilerlet
    expect(find.text('Kat1'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pump(const Duration(milliseconds: 100));

    final kaydirma = tester.state<ScrollableState>(find.ancestor(of: find.text('Kat1'), matching: find.byType(Scrollable)).first);
    expect(kaydirma.position.pixels, 0);
    final ilk = tester.getCenter(find.text('Kat1'));
    final g = await tester.startGesture(ilk, kind: PointerDeviceKind.touch);
    await tester.pump(const Duration(milliseconds: 450));
    await g.moveBy(const Offset(4, 4));
    await tester.pump(const Duration(milliseconds: 50));
    await g.moveTo(Offset(ilk.dx, 768 - 20)); // alt kenar
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50)); // parmak SABIT, 2 sn
    }
    expect(kaydirma.position.pixels, greaterThan(100), reason: 'kenarda beklerken liste kaymali');
    await g.up(); // parmak oynamadan birak
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('kisisel_dizilim_v1'), isNull, reason: 'bayat hedefe tasima yapilmamali');
    final sonra = kaydirma.position.pixels;
    await tester.pump(const Duration(seconds: 1));
    expect(kaydirma.position.pixels, sonra, reason: 'birakinca oto kaydirma durmali');

    // Ayni hareket, bu kez parmak kaydiktan SONRA oynar -> hedef guncel, tasima yapilir
    final g2 = await tester.startGesture(tester.getCenter(find.textContaining('Kat').hitTestable().first), kind: PointerDeviceKind.touch);
    await tester.pump(const Duration(milliseconds: 450));
    await g2.moveBy(const Offset(4, 4));
    await tester.pump(const Duration(milliseconds: 50));
    await g2.moveBy(const Offset(90, 0)); // yandaki hucre
    await tester.pump(const Duration(milliseconds: 50));
    await g2.up();
    await tester.pump(const Duration(milliseconds: 200));
    expect(prefs.getString('kisisel_dizilim_v1'), isNotNull);
    expect((kayit(prefs)['kategoriler'] as List).length, 40);
    expect(api.cagrilar, isEmpty);
  });

  Future<void> duzenle(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('PASIF dugme (kalem secili degil: Not Ekle / Varyant) suruklenir, sira degisir, eylem kilitli kalir', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = SahteApi();
    await ekraniAc(tester, api, onClose: () {});
    // Kalem secili degil -> Not Ekle ve Varyant PASIF (onTap == null)
    await duzenle(tester);
    final prefs = await SharedPreferences.getInstance();
    await surukle(tester, find.text('Varyant'), find.text('Not Ekle'));
    expect(kayit(prefs)['dugmeler_urun'], ['varyant', 'not', 'urun_iptal', 'urun_tasi', 'mutfak', 'yazdir']);
    expect(sol(tester, 'Varyant') < sol(tester, 'Not Ekle'), isTrue);
    await surukle(tester, find.text('Not Ekle'), find.text('Yazdır'));
    expect((kayit(prefs)['dugmeler_urun'] as List).last, 'not');
    expect(api.cagrilar, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('FARE ile tikla-surukle hemen calisir (basili tutma beklemeden)', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = SahteApi();
    await ekraniAc(tester, api, onClose: () {});
    await duzenle(tester);
    final g = await tester.startGesture(tester.getCenter(find.text('Not Ekle')), kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 16));
    await g.moveBy(const Offset(30, 0)); // beklemeden hemen suruklenir
    await tester.pump(const Duration(milliseconds: 16));
    await g.moveTo(tester.getCenter(find.text('Yazdır')));
    await tester.pump(const Duration(milliseconds: 16));
    await g.up();
    await tester.pump(const Duration(milliseconds: 200));
    final prefs = await SharedPreferences.getInstance();
    expect((kayit(prefs)['dugmeler_urun'] as List).last, 'not');
    expect(api.cagrilar, isEmpty);
  });

  testWidgets('dugme BASKA gruba tasinir; bos kalan grup duzenlemede birakma alani, normalde gizli; Varsayilan hepsini sifirlar', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = SahteApi();
    await ekraniAc(tester, api, onClose: () {}, boyut: const Size(1366, 1200)); // tum panel ekranda
    await duzenle(tester);
    final prefs = await SharedPreferences.getInstance();

    // Not Ekle (pasif) -> ODEME grubuna, Kart Kapat'in onune
    await tester.ensureVisible(find.text('Kart Kapat'));
    await tester.pump(const Duration(milliseconds: 50));
    await surukle(tester, find.text('Not Ekle'), find.text('Kart Kapat'));
    expect(kayit(prefs)['dugmeler_odeme'], ['nakit_kapat', 'not', 'kart_kapat', 'yaz_nakit', 'yaz_kart', 'pm_yemek_karti']);
    expect(ust(tester, 'Not Ekle') > ust(tester, 'ÖDEME'), isTrue);

    // Iptal grubunun tek dugmesi ADISYON grubunun basligina (grubun sonuna) birakilir -> Iptal grubu bos
    await tester.ensureVisible(find.text('Adisyon İptal'));
    await tester.pump(const Duration(milliseconds: 50));
    await surukle(tester, find.text('Adisyon İptal'), find.text('ADİSYON'));
    expect((kayit(prefs)['dugmeler_adisyon'] as List).last, 'adisyon_iptal');
    await tester.ensureVisible(find.text('İPTAL'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Düğmeyi buraya bırakın'), findsOneWidget);
    expect(api.cagrilar, isEmpty);

    // Bitti: bos grup gizli; tasinan dugmeler yeni yerinde ve DOKUNULABILIR (onTap / yetki ayni widget)
    await tester.tap(find.byIcon(Icons.check_rounded));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Düğmeyi buraya bırakın'), findsNothing);
    expect(find.text('İPTAL'), findsNothing);
    await tester.ensureVisible(find.text('Adisyon İptal'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Adisyon İptal').hitTestable(), findsOneWidget);
    expect(ust(tester, 'Not Ekle') > ust(tester, 'ÖDEME'), isTrue);

    // Yeni ekran: yerlesim korunur. Bos gruba geri birakma calisir.
    await tester.pumpWidget(const SizedBox());
    final api2 = SahteApi();
    await ekraniAc(tester, api2, onClose: () {}, boyut: const Size(1366, 1200));
    expect(ust(tester, 'Not Ekle') > ust(tester, 'ÖDEME'), isTrue);
    await duzenle(tester);
    await tester.ensureVisible(find.text('Düğmeyi buraya bırakın'));
    await tester.pump(const Duration(milliseconds: 50));
    await surukle(tester, find.text('Yaz+Kart'), find.text('Düğmeyi buraya bırakın'));
    expect(kayit(prefs)['dugmeler_iptal'], ['yaz_kart']);
    expect((kayit(prefs)['dugmeler_odeme'] as List).contains('yaz_kart'), isFalse);
    expect(find.text('Düğmeyi buraya bırakın'), findsNothing);

    // Varsayilan: her sey silinir, dugmeler varsayilan gruplarina doner
    await tester.tap(find.byIcon(Icons.restart_alt_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Varsayılana Dön'));
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(prefs.getString('kisisel_dizilim_v1'), isNull);
    await tester.ensureVisible(find.text('Not Ekle'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(ust(tester, 'Not Ekle') < ust(tester, 'ÖDEME'), isTrue);
    expect(api2.cagrilar, isEmpty);
  });

  testWidgets('GRUP sirasi: baslik suruklenir (ODEME en uste); grup ici ve gruplar arasi tasima calismaya devam eder', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = SahteApi();
    await ekraniAc(tester, api, onClose: () {}, boyut: const Size(1366, 1200)); // tum panel ekranda
    expect(ust(tester, 'ÜRÜN İŞLEMLERİ') < ust(tester, 'ÖDEME'), isTrue);
    await duzenle(tester);
    final prefs = await SharedPreferences.getInstance();
    await tester.ensureVisible(find.text('ÖDEME'));
    await tester.pump(const Duration(milliseconds: 50));
    await surukle(tester, find.text('ÖDEME'), find.text('ÜRÜN İŞLEMLERİ'));
    expect(kayit(prefs)['gruplar'], ['odeme', 'urun', 'adisyon', 'iptal']);
    expect(kayit(prefs).keys.where((k) => k.startsWith('dugmeler_')), isEmpty, reason: 'grup tasimak dugme sirasi yazmamali');
    // grup ici tasima hala calisir
    await tester.ensureVisible(find.text('Kart Kapat'));
    await tester.pump(const Duration(milliseconds: 50));
    await surukle(tester, find.text('Kart Kapat'), find.text('Nakit Kapat'));
    expect((kayit(prefs)['dugmeler_odeme'] as List).first, 'kart_kapat');
    expect(api.cagrilar, isEmpty);

    await tester.tap(find.byIcon(Icons.check_rounded));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.ensureVisible(find.text('ÖDEME'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(ust(tester, 'ÖDEME') < ust(tester, 'ÜRÜN İŞLEMLERİ'), isTrue);
    expect(ust(tester, 'Nakit Kapat') < ust(tester, 'Not Ekle'), isTrue);
  });

  testWidgets('baslik: arama, barkod alani, Duzenle/Varsayilan/Bitti ve kapat ayni yukseklikte ve hizada (genis + dar)', (tester) async {
    for (final gen in [1366.0, 1024.0]) {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(const SizedBox());
      await ekraniAc(tester, SahteApi(), onClose: () {}, boyut: Size(gen, 768));
      Rect kutu(Finder f) => tester.getRect(find.ancestor(of: f, matching: find.byType(Container)).first);
      Rect dugme(IconData i) => tester.getRect(find.ancestor(of: find.byIcon(i), matching: find.byType(InkWell)).first);
      void ayni(List<Rect> l, String ne) {
        for (final r in l) {
          expect(r.top, moreOrLessEquals(l.first.top, epsilon: 0.01), reason: '$ne ust hiza ($gen)');
          expect(r.height, moreOrLessEquals(l.first.height, epsilon: 0.01), reason: '$ne yukseklik ($gen)');
        }
      }

      final arama = kutu(find.widgetWithText(TextField, 'Ürün ara...'));
      final barkod = kutu(find.widgetWithText(TextField, 'Barkod okutun'));
      ayni([arama, barkod, dugme(Icons.edit_rounded), dugme(Icons.close)], 'normal mod');
      // yazilar da ayni satirda
      expect(tester.getCenter(find.text('Ürün ara...')).dy, moreOrLessEquals(tester.getCenter(find.text('Barkod okutun')).dy, epsilon: 0.6));
      expect(tester.getCenter(find.text('Barkod okutun')).dy, moreOrLessEquals(barkod.center.dy, epsilon: 1.5));
      expect(tester.getCenter(find.byIcon(Icons.edit_rounded)).dy, moreOrLessEquals(barkod.center.dy, epsilon: 0.6));

      await tester.tap(find.byIcon(Icons.edit_rounded));
      await tester.pump(const Duration(milliseconds: 100));
      ayni([
        kutu(find.widgetWithText(TextField, 'Ürün ara...')),
        kutu(find.widgetWithText(TextField, 'Barkod okutun')),
        dugme(Icons.restart_alt_rounded),
        dugme(Icons.check_rounded),
        dugme(Icons.close),
      ], 'duzenleme modu');
      expect(find.text('Bitti'), findsOneWidget);
      if (gercekYaziTipi) expect(tester.takeException(), isNull);
    }
  });

  testWidgets('bildirim cubugu yalniz urun listesi alaninda: kategorileri ve adisyon TOPLAM alanini kapatmaz', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = SahteApi();
    await ekraniAc(tester, api, onClose: () {});
    await duzenle(tester);
    await barkodOkut(tester, '8690000000011'); // duzenleme uyarisi (kirmizi cubuk)
    await tester.pump(const Duration(milliseconds: 600));
    final cubuk = tester.getRect(find.ancestor(of: find.textContaining('Düzenleme modunda'), matching: find.byType(Material)).first);
    final toplam = tester.getRect(find.byKey(const ValueKey<String>('odenecek_bandi'))); // 13 Ara: TOPLAM satiri -> ODENECEK bandi
    expect(cubuk.left, greaterThanOrEqualTo(200));
    expect(cubuk.right, lessThanOrEqualTo(1366 - 280 - 240));
    expect(cubuk.overlaps(toplam), isFalse);
    expect(cubuk.width, greaterThan(300));
    await tester.pump(const Duration(seconds: 6));
  });

  test('bildirim kenarlari: dar pencerede tam genislige doner, genis pencerede urun alani', () {
    expect(posBildirimKenarlari(1366), const EdgeInsets.fromLTRB(210, 0, 530, 10));
    expect(posBildirimKenarlari(1024), const EdgeInsets.fromLTRB(210, 0, 530, 10));
    expect(posBildirimKenarlari(900), const EdgeInsets.fromLTRB(10, 0, 10, 10));
    expect(posBildirimKenarlari(null), const EdgeInsets.fromLTRB(10, 0, 10, 10));
  });

  testWidgets('kendi ustune birakma ve fareyle TIKLAMA hicbir seyi degistirmez; kategori fareyle secilir', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = SahteApi();
    await ekraniAc(tester, api, onClose: () {});
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pump(const Duration(milliseconds: 100));
    final prefs = await SharedPreferences.getInstance();

    // dokunmatik: basili tut, oynatmadan birak
    var g = await tester.startGesture(tester.getCenter(find.text('Not Ekle')), kind: PointerDeviceKind.touch);
    await tester.pump(const Duration(milliseconds: 450));
    await g.up();
    await tester.pump(const Duration(milliseconds: 200));
    // dokunmatik: basili tut, biraz oynat, yine kendi ustune birak
    g = await tester.startGesture(tester.getCenter(find.text('Not Ekle')), kind: PointerDeviceKind.touch);
    await tester.pump(const Duration(milliseconds: 450));
    await g.moveBy(const Offset(6, 6));
    await tester.pump(const Duration(milliseconds: 50));
    await g.up();
    await tester.pump(const Duration(milliseconds: 200));
    // fare: tikla (2-3 px titreme) ve 12 px surukleyip kendi ustune birak
    for (final kayma in [const Offset(3, 2), const Offset(12, 0)]) {
      g = await tester.startGesture(tester.getCenter(find.text('Varyant')), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 16));
      await g.moveBy(kayma);
      await tester.pump(const Duration(milliseconds: 16));
      await g.up();
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(prefs.getString('kisisel_dizilim_v1'), isNull, reason: 'kendi ustune birakma / tiklama sirayi degistirmemeli');

    // fareyle kategori tiklama (3 px titreme) duzenlemede de kategoriyi SECER
    g = await tester.startGesture(tester.getCenter(find.text('Izgaralar')), kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 16));
    await g.moveBy(const Offset(3, 1));
    await tester.pump(const Duration(milliseconds: 16));
    await g.up();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Mercimek'), findsNothing, reason: 'Izgaralar secildi: corba kartlari gorunmemeli');
    expect(prefs.getString('kisisel_dizilim_v1'), isNull);
    expect(api.cagrilar, isEmpty);
  });

  testWidgets('768 px yukseklikte gruplar arasi tasima: hedef ekran disindayken kenarda oto kaydirma ile', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = SahteApi();
    await ekraniAc(tester, api, onClose: () {}); // 1366x768
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pump(const Duration(milliseconds: 100));
    final kaydirma = tester.state<ScrollableState>(find.ancestor(of: find.text('Not Ekle'), matching: find.byType(Scrollable)).first);
    expect(kaydirma.position.maxScrollExtent, greaterThan(0), reason: 'duzenlemede panel 768 px ekrana sigmiyor olmali (test on kosulu)');
    final bas = tester.getCenter(find.text('Not Ekle'));
    final g = await tester.startGesture(bas, kind: PointerDeviceKind.touch);
    await tester.pump(const Duration(milliseconds: 450));
    await g.moveBy(const Offset(4, 4));
    await tester.pump(const Duration(milliseconds: 50));
    await g.moveTo(Offset(bas.dx, 768 - 15)); // alt kenarda bekle -> panel kayar
    for (var i = 0; i < 80 && kaydirma.position.pixels < kaydirma.position.maxScrollExtent; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(kaydirma.position.pixels, kaydirma.position.maxScrollExtent);
    // parmak oynar -> hedef guncellenir; Adisyon Iptal dugmesinin ustune birak (IPTAL grubu, en altta)
    final hedef = tester.getCenter(find.text('Adisyon İptal'));
    await g.moveTo(hedef + const Offset(2, 0));
    await tester.pump(const Duration(milliseconds: 50));
    await g.up();
    await tester.pump(const Duration(milliseconds: 200));
    final prefs = await SharedPreferences.getInstance();
    expect(kayit(prefs)['dugmeler_iptal'], ['not', 'adisyon_iptal']);
    expect(api.cagrilar, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TESHIS (eski davranis): duz LongPressDraggable fareyle hemen suruklenince BASLAMAZ', (tester) async {
    var basladi = false;
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: LongPressDraggable<String>(
          data: 'x',
          delay: const Duration(milliseconds: 300),
          onDragStarted: () => basladi = true,
          feedback: const SizedBox(width: 50, height: 50),
          child: const SizedBox(width: 100, height: 100, child: ColoredBox(color: Colors.red)),
        ),
      ),
    ));
    final g = await tester.startGesture(tester.getCenter(find.byType(LongPressDraggable<String>)), kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 16));
    await g.moveBy(const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 400));
    await g.moveBy(const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(basladi, isFalse, reason: 'eski kurulumda fareyle beklemeden surukleme baslamiyordu');
  });

  group('gorsel cila (13 Ara)', () {
    String bantTutari(WidgetTester t) => t.widget<Text>(find.byKey(const ValueKey<String>('odenecek_tutar'))).data!;

    testWidgets('ODENECEK bandi adisyon toplamini gosterir; urun kartinda adisyondaki adet rozeti', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = SahteApi();
      await ekraniAc(tester, api, onClose: () {});
      // adisyonda 1 x Kofte (300) var
      expect(find.text('ÖDENECEK'), findsOneWidget);
      expect(bantTutari(tester), '300.00 TL');
      expect(find.byKey(const ValueKey<String>('adet_21')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey<String>('adet_21')), matching: find.text('1×')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('adet_11')), findsNothing); // Mercimek adisyonda yok

      // Mercimek'e 2 kez dokun -> rozet 2, bant 300 + 2*100 (iyimser ekleme; sahte api hata verip geri alabilir,
      // bu yuzden dokunmadan HEMEN sonra, ag cevabi islenmeden bakilir)
      await tester.tap(find.text('Mercimek'));
      await tester.pump(const Duration(milliseconds: 10));
      expect(find.descendant(of: find.byKey(const ValueKey<String>('adet_11')), matching: find.text('1×')), findsOneWidget);
      expect(bantTutari(tester), '400.00 TL');
      // bant, adisyon panelinin EN ALTINDA ve urun alaninin saginda
      final bant = tester.getRect(find.byKey(const ValueKey<String>('odenecek_bandi')));
      expect(bant.bottom, moreOrLessEquals(768, epsilon: 0.5));
      expect(bant.left, greaterThanOrEqualTo(1366 - 280 - 240 - 0.5));
      expect(bant.width, moreOrLessEquals(280, epsilon: 1));
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(seconds: 6));
      if (gercekYaziTipi) expect(tester.takeException(), isNull);
    });

    testWidgets('iptal edilmis kalem rozete girmez; ayni urunden kalemler toplanir; parca odemede bant KALAN gosterir', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = _KalemliApi();
      await ekraniAc(tester, api, onClose: () {});
      // Kofte: 2 + 1 aktif (300'er), 5 adet iptal -> rozet 3
      expect(find.descendant(of: find.byKey(const ValueKey<String>('adet_21')), matching: find.text('3×')), findsOneWidget);
      // toplam 900, 300'u odenmis -> bant kalan 600; ikincil satirda Toplam 900 ve Odenen 300
      expect(find.text('KALAN\nÖDENECEK'), findsOneWidget);
      expect(bantTutari(tester), '600.00 TL');
      expect(find.text('900.00 TL'), findsOneWidget);
      expect(find.text('300.00 TL'), findsOneWidget);
      if (gercekYaziTipi) expect(tester.takeException(), isNull);
    });

    testWidgets('ana renk SIYAH ve cok ACIK iken secili kategori ve bant okunur (yazi rengi parlakliga gore)', (tester) async {
      for (final ayar in [
        {'renk': '#000000', 'yazi': Colors.white},
        {'renk': '#fde047', 'yazi': const Color(0xFF111827)},
      ]) {
        SharedPreferences.setMockInitialValues({});
        await tester.pumpWidget(const SizedBox());
        await ekraniAc(tester, SahteApi(), onClose: () {}, anaRenk: ayar['renk'] as String);
        await tester.tap(find.text('Corbalar'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.widget<Text>(find.text('Corbalar')).style!.color, ayar['yazi'], reason: 'secili kategori yazisi (${ayar['renk']})');
        expect(tester.widget<Text>(find.byKey(const ValueKey<String>('odenecek_tutar'))).style!.color, ayar['yazi'], reason: 'bant yazisi (${ayar['renk']})');
        if (gercekYaziTipi) expect(tester.takeException(), isNull);
      }
    });

    testWidgets('normal mod 1366 ve 1024 genislikte tasma hatasi yok', (tester) async {
      for (final gen in [1366.0, 1024.0]) {
        SharedPreferences.setMockInitialValues({});
        await tester.pumpWidget(const SizedBox());
        await ekraniAc(tester, _KalemliApi(), onClose: () {}, boyut: Size(gen, 768));
        await tester.tap(find.text('Corbalar'));
        await tester.pump(const Duration(milliseconds: 200));
        if (gercekYaziTipi) expect(tester.takeException(), isNull, reason: 'genislik $gen');
      }
    });

    testWidgets('ana renk KIRMIZI iken Mutfak uyarisi ayirt edilir: bos durumda notr, gitmeyen kalem varken kirmizi', (tester) async {
      Color mutfakRozet(WidgetTester t, String etiket) {
        final dugme = find.ancestor(of: find.text(etiket), matching: find.byKey(const ValueKey<String>('mutfak')));
        final ikon = find.descendant(of: dugme, matching: find.byIcon(Icons.restaurant_rounded));
        final kutu = t.widget<Container>(find.ancestor(of: ikon, matching: find.byType(Container)).first);
        return (kutu.decoration as BoxDecoration).gradient!.colors.first;
      }

      SharedPreferences.setMockInitialValues({});
      await ekraniAc(tester, SahteApi(), onClose: () {}, anaRenk: '#dc2626'); // tum kalemler yazdirilmis
      final bos = mutfakRozet(tester, 'Mutfak');
      await tester.pumpWidget(const SizedBox());
      await ekraniAc(tester, _KalemliApi(), onClose: () {}, anaRenk: '#dc2626'); // 1 yazdirilmamis kalem
      final uyari = mutfakRozet(tester, 'Mutfak • 1');
      expect(uyari, const Color(0xFFDC2626));
      expect(bos == uyari, isFalse, reason: 'kirmizi ana renkte de Mutfak uyarisi fark edilmeli');
      // siyah ana renkte bos durum ana rengin kendisi
      await tester.pumpWidget(const SizedBox());
      await ekraniAc(tester, SahteApi(), onClose: () {}, anaRenk: '#000000');
      expect(mutfakRozet(tester, 'Mutfak'), const Color(0xFF000000));
    });

    testWidgets('gorselli kartlar (showProductImages): tasma yok, ad 2 satir, adet rozeti var', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = SahteApi();
      for (final u in api.urunler) {
        u['image'] = 'u${u['id']}.png';
      }
      api.urunler[0]['name'] = 'Cok Uzun Isimli Suzme Mercimek Corbasi Buyuk Boy';
      await ekraniAc(tester, api, onClose: () {}, gorselli: true);
      final ad = tester.widget<Text>(find.text('Cok Uzun Isimli Suzme Mercimek Corbasi Buyuk Boy'));
      expect(ad.maxLines, 2);
      expect(find.byKey(const ValueKey<String>('adet_21')), findsOneWidget);
      if (gercekYaziTipi) expect(tester.takeException(), isNull);
    });

    testWidgets('dokunma hedefleri eskisinden kucuk degil (kategori, urun karti, islem dugmesi, adisyon satiri)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await ekraniAc(tester, SahteApi(), onClose: () {});
      Size boy(Finder f, Type t) => tester.getSize(find.ancestor(of: f, matching: find.byType(t)).first);
      // 13 Ara oncesi olculer (1366x768): kategori 91x70, urun karti 149x99.3, islem dugmesi genisligi 109 / en az 62 yuksek
      final kat = boy(find.text('Corbalar'), InkWell);
      expect(kat.width, greaterThanOrEqualTo(91));
      expect(kat.height, greaterThanOrEqualTo(70));
      final kart = boy(find.text('Mercimek'), InkWell);
      expect(kart.width, greaterThanOrEqualTo(149));
      expect(kart.height, greaterThanOrEqualTo(99.3));
      final dugme = boy(find.text('Nakit Kapat'), InkWell);
      expect(dugme.width, greaterThanOrEqualTo(109));
      expect(dugme.height, greaterThanOrEqualTo(62));
      // adisyon satiri: eski en kucuk yukseklik 34 + 2*9 = 52 (+1 alt cizgi)
      final satir = boy(find.text('YAZDIRILDI'), InkWell);
      expect(satir.height, greaterThanOrEqualTo(52));
    });

    // 13 Ara 2026 — pencerelerin gorsel duzeni (Parcali Odeme): yalniz gorunum, odeme cagrisi YOK.
    testWidgets('Parcali Odeme penceresi 1024x768 ve siyah ana renkte tasmadan acilir; secim ozeti dogru, odeme cagrilmaz', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = _KalemliApi();
      await ekraniAc(tester, api, onClose: () {}, boyut: const Size(1024, 768), anaRenk: '#000000');
      await tester.tap(find.text('Parçalı Ödeme'));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Tümünü Seç'), findsOneWidget);
      expect(find.text('Ödenmemiş Ürünler'), findsOneWidget);
      expect(find.text('Ödenen Ürünler'), findsOneWidget);
      expect(find.text('Seçili: 0 ürün'), findsOneWidget);
      expect(find.text('Kalan'), findsOneWidget);
      // odenmemis tek satir: 2 x 300 = 600
      await tester.tap(find.text('ÖDENMEDİ'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Seçili: 1 ürün'), findsOneWidget);
      expect(find.text('600.00 TL'), findsWidgets);
      expect(find.text('ÖDENMEDİ'), findsNothing); // secili satirda rozet yok (eski davranis)
      // Nakit / Kart tam genislikte ve en az 56 yuksek (eski en kucuk olcu)
      for (final d in ['Nakit', 'Kart']) {
        final b = tester.getSize(find.ancestor(of: find.text(d), matching: find.byType(InkWell)).first);
        expect(b.height, greaterThanOrEqualTo(56));
        expect(b.width, greaterThanOrEqualTo(200));
      }
      expect(api.cagrilar.where((c) => c.toString().contains('payItems') || c.toString().contains('closeTicket')), isEmpty);
      if (gercekYaziTipi) expect(tester.takeException(), isNull);
    });

    // Diger pencereler: acilir, tasma yok, VAZGECILIR; para / iptal cagrisi YOK. (Yalniz gorunum denetimi.)
    testWidgets('Bol, Ikram, Indirim, Nakit Kapat onayi, Yaz+Nakit onayi, Adisyon Iptal pencereleri 1024x768 siyah ana renkte tasmadan acilir', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = _PencereApi();
      await ekraniAc(tester, api, onClose: () {}, boyut: const Size(1024, 768), anaRenk: '#000000');
      Future<void> bekle() async {
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 60));
        }
      }
      Future<void> ac(String dugme, String beklenen, String kapat) async {
        await tester.ensureVisible(find.text(dugme).first);
        await tester.pump();
        await tester.tap(find.text(dugme).first);
        await bekle();
        expect(find.textContaining(beklenen), findsWidgets, reason: '$dugme penceresi acilmali');
        if (gercekYaziTipi) expect(tester.takeException(), isNull, reason: '$dugme penceresinde tasma');
        // onay dugmelerinin yazisi sabit genislikte kutuda: TEK satir kalmali (20 punto -> < 30 px)
        for (final y in ['Öde ve Kapat', 'Yazdır ve Kapat']) {
          if (gercekYaziTipi && find.widgetWithText(ElevatedButton, y).evaluate().isNotEmpty) {
            expect(tester.getSize(find.descendant(of: find.widgetWithText(ElevatedButton, y), matching: find.text(y))).height, lessThan(30), reason: '$y iki satira dustu');
          }
        }
        await tester.tap(find.text(kapat).last);
        await bekle();
        if (gercekYaziTipi) expect(tester.takeException(), isNull, reason: '$dugme penceresi kapanirken tasma');
      }
      // Parcali Odeme -> Bol
      await tester.tap(find.text('Parçalı Ödeme'));
      await bekle();
      // Kofte 2 adet: bolunemez (yalniz 1 adetlik satir bolunur) -> Bol dugmesi cikmaz; pencereyi kapat
      await tester.tap(find.byIcon(Icons.close).last);
      await bekle();
      await ac('İkram', 'İkram Yap', 'İkram Yap'); // secim yok -> dugme pasif, dokunma etkisiz
      expect(find.text('Seçili: 0 kalem'), findsOneWidget);
      expect(find.text('Sebep seçimi ZORUNLU'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close).last);
      await bekle();
      expect(find.text('İkram Yap'), findsNothing);
      await ac('İndirim', 'İndirim', 'İptal');
      await ac('Nakit Kapat', 'Öde ve Kapat', 'İptal');
      await ac('Yaz+Nakit', 'Devam edilsin mi', 'İptal');
      // 23 Ara 2026 IS KURALI: bu adisyonda odemesi alinmis kalem (902, 300 TL) var -> sebep penceresi ACILMAZ,
      // "odeme alinmis" uyarisi cikar (tutar + ne yapilacagi); iptal cagrisi gitmez.
      await tester.ensureVisible(find.text('Adisyon İptal').first);
      await tester.pump();
      await tester.tap(find.text('Adisyon İptal').first);
      await bekle();
      expect(find.text('Ödeme Alınmış — İptal Edilemez'), findsOneWidget);
      expect(find.textContaining('Bu adisyondan 300,00 TL ödeme alınmış'), findsOneWidget);
      expect(find.textContaining('adisyonu kapatın'), findsOneWidget);
      expect(find.text('Adisyon İptal Sebebi'), findsNothing);
      if (gercekYaziTipi) expect(tester.takeException(), isNull, reason: 'odeme alinmis uyarisinda tasma');
      await tester.tap(find.text('Tamam').last);
      await bekle();
      expect(find.text('Ödeme Alınmış — İptal Edilemez'), findsNothing);
      const yasak = ['payItems', 'closeTicket', 'voidTicket', 'ikram', 'Discount', 'cancelItem'];
      expect(api.cagrilar.where((c) => yasak.any((y) => c.toString().contains(y))), isEmpty, reason: api.cagrilar.toString());
    });

    // 23 Ara 2026: odemesi alinmis kalem YOKSA Adisyon Iptal eskisi gibi sebep penceresini acar.
    testWidgets('Adisyon Iptal: odeme alinmamis adisyonda sebep penceresi 1024x768 tasmadan acilir, vazgecilir', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = _PencereApi()..odemesiz = true;
      await ekraniAc(tester, api, onClose: () {}, boyut: const Size(1024, 768), anaRenk: '#000000');
      Future<void> bekle() async {
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 60));
        }
      }
      await tester.ensureVisible(find.text('Adisyon İptal').first);
      await tester.pump();
      await tester.tap(find.text('Adisyon İptal').first);
      await bekle();
      expect(find.text('Adisyon İptal Sebebi'), findsOneWidget);
      expect(find.text('Ödeme Alınmış — İptal Edilemez'), findsNothing);
      if (gercekYaziTipi) expect(tester.takeException(), isNull, reason: 'Adisyon Iptal penceresinde tasma');
      await tester.tap(find.text('Vazgeç').last);
      await bekle();
      expect(find.text('Adisyon İptal Sebebi'), findsNothing);
      expect(api.cagrilar.where((c) => c.toString().contains('voidTicket')), isEmpty, reason: api.cagrilar.toString());
    });

    // 14 Ara 2026 (Mustafa: "ekranlara gore responsive degil" — Green Chef kasasinda gorselli kartta ad
    // gorunmuyordu, Parcali Odemede "Spagetti Romano" harf harf kiriliyordu).
    // Kart: urun paneli = pencere - 720 (sabit yan paneller); 800 px'te panel ~80 px oldugundan kart testi
    // 1024 / 1280 genislikte (Fable 14 Ara). Parcali Odeme 800x600'de de denenir.
    for (final d in const [(Size(1024, 768), 1.0), (Size(1024, 768), 1.3), (Size(1280, 800), 1.25)]) {
      testWidgets('gorselli kart ${d.$1.width.toInt()}x${d.$1.height.toInt()} yazi x${d.$2}: ad en az bir satir gorunur, tasma yok', (tester) async {
        SharedPreferences.setMockInitialValues({});
        final api = SahteApi();
        for (final u in api.urunler) {
          u['image'] = 'u${u['id']}.png';
        }
        await ekraniAc(tester, api, onClose: () {}, gorselli: true, boyut: d.$1, yaziOlcek: d.$2);
        final adKutusu = tester.getSize(find.text('Mercimek'));
        expect(adKutusu.height, greaterThanOrEqualTo(14 * d.$2 * 1.15 - 0.5), reason: 'ad ezilmis: $adKutusu');
        // fiyat da kartin icinde ve adin ALTINDA
        final kart = tester.getRect(find.ancestor(of: find.text('Mercimek'), matching: find.byType(InkWell)).first);
        final ad = tester.getRect(find.text('Mercimek'));
        expect(kart.contains(ad.topLeft) && kart.bottom >= ad.bottom, isTrue, reason: 'kart $kart ad $ad');
        expect(ad.width, greaterThan(30), reason: 'ad: $ad');
        final fiyat = tester.getRect(find.text('100 TL'));
        expect(fiyat.top, greaterThanOrEqualTo(ad.bottom - 0.5), reason: 'fiyat adin altinda degil: ad $ad fiyat $fiyat');
        expect(fiyat.bottom, lessThanOrEqualTo(kart.bottom + 0.5), reason: 'fiyat kartin disinda: kart $kart fiyat $fiyat');
        expect(fiyat.height, greaterThanOrEqualTo(16 * d.$2), reason: 'fiyat ezilmis: $fiyat');
        if (gercekYaziTipi) expect(tester.takeException(), isNull);
      });

    }
    for (final d in const [(Size(1024, 768), 1.0), (Size(1024, 768), 1.3), (Size(800, 600), 1.25)]) {
      testWidgets('Parcali Odeme ${d.$1.width.toInt()}x${d.$1.height.toInt()} yazi x${d.$2}: uzun ad harf harf kirilmaz, Bol ve rozet gorunur', (tester) async {
        SharedPreferences.setMockInitialValues({});
        final api = _PencereApi()..tekAdet = true..ilkAd = 'Spagetti Romano';
        await ekraniAc(tester, api, onClose: () {}, boyut: d.$1, yaziOlcek: d.$2);
        await tester.tap(find.text('Parçalı Ödeme'));
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 60));
        }
        final ad = tester.getSize(find.text('Spagetti Romano').last); // arkada adisyon panelinde de var; ustteki pencere
        // en fazla 2 satir (eskiden 4 satira, hece hece kiriliyordu) ve en az ~"Spagetti" kadar genis
        expect(ad.height, lessThanOrEqualTo(16 * d.$2 * 1.5 * 2 + 1), reason: 'ad: $ad'); // satir yuksekligi ~1.45
        expect(ad.width, greaterThanOrEqualTo(16 * d.$2 * 4), reason: 'ad: $ad');
        expect(find.text('Böl'), findsOneWidget);
        expect(find.text('ÖDENMEDİ'), findsOneWidget);
        // fiyat satirin SAG tarafinda (secimden once ve sonra; secilince ODENMEDI rozeti kalkar)
        Finder satirF() => find.ancestor(of: find.text('Spagetti Romano').last, matching: find.byType(InkWell)).first;
        Rect satir() => tester.getRect(satirF());
        Rect fiyat() => tester.getRect(find.descendant(of: satirF(), matching: find.text('300.00 TL')));
        expect(satir().right - fiyat().right, lessThan(40), reason: 'satir ${satir()} fiyat ${fiyat()}');
        expect(api.cagrilar.where((c) => c.toString().contains('payItems') || c.toString().contains('closeTicket')), isEmpty);
        if (gercekYaziTipi) expect(tester.takeException(), isNull);
      });

      testWidgets('Parcali Odeme ${d.$1.width.toInt()}x${d.$1.height.toInt()} yazi x${d.$2}: Bol\'suz satir SECILINCE fiyat saga yasli kalir', (tester) async {
        SharedPreferences.setMockInitialValues({});
        final api = _PencereApi()..ilkAd = 'Spagetti Romano'; // 2 adet: Bol yok, secilince rozet de kalkar -> alt satirda yalniz fiyat
        await ekraniAc(tester, api, onClose: () {}, boyut: d.$1, yaziOlcek: d.$2);
        await tester.tap(find.text('Parçalı Ödeme'));
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 60));
        }
        Finder satirF() => find.ancestor(of: find.text('Spagetti Romano').last, matching: find.byType(InkWell)).first;
        Rect fiyat() => tester.getRect(find.descendant(of: satirF(), matching: find.text('600.00 TL')));
        await tester.tap(find.text('Spagetti Romano').last);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('ÖDENMEDİ'), findsNothing);
        final s = tester.getRect(satirF());
        expect(s.right - fiyat().right, lessThan(40), reason: 'secili: satir $s fiyat ${fiyat()}');
        expect(api.cagrilar.where((c) => c.toString().contains('payItems') || c.toString().contains('closeTicket')), isEmpty);
        if (gercekYaziTipi) expect(tester.takeException(), isNull);
      });
    }

    testWidgets('14 Ara: 1366x768 genis ekranda kart yukseklikleri ve tek satirlik Parcali Odeme satiri ESKISIYLE AYNI', (tester) async {
      SharedPreferences.setMockInitialValues({});
      // gorselsiz kart: eski oran 1.5
      await ekraniAc(tester, SahteApi(), onClose: () {});
      final k1 = tester.getSize(find.ancestor(of: find.text('Mercimek'), matching: find.byType(InkWell)).first);
      expect((k1.height - k1.width / 1.5).abs(), lessThan(1.0), reason: 'gorselsiz $k1');
      await tester.pumpWidget(const SizedBox());
      // gorselli kart: eski oran 0.85
      final api = SahteApi();
      for (final u in api.urunler) {
        u['image'] = 'u${u['id']}.png';
      }
      await ekraniAc(tester, api, onClose: () {}, gorselli: true);
      final k2 = tester.getSize(find.ancestor(of: find.text('Mercimek'), matching: find.byType(InkWell)).first);
      expect((k2.height - k2.width / 0.85).abs(), lessThan(1.0), reason: 'gorselli $k2');
      await tester.pumpWidget(const SizedBox());
      // Parcali Odeme: Bol, rozet ve fiyat adla AYNI satirda
      final api2 = _PencereApi()..tekAdet = true..ilkAd = 'Spagetti Romano';
      await ekraniAc(tester, api2, onClose: () {});
      await tester.tap(find.text('Parçalı Ödeme'));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 60));
      }
      final ad = tester.getRect(find.text('Spagetti Romano').last);
      final bol = tester.getRect(find.text('Böl'));
      expect((ad.center.dy - bol.center.dy).abs(), lessThan(4), reason: 'ad $ad bol $bol');
      expect(bol.left, greaterThan(ad.right), reason: 'ad $ad bol $bol');
      if (gercekYaziTipi) expect(tester.takeException(), isNull);
    });

    testWidgets('Bol penceresi: 1 adetlik satirda acilir, tasma yok, vazgecince bolme cagrilmaz', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = _PencereApi()..tekAdet = true;
      await ekraniAc(tester, api, onClose: () {}, boyut: const Size(1024, 768), anaRenk: '#000000');
      Future<void> bekle() async {
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 60));
        }
      }
      await tester.tap(find.text('Parçalı Ödeme'));
      await bekle();
      await tester.tap(find.text('Böl'));
      await bekle();
      expect(find.text('Böl: Kofte'), findsOneWidget);
      expect(find.textContaining('Satır tutarı: 300'), findsOneWidget);
      expect(find.text("2'ye böl"), findsOneWidget);
      expect(find.text('Tutarlarla Böl'), findsOneWidget);
      if (gercekYaziTipi) expect(tester.takeException(), isNull);
      await tester.tap(find.text('Vazgeç'));
      await bekle();
      expect(find.text('Tutarlarla Böl'), findsNothing);
      expect(find.text('Tümünü Seç'), findsOneWidget); // Parcali Odeme hala acik
      expect(api.cagrilar.where((c) => c.toString().contains('split') || c.toString().contains('payItems')), isEmpty, reason: api.cagrilar.toString());
    });
  });
}

class _PencereApi extends _KalemliApi {
  bool tekAdet = false;
  String? ilkAd; // 14 Ara 2026: dar satir testi icin uzun urun adi
  bool odemesiz = false; // 23 Ara 2026: odenmis kalem iptal kilidi testi — true ise hicbir kalem odenmis degil
  @override
  Future<Map<String, dynamic>?> getTableTicket(int tableId) async {
    final t = await super.getTableTicket(tableId);
    if (odemesiz) {
      for (final k in ((t!['ticket'] as Map)['items'] as List)) {
        (k as Map).remove('payment_status');
        k.remove('payment_method');
      }
    }
    if (tekAdet) ((t!['ticket'] as Map)['items'] as List)[0]['quantity'] = 1;
    if (ilkAd != null) ((t!['ticket'] as Map)['items'] as List)[0]['product_name'] = ilkAd;
    return t;
  }

  @override
  Future<List<dynamic>> getCancelReasons() async => <dynamic>[
        <String, dynamic>{'id': 1, 'reason': 'Musteri vazgecti'},
        <String, dynamic>{'id': 2, 'reason': 'Yanlis siparis girildi'},
      ];
  @override
  Future<List<Map<String, dynamic>>> getIkramReasons() async => <Map<String, dynamic>>[
        <String, dynamic>{'id': 1, 'reason': 'Misafir'},
      ];
  @override
  Future<bool> isIkramReasonRequired() async => true;
}

class _KalemliApi extends SahteApi {
  @override
  Future<Map<String, dynamic>?> getTableTicket(int tableId) async => <String, dynamic>{
        'ticket': <String, dynamic>{
          'id': 5,
          'status': 'open',
          'items': <dynamic>[
            <String, dynamic>{'id': 901, 'product_id': 21, 'product_name': 'Kofte', 'quantity': 2, 'unit_price': 300, 'status': 'active', 'printed': 1},
            <String, dynamic>{'id': 902, 'product_id': 21, 'product_name': 'Kofte', 'quantity': 1, 'unit_price': 300, 'status': 'active', 'printed': 0, 'payment_status': 'paid', 'payment_method': 'cash', 'added_by_name': 'Cok Uzun Isimli Garson Adi', 'created_at': '2026-12-13T12:00:00Z', 'notes': 'az pismis'},
            <String, dynamic>{'id': 903, 'product_id': 21, 'product_name': 'Kofte', 'quantity': 5, 'unit_price': 300, 'status': 'cancelled', 'printed': 1},
          ],
        },
      };
}
