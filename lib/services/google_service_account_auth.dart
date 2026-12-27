import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// Parsed credentials from a Google Cloud Service Account JSON key file.
class GoogleServiceAccountCredentials {
  final String clientEmail;
  final String privateKeyPem;
  final String? projectId;
  final String? privateKeyId;
  final String tokenUri;

  const GoogleServiceAccountCredentials({
    required this.clientEmail,
    required this.privateKeyPem,
    this.projectId,
    this.privateKeyId,
    this.tokenUri = defaultTokenUri,
  });

  static const String defaultTokenUri = 'https://oauth2.googleapis.com/token';
  static const String cloudPlatformScope =
      'https://www.googleapis.com/auth/cloud-platform';

  /// Parses raw Service Account JSON text. Throws [FormatException] on invalid input.
  static GoogleServiceAccountCredentials parse(String rawJson) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Service Account JSON is empty.');
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (e) {
      throw FormatException('Invalid Service Account JSON: $e');
    }

    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'Service Account JSON must be a JSON object.',
      );
    }

    final clientEmail = (decoded['client_email'] as String? ?? '').trim();
    final privateKey = (decoded['private_key'] as String? ?? '').trim();
    final projectId = (decoded['project_id'] as String? ?? '').trim();
    final privateKeyId = (decoded['private_key_id'] as String? ?? '').trim();
    final tokenUri = (decoded['token_uri'] as String? ?? '').trim();

    if (clientEmail.isEmpty) {
      throw const FormatException(
        'Service Account JSON is missing "client_email".',
      );
    }
    if (privateKey.isEmpty) {
      throw const FormatException(
        'Service Account JSON is missing "private_key".',
      );
    }

    return GoogleServiceAccountCredentials(
      clientEmail: clientEmail,
      privateKeyPem: privateKey.replaceAll(r'\n', '\n'),
      projectId: projectId.isEmpty ? null : projectId,
      privateKeyId: privateKeyId.isEmpty ? null : privateKeyId,
      tokenUri: tokenUri.isEmpty ? defaultTokenUri : tokenUri,
    );
  }

  /// Safe parse helper for UI validation / auto-filling project_id.
  static GoogleServiceAccountCredentials? tryParse(String rawJson) {
    try {
      return parse(rawJson);
    } catch (_) {
      return null;
    }
  }
}

/// Parsed RSA private key parameters (supports PKCS#8 and PKCS#1 PEM).
class RsaPrivateKey {
  final BigInt modulus;
  final BigInt publicExponent;
  final BigInt privateExponent;
  final BigInt? prime1;
  final BigInt? prime2;
  final BigInt? exponent1;
  final BigInt? exponent2;
  final BigInt? coefficient;

  const RsaPrivateKey({
    required this.modulus,
    required this.publicExponent,
    required this.privateExponent,
    this.prime1,
    this.prime2,
    this.exponent1,
    this.exponent2,
    this.coefficient,
  });

  int get modulusByteLength => (modulus.bitLength + 7) ~/ 8;

  /// Parses an unencrypted PKCS#8 or PKCS#1 PEM private-key string.
  static RsaPrivateKey parsePem(String pem) {
    final normalized = pem.replaceAll(r'\n', '\n').trim();
    const pkcs1Header = 'BEGIN ' 'RSA ' 'PRIVATE KEY';
    const pkcs8Header = 'BEGIN ' 'PRIVATE KEY';
    final isPkcs1 = normalized.contains(pkcs1Header);
    final isPkcs8 = normalized.contains(pkcs8Header);
    if (!isPkcs1 && !isPkcs8) {
      throw const FormatException(
        'Unsupported private key PEM format (expected PKCS#8 or PKCS#1).',
      );
    }

    final base64Body = normalized
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty && !line.startsWith('-----'))
        .join();

    final Uint8List derBytes;
    try {
      derBytes = base64Decode(base64Body);
    } catch (e) {
      throw FormatException('Failed to base64-decode private key PEM: $e');
    }

