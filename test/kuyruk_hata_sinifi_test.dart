// 13 Ara 2026 denetim Y1 (Fable duzeltmesi): yalniz "istek sunucuya hic ulasmadi" bedava; sonucu belirsiz
// hatalar (yanit zaman asimi, 5xx...) ESKISI GIBI sayilir (mukerrer kalem / zehirli kayit kilidi olmasin).
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncresto_pos/services/kuyruk_hata_sinifi.dart';

DioException _d(DioExceptionType t, {int? sc, Object? err}) {
  final ro = RequestOptions(path: '/x');
  return DioException(
    requestOptions: ro,
    type: t,
    error: err,
    response: sc == null ? null : Response(requestOptions: ro, statusCode: sc),
  );
}

void main() {
  test('baglanti kurulamadi -> gecici (bedava)', () {
    expect(kuyrukHatasiGeciciMi(_d(DioExceptionType.connectionTimeout)), isTrue);
    expect(kuyrukHatasiGeciciMi(_d(DioExceptionType.connectionError)), isTrue);
    expect(kuyrukHatasiGeciciMi(_d(DioExceptionType.unknown, err: const SocketException('x'))), isTrue);
    expect(kuyrukHatasiGeciciMi(const SocketException('x')), isTrue);
  });
  test('sonucu belirsiz -> SAYILIR (mukerrer / zehirli kayit korumasi)', () {
    expect(kuyrukHatasiGeciciMi(_d(DioExceptionType.receiveTimeout)), isFalse);
    expect(kuyrukHatasiGeciciMi(_d(DioExceptionType.sendTimeout)), isFalse);
    for (final sc in [500, 502, 503, 504, 408, 429, 400, 404, 409]) {
      expect(kuyrukHatasiGeciciMi(_d(DioExceptionType.badResponse, sc: sc)), isFalse, reason: '$sc');
    }
    // yanit varsa tur ne olursa olsun bedava degil
    expect(kuyrukHatasiGeciciMi(_d(DioExceptionType.connectionError, sc: 502)), isFalse);
    expect(kuyrukHatasiGeciciMi(_d(DioExceptionType.unknown, err: Exception('x'))), isFalse);
    expect(kuyrukHatasiGeciciMi(const FormatException('x')), isFalse);
  });
  test('sync_service: istisna yollarinin hepsi _hataIsle uzerinden; tur yalniz ulasilamazsa kesilir', () {
    final s = File('lib/services/sync_service.dart').readAsStringSync().replaceAll('\r\n', '\n');
    expect(RegExp(r'markSyncFailed\(syncId, e\.toString\(\)\)').allMatches(s).length, 1);
    expect(RegExp(r'await _hataIsle\(syncId, e\);').allMatches(s).length, 9); // 21 Ara 2026: + pay_items / split_items oynatma
    expect(RegExp(r'if \(_geciciHataBuTur\) break;').allMatches(s).length, 2);
    expect(s.contains("markSyncFailed(syncId, 'add_item success!=true')"), isTrue);
    expect(s.contains('suruyorUrunKaydiSayaci() > 0'), isTrue);
  });
  test('pay_items: yanitli 5xx -> ilk 5xx\'ten itibaren 30 dk deneme hakki yemez, tur kesilmez', () {
    final s = File('lib/services/sync_service.dart').readAsStringSync().replaceAll('\r\n', '\n');
    expect(s.contains('if (sc != null && sc >= 500 && sc <= 599) {'), isTrue);
    expect(s.contains("static const _ilk5xxEtiketi = 'GECICI5XX@';"), isTrue);
    expect(s.contains('DateTime.now().difference(ilk).inMinutes < 30'), isTrue);
    // siniflandirma DAR kalir: yanitli 503 genel olarak bedava degil
    expect(kuyrukHatasiGeciciMi(_d(DioExceptionType.badResponse, sc: 503)), isFalse);
  });
}
