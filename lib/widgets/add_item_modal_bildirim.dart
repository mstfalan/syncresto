// 13 Ara 2026 (Mustafa) — SATIS EKRANI BILDIRIM CUBUGU: alttaki bildirimler (hata / basari / uyari)
// eskiden tum genislige yayilip adisyonun TOPLAM alanini kapatiyordu. Artik cubuk yalniz URUN LISTESI
// alaninda gorunur (solda kategoriler, sagda adisyon + islem paneli ACIK kalir).
// Satis ekranindaki ve ondan acilan pencerelerdeki TUM bildirimler buradan gecer (tek gorunum).
// add_item_modal.dart'in PARCASI. Yalniz gorsel: hicbir is akisini degistirmez.
part of 'add_item_modal.dart';

// Panel genislikleri (ekran yerlesimi ile bildirim kenar bosluklari AYNI sayilari kullanir).
const double _kKategoriPanelGen = 200;
const double _kAdisyonPanelGen = 280;
const double _kIslemPanelGen = 240;

/// Ust basliktaki TUM kontrollerin (arama, barkod alani, Duzenle/Varsayilan/Bitti, kapat) ortak yuksekligi:
/// hepsi ayni boyda ve ayni hizada dursun. Tek yerden ayarlanir.
const double _kBaslikKontrolYuk = 52;

/// Bildirim cubugunun kenar bosluklari: urun listesi alanina oturur. Pencere cok darsa (urun alani
/// 240 px'ten kucuk kalirsa) cubuk okunabilsin diye tam genislige (kenarlardan 10 px) doner.
EdgeInsets posBildirimKenarlari(double? ekranGen) {
  const bosluk = 10.0;
  if (ekranGen == null || !ekranGen.isFinite) return const EdgeInsets.fromLTRB(bosluk, 0, bosluk, bosluk);
  final sol = _kKategoriPanelGen + bosluk;
  final sag = _kAdisyonPanelGen + _kIslemPanelGen + bosluk;
  if (ekranGen - sol - sag < 240) return const EdgeInsets.fromLTRB(bosluk, 0, bosluk, bosluk);
  return EdgeInsets.fromLTRB(sol, 0, sag, bosluk);
}

SnackBar _posBildirimCubugu(double? ekranGen, String metin, Color? renk, {Duration? sure}) {
  return SnackBar(
    content: Text(metin),
    backgroundColor: renk,
    behavior: SnackBarBehavior.floating,
    margin: posBildirimKenarlari(ekranGen),
    duration: sure ?? const Duration(seconds: 4), // SnackBar varsayilani ile ayni
  );
}

/// Bildirimi gosterir. [context] gecersizse / ScaffoldMessenger yoksa istisna ATAR (cagiranlar eskisi gibi
/// kendi try/catch + overlay yedegini kullanir).
void _posBildirimGoster(BuildContext context, String metin, Color? renk, {Duration? sure}) {
  final gen = MediaQuery.maybeOf(context)?.size.width;
  ScaffoldMessenger.of(context).showSnackBar(_posBildirimCubugu(gen, metin, renk, sure: sure));
}

/// Onceden alinmis ScaffoldMessenger ile (ekran yeniden kurulmus olabilir) bildirim.
void _posBildirimMesajciyla(ScaffoldMessengerState? mesajci, String metin, Color? renk) {
  if (mesajci == null || !mesajci.mounted) return;
  final gen = MediaQuery.maybeOf(mesajci.context)?.size.width;
  mesajci.showSnackBar(_posBildirimCubugu(gen, metin, renk));
}