    if (isPkcs1) {
      return _parsePkcs1Der(derBytes);
    }
    return _parsePkcs8Der(derBytes);
  }

  static RsaPrivateKey _parsePkcs8Der(Uint8List der) {
    final root = _Asn1Reader(der).readElement();
    if (root.tag != 0x30) {
      throw const FormatException('Invalid PKCS#8 DER: expected SEQUENCE.');
    }
    final inner = _Asn1Reader(root.value);
    inner.readElement(); // version (INTEGER)
    inner.readElement(); // privateKeyAlgorithm (SEQUENCE)
    final privateKeyOctet = inner.readElement();
    if (privateKeyOctet.tag != 0x04) {
      throw const FormatException(
        'Invalid PKCS#8 DER: expected OCTET STRING for privateKey.',
      );
    }
    return _parsePkcs1Der(privateKeyOctet.value);
  }

  static RsaPrivateKey _parsePkcs1Der(Uint8List der) {
    final root = _Asn1Reader(der).readElement();
    if (root.tag != 0x30) {
      throw const FormatException('Invalid PKCS#1 DER: expected SEQUENCE.');
    }
    final seq = _Asn1Reader(root.value);
    seq.readInteger(); // version
    final n = seq.readInteger();
    final e = seq.readInteger();
    final d = seq.readInteger();
    BigInt? p;
    BigInt? q;
    BigInt? dP;
    BigInt? dQ;
    BigInt? qInv;
    if (seq.hasMore) p = seq.readInteger();
    if (seq.hasMore) q = seq.readInteger();
    if (seq.hasMore) dP = seq.readInteger();
    if (seq.hasMore) dQ = seq.readInteger();
    if (seq.hasMore) qInv = seq.readInteger();

    if (n <= BigInt.zero || d <= BigInt.zero) {
      throw const FormatException('Invalid RSA private key parameters.');
    }

    return RsaPrivateKey(
      modulus: n,
      publicExponent: e,
      privateExponent: d,
      prime1: p,
      prime2: q,
      exponent1: dP,
      exponent2: dQ,
      coefficient: qInv,
    );
  }

  /// Signs [message] using RSASSA-PKCS1-v1_5 with SHA-256 (RFC 8017).
  Uint8List signSha256(Uint8List message) {
    // DER DigestInfo prefix for SHA-256 (OID 2.16.840.1.101.3.4.2.1).
    const digestInfoPrefix = <int>[
      0x30,
      0x31,
      0x30,
      0x0d,
      0x06,
      0x09,
      0x60,
      0x86,
      0x48,
      0x01,
      0x65,
      0x03,
      0x04,
      0x02,
      0x01,
      0x05,
      0x00,
      0x04,
      0x20,
    ];

    final digest = sha256.convert(message).bytes;
    final t = Uint8List(digestInfoPrefix.length + digest.length)
      ..setRange(0, digestInfoPrefix.length, digestInfoPrefix)
      ..setRange(
        digestInfoPrefix.length,
        digestInfoPrefix.length + digest.length,
        digest,
      );

    final k = modulusByteLength;
    if (k < t.length + 11) {
      throw const FormatException('RSA modulus is too short for SHA-256.');
    }

    final psLen = k - t.length - 3;
    final em = Uint8List(k);
    em[0] = 0x00;
    em[1] = 0x01;
    for (var i = 0; i < psLen; i++) {
      em[2 + i] = 0xff;
    }
    em[2 + psLen] = 0x00;
    em.setRange(3 + psLen, k, t);

    final m = _bytesToBigInt(em);
    final BigInt s;
    if (prime1 != null &&
        prime2 != null &&
        exponent1 != null &&
        exponent2 != null &&
        coefficient != null &&
        prime1! > BigInt.zero &&
        prime2! > BigInt.zero) {
      // Chinese Remainder Theorem (CRT) speedup.
      final p = prime1!;
      final q = prime2!;
      final s1 = m.modPow(exponent1!, p);
      final s2 = m.modPow(exponent2!, q);
      final h = ((s1 - s2) * coefficient!) % p;
      final hPos = h.isNegative ? h + p : h;
      s = s2 + hPos * q;
    } else {
      s = m.modPow(privateExponent, modulus);
    }

    return _bigIntToFixedBytes(s, k);
  }

  static BigInt _bytesToBigInt(Uint8List bytes) {
    var result = BigInt.zero;
    for (final byte in bytes) {
      result = (result << 8) | BigInt.from(byte);
    }
    return result;
  }

  static Uint8List _bigIntToFixedBytes(BigInt value, int length) {
    final out = Uint8List(length);
    var v = value;
    for (var i = length - 1; i >= 0; i--) {
      out[i] = (v & BigInt.from(0xff)).toInt();
      v = v >> 8;
    }
    return out;
  }
}

class _Asn1Element {
  final int tag;
  final Uint8List value;
  const _Asn1Element(this.tag, this.value);
}

class _Asn1Reader {
  final Uint8List _bytes;
  int _offset = 0;

  _Asn1Reader(this._bytes);

  bool get hasMore => _offset < _bytes.length;

  _Asn1Element readElement() {
    if (_offset >= _bytes.length) {
      throw const FormatException('Unexpected end of ASN.1 DER data.');
    }
    final tag = _bytes[_offset++];
    final length = _readLength();
    if (_offset + length > _bytes.length) {
      throw const FormatException('ASN.1 DER element exceeds buffer length.');
    }
    final value = Uint8List.sublistView(_bytes, _offset, _offset + length);
    _offset += length;
    return _Asn1Element(tag, value);
  }

  int _readLength() {
    if (_offset >= _bytes.length) {
      throw const FormatException('Unexpected end of ASN.1 DER length.');
    }
    final first = _bytes[_offset++];
    if ((first & 0x80) == 0) {
      return first;
    }
    final numBytes = first & 0x7f;
    if (numBytes == 0 || numBytes > 4 || _offset + numBytes > _bytes.length) {
      throw const FormatException('Invalid ASN.1 DER length encoding.');
    }
    var length = 0;
    for (var i = 0; i < numBytes; i++) {
      length = (length << 8) | _bytes[_offset++];
    }
    return length;
  }

