// 13 Ara 2026 (Mustafa): masa kartinda "Kasa: Web-3f9a..." kimseye bir sey anlatmiyordu.
// Gosterim: "Web - <garson>" (Web POS), "<kasa adi> - <garson>" (Salon - Ali). Yalniz GORUNTU:
// opened_by_device degeri (hizli satis "baska kasa" korumasi, sahiplik devri) DEGISMEZ.

/// Masayi acan icin kisa etiket. [cihaz] = opened_by_device, [garson] = adisyonu acan garson.
/// Ikisi de bossa null (satir cizilmez).
String? masaAcanEtiketi(String? cihaz, String? garson) {
  var c = (cihaz ?? '').trim();
  final g = (garson ?? '').trim();
  if (c.toLowerCase().startsWith('web-') || c.toLowerCase() == 'web') c = 'Web';
  if (c.isNotEmpty && g.isNotEmpty) return '$c - $g';
  if (g.isNotEmpty) return g;
  if (c.isNotEmpty) return c;
  return null;
}
