// 23 Ara 2026 — CEVRIMDISI SATIS = SATILDIGI AN (is kurali): internet yokken yapilan satis sunucuya ULASTIGI gune degil
// SATILDIGI gune/saate yazilir. Kasa, kuyruk oynatma isteklerine iki alan ekler:
//   event_at : islemin kasada yapildigi an (sync_queue.created_at — kayit kuyruga girerken yazilir, sonradan degismez)
//   sent_at  : BU HTTP denemesinin gonderildigi an (her denemede yeniden hesaplanir)
// Ikisi de AYNI cihaz saatinden, UTC ve sonu 'Z'. Sunucu mutlak saate degil ikisinin FARKINA (islemin yasi) bakar ve
// kendi saatinden geriye sayar -> kasanin saati yanlis olsa da (3 saat ileri/geri) dogru ana yazilir. Sunucu kurallari:
// routes/pos/panel-direct/_olayZamani.js (yalniz is_offline; gelecek yok; en cok 72 saat geri; reddedilen zaman satisi
// reddetmez, sunucu saati yazilir). Eski sunucu bu alanlari yok sayar.

/// [kuyrukZamani]: sync_queue.created_at (yerel saat, ofsetsiz ISO-8601 metin). Cozulemezse BOS harita doner
/// (istek eskisi gibi gider, sunucu kendi saatini yazar).
Map<String, dynamic> olayZamaniAlanlari(Object? kuyrukZamani, {DateTime? simdi}) {
  if (kuyrukZamani == null) return const <String, dynamic>{};
  final olay = DateTime.tryParse(kuyrukZamani.toString().trim());
  if (olay == null) return const <String, dynamic>{};
  final gonderim = (simdi ?? DateTime.now()).toUtc();
  return <String, dynamic>{
    'event_at': olay.toUtc().toIso8601String(),
    'sent_at': gonderim.toIso8601String(),
  };
}
