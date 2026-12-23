import 'package:basic_utils/basic_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/models.dart';
import 'package:tv_remote/services/android_tv_remote.dart';

List<int> _unsigned(BigInt v) {
  var hex = v.toRadixString(16);
  if (hex.length.isOdd) hex = '0$hex';
  return [for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];
}

void main() {
  test('Android TV certificate: the key read from the certificate matches the private key', () {
    final (cert, key) = AndroidTvRemote.newCertificate();
    expect(cert, contains('BEGIN CERTIFICATE'));
    final parsed = AndroidTvRemote.rsaKeyOfPem(cert);
    expect(parsed, isNotNull);
    final priv = CryptoUtils.rsaPrivateKeyFromPem(key);
    expect(parsed!.$1, _unsigned(priv.modulus!));
    expect(parsed.$2, _unsigned(priv.publicExponent!));
    expect(parsed.$1.length, 256); // 2048-bit modulus, no sign byte
  });

  test('Saved TVs from before multi-brand support load as Samsung', () {
    final tv = SavedTv.fromJson({'ip': '10.0.0.5', 'token': 't', 'port': 8002, 'name': 'TV'});
    expect(tv!.brand, TvBrand.samsung);
    expect(tv.extra, isEmpty);
  });

  test('Saved TVs keep their brand and pairing data', () {
    const tv = SavedTv(
        ip: '10.0.0.6',
        token: '',
        port: 6466,
        name: 'Living room',
        brand: TvBrand.androidTv,
        extra: {'cert': 'c', 'key': 'k'});
    final back = SavedTv.fromJson(tv.toJson())!;
    expect(back.brand, TvBrand.androidTv);
    expect(back.extra, {'cert': 'c', 'key': 'k'});
    expect(back.port, 6466);
  });
}
