import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';

/// Signed JWTs for the store APIs: Google Play (a service account, RS256)
/// and App Store Connect (an API key, ES256). Keys are PKCS#8 PEM text read
/// from the vault; nothing is cached.

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

String _segment(Map<String, Object?> j) => _b64(utf8.encode(jsonEncode(j)));

/// The DER bytes inside a `-----BEGIN … PRIVATE KEY-----` block.
Uint8List pemBody(String pem) {
  final lines = pem
      .replaceAll(r'\n', '\n')
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty && !l.startsWith('-----'));
  return base64.decode(lines.join());
}

/// The inner key of a PKCS#8 `PrivateKeyInfo`, and its algorithm parameters.
(Uint8List key, ASN1Object? params) _pkcs8(String pem) {
  final info = ASN1Parser(pemBody(pem)).nextObject() as ASN1Sequence;
  final alg = info.elements![1] as ASN1Sequence;
  final key = info.elements![2] as ASN1OctetString;
  return (key.valueBytes!, alg.elements!.length > 1 ? alg.elements![1] : null);
}

RSAPrivateKey _rsaKey(String pem) {
  final (der, _) = _pkcs8(pem);
  final seq = ASN1Parser(der).nextObject() as ASN1Sequence;
  BigInt n(int i) => (seq.elements![i] as ASN1Integer).integer!;
  return RSAPrivateKey(n(1), n(3), n(4), n(5));
}

ECPrivateKey _ecKey(String pem) {
  final (der, _) = _pkcs8(pem);
  final seq = ASN1Parser(der).nextObject() as ASN1Sequence;
  final d = (seq.elements![1] as ASN1OctetString).valueBytes!;
  return ECPrivateKey(_bigInt(d), ECCurve_secp256r1());
}

BigInt _bigInt(List<int> bytes) => bytes.fold(BigInt.zero, (v, b) => (v << 8) | BigInt.from(b));

Uint8List _fixed(BigInt v, int length) {
  final out = Uint8List(length);
  var x = v;
  for (var i = length - 1; i >= 0; i--) {
    out[i] = (x & BigInt.from(0xff)).toInt();
    x >>= 8;
  }
  return out;
}

/// An RS256 JWT signed with [pkcs8Pem] (a Google service account's
/// `private_key`).
String rs256Jwt(Map<String, Object?> claims, String pkcs8Pem, {String? keyId}) {
  final input = '${_segment({'alg': 'RS256', 'typ': 'JWT', 'kid': ?keyId})}.${_segment(claims)}';
  final signer = Signer('SHA-256/RSA')..init(true, PrivateKeyParameter<RSAPrivateKey>(_rsaKey(pkcs8Pem)));
  final sig = signer.generateSignature(Uint8List.fromList(utf8.encode(input))) as RSASignature;
  return '$input.${_b64(sig.bytes)}';
}

/// An ES256 JWT signed with [pkcs8Pem] (an App Store Connect `.p8` key).
String es256Jwt(Map<String, Object?> claims, String pkcs8Pem, {required String keyId}) {
  final input = '${_segment({'alg': 'ES256', 'kid': keyId, 'typ': 'JWT'})}.${_segment(claims)}';
  // Deterministic ECDSA (RFC 6979): no random source needed.
  final signer = Signer('SHA-256/DET-ECDSA')..init(true, PrivateKeyParameter<ECPrivateKey>(_ecKey(pkcs8Pem)));
  final sig = signer.generateSignature(Uint8List.fromList(utf8.encode(input))) as ECSignature;
  return '$input.${_b64([..._fixed(sig.r, 32), ..._fixed(sig.s, 32)])}';
}
