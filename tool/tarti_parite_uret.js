// Fixture ureteci: Web POS pos-tarti.js ve sunucu tickets.js icindeki GERCEK fonksiyonlari
// kaynak metinden keserek calistirir (elle kopya YOK). Cikti: test/fixtures/tarti_parite.json
const fs = require('fs');
const [,, posTarti, tickets, cikti] = process.argv;
function kes(src, ad) {
  const i = src.indexOf('function ' + ad + '(');
  if (i < 0) throw new Error('yok: ' + ad);
  let j = src.indexOf('{', i), d = 0;
  for (;; j++) { if (src[j] === '{') d++; else if (src[j] === '}') { d--; if (d === 0) break; } }
  return src.slice(i, j + 1);
}
const pt = fs.readFileSync(posTarti, 'utf8'), tk = fs.readFileSync(tickets, 'utf8');
const govde = ['num', 'tl', 'truthy', 'bazFiyat', 'gerekli', 'elleCoz', 'eanGecerli', 'temizle', 'anahtar', 'gs1Gtin', 'adaylar', 'coz']
  .map(a => { try { return kes(pt, a); } catch (e) { if (a === 'num') return 'function num(v){var n=parseFloat(v);return isFinite(n)?n:0;}'; throw e; } }).join('\n');
const numKaynak = (() => { try { return kes(pt, 'num'); } catch (_) { return null; } })();
const M = new Function('LISTE', 'TARTI', 'var tarti = TARTI; var ELLE_MAX = 50; function urunler(){return LISTE;}\n' + govde +
  '\nreturn { bazFiyat, gerekli, elleCoz, eanGecerli, temizle, anahtar, gs1Gtin, coz, tl };');
const _tartiKalemi = new Function(kes(tk, '_tartiKalemi') + '\nreturn _tartiKalemi;')();

function ean(on12) { let t = 0; for (let i = 0; i < 12; i++) t += parseInt(on12[i], 10) * (i % 2 === 0 ? 1 : 3); return on12 + ((10 - (t % 10)) % 10); }
const urunler = [
  { id: 1, name: 'Kuşgözü Baklava', price: '1800.00', restaurant_price: null, is_weighable: true, weigh_unit_name: 'Kg', weigh_sub_name: 'g', weigh_factor: 1000, scale_plu: '1007', weigh_manual: true, barcode: null, variants: [] },
  { id: 2, name: 'Fıstıklı Sarma', price: '1700.00', restaurant_price: '1750.50', is_weighable: 1, weigh_unit_name: 'Kg', weigh_sub_name: 'g', weigh_factor: '1000', scale_plu: 25, weigh_manual: 0, barcode: '8690000000017', variants: [] },
  { id: 3, name: 'Kumaş', price: 333.33, restaurant_price: 0, is_weighable: true, weigh_unit_name: 'm', weigh_sub_name: 'cm', weigh_factor: 100, scale_plu: '00300', weigh_manual: true, variants: [] },
  { id: 4, name: 'Tane Ürün', price: '7.77', restaurant_price: '', is_weighable: true, weigh_unit_name: 'Düzine', weigh_sub_name: 'adet', weigh_factor: 12, scale_plu: null, weigh_manual: true, variants: [] },
  { id: 5, name: 'Ayran', price: '45.00', restaurant_price: null, is_weighable: false, weigh_factor: null, barcode: '012345678905', variants: [{ id: 51, name: 'Büyük', barcode: '8691111111116' }, { id: 52, name: 'Küçük', barcode: 'AYR-K' }] },
  { id: 6, name: 'Ton', price: '12345.67', restaurant_price: null, is_weighable: true, weigh_unit_name: 't', weigh_sub_name: 'g', weigh_factor: 1000000, scale_plu: '77', weigh_manual: true, variants: [] },
  { id: 7, name: 'Bedava', price: '0', restaurant_price: null, is_weighable: true, weigh_unit_name: 'Kg', weigh_sub_name: 'g', weigh_factor: 1000, scale_plu: '9', weigh_manual: true, variants: [] },
  { id: 8, name: 'Tartısız PLU', price: '10', is_weighable: false, weigh_factor: 1000, scale_plu: '8', variants: [] },
];
const ayarlar = [{ prefixes: ['27'], plu_len: 5, amount_len: 5 }, { prefixes: ['28', '29'], plu_len: 4, amount_len: 6 }, { prefixes: ['21'], plu_len: 6, amount_len: 4 }];
const out = { uretim: 'tarti_parite_uret.js', urunler, ayarlar, elle: [], notlar: [], barkod: [], baz: [], gerekli: [] };

