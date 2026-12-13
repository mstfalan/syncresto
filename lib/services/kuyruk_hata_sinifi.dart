// 13 Ara 2026 denetim (Y1): cevrimdisi kuyrukta "istek SUNUCUYA HIC ULASMADI" hatalari deneme hakki yemez.
// Eskiden kararsiz hatta (baglanti kurulamadi) ~30 sn'de butun cevrimdisi satis "kalici hata"ya dusuyor,
// "Tumunu Temizle" ile ciro kayboluyordu.
//
// BILINCLI DAR TANIM (Fable denetimi 13 Ara): yalniz istegin sunucuya GITMEDIGI KESIN olan durumlar.
// Yanit zaman asimi / gonderim zaman asimi / 5xx / 408 / 429 "sonucu belirsiz"dir: sunucu kaydi yazmis
// olabilir (idempotency yok -> her tekrar mukerrer kalem) ya da kayit her seferinde 500 alan "zehirli"
// kayit olabilir (bedava sayilirsa kuyrugu sonsuza kilitler). Bunlar ESKISI GIBI sayilir (3'te failed).
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

/// Istek sunucuya hic ulasmadi mi (baglanti kurulamadi)? true ise deneme hakki yemez ve tur kesilir.
bool kuyrukHatasiGeciciMi(Object e) {
  if (e is SocketException) return true;
  if (e is DioException) {
    if (e.response != null) return false; // sunucu yanit verdi -> istek ulasti
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.connectionError:
        return true;
      case DioExceptionType.unknown:
        return e.error is SocketException;
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.badResponse:
      case DioExceptionType.cancel:
      case DioExceptionType.badCertificate:
        return false;
    }
  }
  return false;
}

/// 13 Ara 2026 denetim (K2, Fable 5): ApiService'te kaydi SUREN (henuz kuyruga da sunucuya da yazilmamis)
/// urun ekleme sayisi. sync_service kuyruktaki kapanisi/iptali bu sayi > 0 iken gondermez (kalem sonra
/// kapali adisyona dusmesin). ApiService kurulurken baglar; bagli degilse 0.
int Function() suruyorUrunKaydiSayaci = () => 0;