  BigInt readInteger() {
    final el = readElement();
    if (el.tag != 0x02) {
      throw FormatException(
        'Expected ASN.1 INTEGER (0x02), got 0x${el.tag.toRadixString(16)}.',
      );
    }
    var result = BigInt.zero;
    for (final b in el.value) {
      result = (result << 8) | BigInt.from(b);
    }
    return result;
  }
}

class _CachedOAuthToken {
  final String accessToken;
  final DateTime expiresAt;
  const _CachedOAuthToken(this.accessToken, this.expiresAt);
}

/// Pure-Dart OAuth2 access token minter for Google Cloud Service Accounts.
class GoogleServiceAccountAuth {
  static final Map<String, _CachedOAuthToken> _tokenCache = {};

  /// Clears all cached access tokens (useful for tests or credential updates).
  static void clearCache() => _tokenCache.clear();

  /// Builds a signed RS256 JWT assertion for Google OAuth2 token exchange.
  static String createSignedJwt(
    GoogleServiceAccountCredentials credentials, {
    String scope = GoogleServiceAccountCredentials.cloudPlatformScope,
    DateTime Function()? clock,
  }) {
    final now = (clock ?? DateTime.now)().toUtc();
    final iat = now.millisecondsSinceEpoch ~/ 1000;
    final exp = iat + 3600;

    final header = <String, dynamic>{
      'alg': 'RS256',
      'typ': 'JWT',
      if (credentials.privateKeyId != null &&
          credentials.privateKeyId!.isNotEmpty)
        'kid': credentials.privateKeyId,
    };

    final claims = <String, dynamic>{
      'iss': credentials.clientEmail,
      'scope': scope,
      'aud': credentials.tokenUri,
      'iat': iat,
      'exp': exp,
    };

    final encodedHeader = _base64UrlNoPad(utf8.encode(jsonEncode(header)));
    final encodedClaims = _base64UrlNoPad(utf8.encode(jsonEncode(claims)));
    final signingInput = '$encodedHeader.$encodedClaims';

    final rsaKey = RsaPrivateKey.parsePem(credentials.privateKeyPem);
    final signature = rsaKey.signSha256(
      Uint8List.fromList(utf8.encode(signingInput)),
    );
    final encodedSig = _base64UrlNoPad(signature);
    return '$signingInput.$encodedSig';
  }

  /// Obtains a valid Bearer access token, using an in-memory cache with 5-minute refresh buffer.
  static Future<String> getAccessToken(
    GoogleServiceAccountCredentials credentials, {
    String scope = GoogleServiceAccountCredentials.cloudPlatformScope,
    http.Client? httpClient,
    DateTime Function()? clock,
    bool forceRefresh = false,
  }) async {
    final now = (clock ?? DateTime.now)().toUtc();
    final cacheKey = _cacheKey(credentials, scope);

    if (!forceRefresh) {
      final cached = _tokenCache[cacheKey];
      if (cached != null &&
          now.isBefore(cached.expiresAt.subtract(const Duration(minutes: 5)))) {
        return cached.accessToken;
      }
    }

    final jwt = createSignedJwt(credentials, scope: scope, clock: () => now);
    final client = httpClient ?? http.Client();
    final shouldClose = httpClient == null;

    try {
      final response = await client
          .post(
            Uri.parse(credentials.tokenUri),
            headers: const {
              'Content-Type': 'application/x-www-form-urlencoded',
            },
            body: {
              'grant_type': 'urn:ietf:params:oauth:grant-type:jwt-bearer',
              'assertion': jwt,
            },
          )
          .timeout(const Duration(seconds: 20));

      if (response.statusCode != 200) {
        String detail = response.body;
        try {
          final errJson = jsonDecode(response.body);
          if (errJson is Map<String, dynamic>) {
            detail =
                (errJson['error_description'] ??
                        errJson['error'] ??
                        response.body)
                    .toString();
          }
        } catch (_) {}
        throw Exception(
          'Google OAuth2 token error (${response.statusCode}): $detail',
        );
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final accessToken = (data['access_token'] as String? ?? '').trim();
      final expiresIn = (data['expires_in'] as num?)?.toInt() ?? 3600;
      if (accessToken.isEmpty) {
        throw Exception('Google OAuth2 response missing access_token.');
      }

      _tokenCache[cacheKey] = _CachedOAuthToken(
        accessToken,
        now.add(Duration(seconds: expiresIn)),
      );
      return accessToken;
    } finally {
      if (shouldClose) {
        client.close();
      }
    }
  }

  static String _cacheKey(
    GoogleServiceAccountCredentials credentials,
    String scope,
  ) {
    final raw =
        '${credentials.clientEmail}|${credentials.privateKeyId ?? ''}|${credentials.tokenUri}|$scope';
    return sha256.convert(utf8.encode(raw)).toString();
  }

  static String _base64UrlNoPad(List<int> bytes) {
    return base64UrlEncode(bytes).replaceAll('=', '');
  }
}