// elleCoz: sabit + rastgele (tohumlu)
let tohum = 20261129; const rnd = () => (tohum = (tohum * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff;
const sabit = ['', ' ', '0', '1', '750', '1234', '50000', '50001', '999999999', '1234567890', '12,5', '0,750', '0.75', '0,0005', '1,2345678', '1 250', 'abc', '-5', '1.500,50', '1500', '1500,5', '1500,50', '1500,505', '0,01', '0,05', '9999999', '9999999,99', '12345678', ',5', '5,'];
const bazlar = [1800, 1750.5, 333.33, 7.77, 12345.67, 0, 0.01, 99.99, 649.9];
const carpanlar = [1000, 100, 12, 1000000, 1];
for (const mod of ['alt', 'ana', 'tl']) for (const f of carpanlar) for (const b of bazlar) {
  const girdiler = sabit.slice();
  for (let i = 0; i < 25; i++) {
    const r = rnd();
    girdiler.push(mod === 'tl' ? (rnd() * (r < .2 ? 5 : 20000)).toFixed(r < .5 ? 2 : 0).replace('.', rnd() < .5 ? ',' : '.')
      : mod === 'alt' ? String(Math.floor(rnd() * 60000 * (f / 1000 || 1)))
      : (rnd() * 55).toFixed(Math.floor(rnd() * 5)).replace('.', rnd() < .5 ? ',' : '.'));
  }
  for (const g of girdiler) out.elle.push({ ham: g, mod, factor: f, baz: b, sonuc: M([], null).elleCoz(g, mod, f, b) });
}
// fiyat + not (sunucu _tartiKalemi)
for (const u of urunler.filter(x => M([], null).gerekli(x))) {
  const f = parseInt(u.weigh_factor, 10);
  const mikt = [1, 2, 5, 7, 33, 100, 250, 277, 294, 333, 500, 750, 780, 999, 1000, 1001, 1234, 2500, 12345, 49999, 50000];
  for (let i = 0; i < 40; i++) mikt.push(1 + Math.floor(rnd() * 50 * f));
  for (const m of mikt) for (const not of [null, '', '  ', 'az pişmiş', ' paket | iki kutu ']) {
    const k = _tartiKalemi(u, m, not);
    out.notlar.push({ urun: u.id, miktar: m, userNote: not, unitPrice: k.unitPrice, notes: k.notes });
  }
}
for (const u of urunler) { out.baz.push({ urun: u.id, baz: M([], null).bazFiyat(u) }); out.gerekli.push({ urun: u.id, gerekli: M([], null).gerekli(u) }); }
// barkod
const kodlar = ['', '  ', '8690000000017', '08690000000017', '869000000001', '012345678905', '0012345678905', '00012345678905', '12345678905',
  '8691111111116', 'AYR-K', 'ayr-k', ']C18690000000017', '\x1d8690000000017\r', '(01)08690000000017(17)270101', '0108690000000017172701', 'https://x.tr/01/08690000000017/10/AB', 'https://x.tr/01/08691111111116?x=1',
  ean('270100700500'), ean('270100700000'), ean('270002501234'), ean('270030000150'), ean('270007700001'), ean('270000900100'), ean('270000800100'), ean('279999900100'),
  ean('281007000500'), ean('290025012345'), ean('210010070500'), ean('210000250075'), '2701007005009', '270100700500', 'XYZ', '0000000000000', ean('260100700500')];
for (const a of [null].concat(ayarlar)) for (const k of kodlar) {
  const r = M(urunler, a).coz(k);
  out.barkod.push({ kod: k, ayar: a, sonuc: r ? { tip: r.tip, urun: r.urun ? r.urun.id : null, varyant: r.varyant ? r.varyant.id : null, miktar: r.miktar === undefined ? null : r.miktar, plu: r.plu === undefined ? null : r.plu } : null });
}
out.yardimci = kodlar.map(k => ({ kod: k, temiz: M([], null).temizle(k), anahtar: M([], null).anahtar(k), gtin: M([], null).gs1Gtin(M([], null).temizle(k)), ean: M([], null).eanGecerli(k) }));
out.tl = [0, 0.5, 1, 12.345, 999.99, 1000, 1234.5, 1234567.891, 12345.67].map(n => ({ n, s: M([], null).tl(n) }));
fs.writeFileSync(cikti, JSON.stringify(out));
console.log('elle', out.elle.length, 'not', out.notlar.length, 'barkod', out.barkod.length, 'num kaynakta:', !!numKaynak);
