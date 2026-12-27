const int _maxPublicWebUrlRunes = 2048;

bool hasUnsafeWebControls(String value) => RegExp(
  r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F\u202A-\u202E\u2066-\u2069]',
).hasMatch(value);

String? safePublicHttpsUrlString(String raw) {
  final value = raw.trim();
  if (value.isEmpty || value.runes.length > _maxPublicWebUrlRunes) return null;
  if (hasUnsafeWebControls(value) || value.contains(r'\')) return null;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme.toLowerCase() != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  final host = uri.host.toLowerCase();
  if (host.contains('%') ||
      host.endsWith('.') ||
      (uri.hasPort && uri.port != 443) ||
      _isPrivateHost(host)) {
    return null;
  }
  return uri.toString();
}

Uri? safeWebSearchSourceUri(String raw) {
  final safe = safePublicHttpsUrlString(raw);
  return safe == null ? null : Uri.parse(safe);
}

bool _isPrivateHost(String host) {
  final normalizedHost = host.replaceFirst(RegExp(r'\.+$'), '');
  if (normalizedHost == 'localhost' ||
      normalizedHost.endsWith('.localhost') ||
      normalizedHost.endsWith('.local') ||
      normalizedHost.endsWith('.internal')) {
    return true;
  }
  final ipv4 = _parseIpv4(normalizedHost);
  if (ipv4 != null) return _isPrivateIpv4(ipv4);
  final numericLikeParts = normalizedHost.split('.');
  if (numericLikeParts.length > 1 &&
      numericLikeParts.every(
        (part) => RegExp(r'^(?:0x[0-9a-f]+|0[0-7]+|[0-9]+)$').hasMatch(part),
      )) {
    return true;
  }
  if (RegExp(r'^(?:0x[0-9a-f]+|[0-9]+)$').hasMatch(normalizedHost)) {
    return true;
  }
  return normalizedHost.contains(':') && _isSpecialIpv6(normalizedHost);
}

bool _isSpecialIpv6(String host) {
  late final List<int> bytes;
  try {
    bytes = Uri.parseIPv6Address(host);
  } on FormatException {
    return true;
  }
  if (bytes.length != 16) return true;
  final firstFifteenZero = bytes.take(15).every((byte) => byte == 0);
  if (firstFifteenZero && (bytes[15] == 0 || bytes[15] == 1)) return true;
  if (bytes[0] == 0xff) return true;
  if ((bytes[0] & 0xfe) == 0xfc) return true;
  if (bytes[0] == 0xfe && (bytes[1] & 0xc0) != 0) return true;
  final firstTenZero = bytes.take(10).every((byte) => byte == 0);
  if (firstTenZero && bytes[10] == 0xff && bytes[11] == 0xff) return true;
  if (bytes.take(12).every((byte) => byte == 0)) return true;
  return bytes[0] == 0x20 &&
      bytes[1] == 0x01 &&
      bytes[2] == 0x0d &&
      bytes[3] == 0xb8;
}

List<int>? _parseIpv4(String host) {
  final parts = host.split('.');
  if (parts.length != 4) return null;
  final values = <int>[];
  for (final part in parts) {
    if (!RegExp(r'^(?:0|[1-9][0-9]{0,2})$').hasMatch(part)) return null;
    final value = int.tryParse(part);
    if (value == null || value > 255) return null;
    values.add(value);
  }
  return values;
}

bool _isPrivateIpv4(List<int> ip) {
  final a = ip[0];
  final b = ip[1];
  final c = ip[2];
  if (a == 0 || a == 10 || a == 127) return true;
  if (a == 100 && b >= 64 && b <= 127) return true;
  if (a == 169 && b == 254) return true;
  if (a == 172 && b >= 16 && b <= 31) return true;
  if (a == 192 && b == 0 && (c == 0 || c == 2)) return true;
  if (a == 192 && b == 168) return true;
  if (a == 198 && (b == 18 || b == 19)) return true;
  if (a == 198 && b == 51 && c == 100) return true;
  if (a == 203 && b == 0 && c == 113) return true;
  return a >= 224;
}
