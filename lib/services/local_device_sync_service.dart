import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../memory/database.dart';
import 'backup_service.dart';
import 'ios_lan_sync_bridge.dart';

class LocalSyncTarget {
  const LocalSyncTarget({required this.targets, required this.code});

  final List<String> targets;
  final String code;
}

/// 發送端拒絕了配對碼。換一條網路路線再試也一樣，還會用掉它的嘗試次數。
class LocalSyncRejected extends FormatException {
  const LocalSyncRejected()
    : super('The pairing code was rejected or expired.');
}

class LocalSyncStatus {
  const LocalSyncStatus({
    required this.hasUnsyncedChanges,
    required this.lastWriter,
    required this.lastAt,
  });

  final bool hasUnsyncedChanges;
  final String lastWriter;

  /// 上次接力的時間；沒接力過、或資料之後被整份還原過就是 null。
  final DateTime? lastAt;
}

class LocalSyncTransfer {
  const LocalSyncTransfer({
    required this.file,
    required this.generation,
    required this.writer,
    required this.nonce,
    required this.target,
    this.sourceIp,
    this.iosInterfaceType,
  });

  final File file;
  final int generation;
  final String writer;

  // 走通的那條路線，套用完用同一條回報給發送端。
  final String nonce;
  final String target;
  final String? sourceIp;
  final String? iosInterfaceType;
}

/// One-use, local-network transfer of Holt's existing encrypted full backup.
/// The pairing code never travels over HTTP: a short-lived challenge is proved
/// with HMAC, while the backup itself remains AES-GCM encrypted with that code.
class LocalDeviceSyncService {
  static const _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static const int _maximumBytes = 8 * 1024 * 1024 * 1024;
  static const pairingLifetime = Duration(minutes: 10);

  /// 送達之後等對方按套用；對方可能會停在差異頁想一下。
  static const resultLifetime = Duration(minutes: 30);

  static String createPairingCode() {
    final random = Random.secure();
    final raw = List.generate(
      20,
      (_) => _alphabet[random.nextInt(_alphabet.length)],
    ).join();
    return '${raw.substring(0, 5)}-${raw.substring(5, 10)}-'
        '${raw.substring(10, 15)}-${raw.substring(15)}';
  }

  static String normalizeCode(String code) =>
      code.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  static bool isValidCode(String code) {
    final normalized = normalizeCode(code);
    return normalized.length == 20 &&
        normalized.split('').every((letter) => _alphabet.contains(letter));
  }

  static bool isPrivateIpv4(String input) {
    final address = InternetAddress.tryParse(input);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return false;
    }
    final bytes = address.rawAddress;
    return bytes[0] == 10 ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
        (bytes[0] == 192 && bytes[1] == 168) ||
        (bytes[0] == 169 && bytes[1] == 254);
  }

  static ({String address, int port}) parseTarget(String input) {
    final match = RegExp(r'^\s*([0-9.]+):(\d{1,5})\s*$').firstMatch(input);
    if (match == null || !isPrivateIpv4(match.group(1)!)) {
      throw const FormatException('Enter the sender’s private Wi-Fi address.');
    }
    final port = int.parse(match.group(2)!);
    if (port < 1 || port > 65535) {
      throw const FormatException('Invalid transfer port.');
    }
    return (address: match.group(1)!, port: port);
  }

  static String buildSyncLink({
    required List<String> addresses,
    required int port,
    required String code,
  }) => Uri(
    scheme: 'holt',
    host: 'sync',
    queryParameters: <String, String>{
      'h': addresses.join(','),
      'p': '$port',
      'c': code,
      'v': '1',
    },
  ).toString();

  static LocalSyncTarget parseSyncUri(Uri uri) {
    if (uri.scheme != 'holt' ||
        uri.host != 'sync' ||
        uri.queryParameters['v'] != '1') {
      throw const FormatException('Invalid Holt sync link.');
    }
    final port = int.tryParse(uri.queryParameters['p'] ?? '');
    final code = uri.queryParameters['c'] ?? '';
    final hosts = (uri.queryParameters['h'] ?? '').split(',');
    if (port == null || !isValidCode(code) || hosts.isEmpty) {
      throw const FormatException('Invalid Holt sync link.');
    }
    final targets = <String>[];
    for (final host in hosts) {
      final parsed = parseTarget('${host.trim()}:$port');
      targets.add('${parsed.address}:${parsed.port}');
    }
    return LocalSyncTarget(targets: targets, code: code);
  }

  static Future<LocalSyncStatus> status() async {
    final prefs = await SharedPreferences.getInstance();
    final generation = prefs.getInt(syncGenerationPreferenceKey) ?? 0;
    return LocalSyncStatus(
      hasUnsyncedChanges:
          (prefs.getInt(syncLocalGenerationSeenPreferenceKey) ?? generation) !=
          generation,
      lastWriter: prefs.getString(syncLastWriterPreferenceKey) ?? '',
      lastAt: DateTime.tryParse(prefs.getString(syncLastAtPreferenceKey) ?? ''),
    );
  }

  /// [at]＝兩台一致的那份內容是什麼時候的；發送端要用打包的時間，之後才寫的
  /// 對方沒有。
  static Future<void> markSynchronized({
    int? generation,
    String? writer,
    DateTime? at,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getInt(syncGenerationPreferenceKey) ?? 0;
    final next = generation == null
        ? current + 1
        : (generation > current ? generation : current);
    await prefs.setInt(syncGenerationPreferenceKey, next);
    await prefs.setInt(syncLocalGenerationSeenPreferenceKey, next);
    await prefs.setString(
      syncLastAtPreferenceKey,
      (at ?? DateTime.now()).toIso8601String(),
    );
    await prefs.setString(
      syncLastWriterPreferenceKey,
      writer?.trim().isNotEmpty == true
          ? writer!.trim()
          : Platform.localHostname,
    );
  }

  static bool _isLinkLocalIpv4(String input) {
    final address = InternetAddress.tryParse(input);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return false;
    }
    final bytes = address.rawAddress;
    return bytes[0] == 169 && bytes[1] == 254;
  }

  static Future<List<String>> localAddresses() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    final preferred = <String>[];
    final other = <String>[];
    final virtualOrCellular = <String>[];
    final linkLocal = <String>[];
    for (final interface in interfaces) {
      final name = interface.name;
      final isWifiOrLan = RegExp(
        r'^(en\d*|s?wlan\d*|wifi\d*|eth\d*)$',
        caseSensitive: false,
      ).hasMatch(name);
      final isVirtual = RegExp(
        r'^(utun|tun|tap|ppp|ipsec|pdp_ip|awdl|llw|bridge)',
        caseSensitive: false,
      ).hasMatch(name);
      for (final address in interface.addresses) {
        final ip = address.address;
        if (!isPrivateIpv4(ip)) continue;
        if (_isLinkLocalIpv4(ip)) {
          linkLocal.add(ip);
        } else if (isWifiOrLan) {
          preferred.add(ip);
        } else if (isVirtual) {
          virtualOrCellular.add(ip);
        } else {
          other.add(ip);
        }
      }
    }
    return {
      ...preferred,
      ...other,
      ...virtualOrCellular,
      ...linkLocal,
    }.toList(growable: false);
  }

  /// Returns only physical Wi-Fi / wired Ethernet RFC1918 IPv4 addresses on
  /// this device, used on the receiver side to rank same-subnet sender IPs
  /// first and to bind outgoing sockets directly to the LAN interface when a
  /// VPN is active.
  static Future<List<String>> localPhysicalLanAddresses() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final preferred = <String>[];
      final other = <String>[];
      for (final interface in interfaces) {
        final name = interface.name;
        final isVirtual = RegExp(
          r'^(utun|tun|tap|ppp|ipsec|pdp_ip|awdl|llw|bridge)',
          caseSensitive: false,
        ).hasMatch(name);
        if (isVirtual) continue;
        final isWifiOrLan = RegExp(
          r'^(en\d*|s?wlan\d*|wifi\d*|eth\d*)$',
          caseSensitive: false,
        ).hasMatch(name);
        for (final address in interface.addresses) {
          final ip = address.address;
          if (!isPrivateIpv4(ip) || _isLinkLocalIpv4(ip)) continue;
          if (isWifiOrLan) {
            preferred.add(ip);
          } else {
            other.add(ip);
          }
        }
      }
      return {...preferred, ...other}.toList(growable: false);
    } catch (_) {
      return const <String>[];
    }
  }

  static bool _samePrefix(String a, String b, int octets) {
    final addrA = InternetAddress.tryParse(a);
    final addrB = InternetAddress.tryParse(b);
    if (addrA == null ||
        addrB == null ||
        addrA.type != InternetAddressType.IPv4 ||
        addrB.type != InternetAddressType.IPv4) {
      return false;
    }
    final bytesA = addrA.rawAddress;
    final bytesB = addrB.rawAddress;
    for (var i = 0; i < octets; i++) {
      if (bytesA[i] != bytesB[i]) return false;
    }
    return true;
  }

  /// Orders QR/manual `host:port` targets so addresses on the receiver's own
  /// Wi-Fi subnet are tried first, avoiding multi-second timeouts on sender VPN
  /// (`utun`) or stale virtual interfaces.
  static List<String> prioritizeTargets(
    List<String> targets,
    List<String> localLanIps,
  ) {
    final seen = <String>{};
    final same24 = <String>[];
    final same16 = <String>[];
    final otherPrivate = <String>[];
    final linkLocal = <String>[];
    for (final raw in targets) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty || !seen.add(trimmed)) continue;
      String? host;
      try {
        host = parseTarget(trimmed).address;
      } catch (_) {
        otherPrivate.add(trimmed);
        continue;
      }
      if (_isLinkLocalIpv4(host)) {
        linkLocal.add(trimmed);
      } else if (localLanIps.any((local) => _samePrefix(local, host!, 3))) {
        same24.add(trimmed);
      } else if (localLanIps.any((local) => _samePrefix(local, host!, 2))) {
        same16.add(trimmed);
      } else {
        otherPrivate.add(trimmed);
      }
    }
    return <String>[...same24, ...same16, ...otherPrivate, ...linkLocal];
  }

  /// Picks the receiver's local Wi-Fi/LAN IP that best matches [targetIp] so
  /// outgoing sockets can bind to the physical LAN interface instead of a VPN
  /// tunnel.
  static String? matchingLocalSourceIp(
    String targetIp,
    List<String> localLanIps,
  ) {
    if (localLanIps.isEmpty || _isLinkLocalIpv4(targetIp)) return null;
    for (final local in localLanIps) {
      if (_samePrefix(local, targetIp, 3)) return local;
    }
    for (final local in localLanIps) {
      if (_samePrefix(local, targetIp, 2)) return local;
    }
    return localLanIps.first;
  }

  static Future<LocalDeviceSyncHost> startHost({
    required String code,
    void Function()? onDelivered,
    void Function(bool? applied)? onResult,
    void Function()? onInterrupted,
    void Function()? onExpired,
    void Function(int sent, int total)? onProgress,
  }) async {
    if (!isValidCode(code)) {
      throw const FormatException('Invalid pairing code.');
    }
    final contentAt = DateTime.now();
    final artifact = await BackupService.exportPortableBundle(
      password: normalizeCode(code),
    );
    try {
      if (await File(artifact).length() > _maximumBytes) {
        throw const FormatException('Backup exceeds the transfer size limit.');
      }
      final addresses = await localAddresses();
      if (addresses.isEmpty) {
        throw const SocketException('No private Wi-Fi address is available.');
      }
      final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      return LocalDeviceSyncHost._(
        server: server,
        artifact: File(artifact),
        code: normalizeCode(code),
        contentAt: contentAt,
        addresses: addresses,
        onDelivered: onDelivered,
        onResult: onResult,
        onInterrupted: onInterrupted,
        onExpired: onExpired,
        onProgress: onProgress,
      ).._listen();
    } catch (_) {
      await BackupService.discardExportArtifact(artifact);
      rethrow;
    }
  }

  static HttpClient _directClient(
    Duration connectionTimeout,
    String? sourceIp,
  ) {
    final client = HttpClient()
      ..connectionTimeout = connectionTimeout
      ..autoUncompress = false
      ..findProxy = (_) => 'DIRECT';
    if (sourceIp != null && isPrivateIpv4(sourceIp)) {
      final localAddress = InternetAddress(sourceIp);
      client.connectionFactory = (uri, proxyHost, proxyPort) =>
          Socket.startConnect(uri.host, uri.port, sourceAddress: localAddress);
    }
    return client;
  }

  /// 告訴發送端這份有沒有真的套用。送不到不影響這台，發送端會當作還沒接力。
  static Future<void> reportResult({
    required LocalSyncTransfer transfer,
    required String code,
    required bool applied,
  }) async {
    const timeout = Duration(seconds: 8);
    final endpoint = parseTarget(transfer.target);
    final path = Uri(
      path: '/result',
      queryParameters: <String, String>{
        'p': resultProof(normalizeCode(code), transfer.nonce, applied: applied),
      },
    );
    final interfaceType = transfer.iosInterfaceType;
    try {
      if (interfaceType != null && IosLanSyncBridge.isSupported) {
        await IosLanSyncBridge.fetchChallenge(
          host: endpoint.address,
          port: endpoint.port,
          path: '$path',
          interfaceType: interfaceType,
          timeout: timeout,
        );
        return;
      }
      final client = _directClient(timeout, transfer.sourceIp);
      try {
        final request = await client.getUrl(
          Uri.parse('http://${endpoint.address}:${endpoint.port}$path'),
        );
        final response = await request.close().timeout(timeout);
        await response.drain<void>().timeout(timeout);
      } finally {
        client.close(force: true);
      }
    } catch (error) {
      debugPrint('Sync result report failed: ${error.runtimeType}');
    }
  }

  static Future<LocalSyncTransfer> receive({
    required String target,
    required String code,
    void Function(int received, int? total)? onProgress,
    Duration connectionTimeout = const Duration(seconds: 10),
    String? sourceIp,
    String? iosInterfaceType,
  }) async {
    if (!isValidCode(code)) {
      throw const FormatException('Invalid pairing code.');
    }
    final endpoint = parseTarget(target);
    if (iosInterfaceType != null && IosLanSyncBridge.isSupported) {
      return _receiveViaIosNative(
        endpoint: endpoint,
        code: code,
        interfaceType: iosInterfaceType,
        connectionTimeout: connectionTimeout,
        onProgress: onProgress,
      );
    }
    final client = _directClient(connectionTimeout, sourceIp);
    File? output;
    try {
      final base = Uri(
        scheme: 'http',
        host: endpoint.address,
        port: endpoint.port,
      );
      final prefs = await SharedPreferences.getInstance();
      final challengeRequest = await client.getUrl(
        base.replace(
          path: '/challenge',
          queryParameters: <String, String>{
            'g': '${prefs.getInt(syncGenerationPreferenceKey) ?? 0}',
          },
        ),
      );
      challengeRequest.followRedirects = false;
      final challengeResponse = await challengeRequest.close().timeout(
        const Duration(seconds: 15),
      );
      if (challengeResponse.statusCode != HttpStatus.ok) {
        throw const FormatException('The sender is unavailable.');
      }
      final challengeBody = await utf8.decoder
          .bind(challengeResponse)
          .join()
          .timeout(const Duration(seconds: 15));
      final challenge = jsonDecode(challengeBody);
      if (challenge is! Map<String, dynamic> ||
          challenge['type'] != 'holt_local_sync_v1' ||
          challenge['nonce'] is! String) {
        throw const FormatException('This is not a Holt transfer.');
      }
      final nonce = challenge['nonce'] as String;
      if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(nonce)) {
        throw const FormatException('Invalid transfer challenge.');
      }
      final proof = _proof(normalizeCode(code), nonce);
      final request = await client.getUrl(base.replace(path: '/transfer'));
      request.followRedirects = false;
      request.headers.set('X-Holt-Proof', proof);
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw const LocalSyncRejected();
      }
      final expected = response.contentLength;
      final generation = int.tryParse(
        response.headers.value('X-Holt-Generation') ?? '',
      );
      String writer;
      try {
        writer = utf8.decode(
          base64Url.decode(response.headers.value('X-Holt-Writer') ?? ''),
        );
      } catch (_) {
        writer = '';
      }
      if (expected > _maximumBytes) {
        throw const FormatException('Backup exceeds the transfer size limit.');
      }
      final directory = await getTemporaryDirectory();
      output = File(
        p.join(
          directory.path,
          'holt_sync_${DateTime.now().microsecondsSinceEpoch}.holt.backup',
        ),
      );
      final sink = output.openWrite();
      var received = 0;
      try {
        await for (final chunk in response.timeout(
          const Duration(minutes: 2),
        )) {
          received += chunk.length;
          if (received > _maximumBytes ||
              (expected >= 0 && received > expected)) {
            throw const FormatException('Invalid transfer size.');
          }
          sink.add(chunk);
          onProgress?.call(received, expected < 0 ? null : expected);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if ((expected >= 0 && received != expected) ||
          !await BackupService.isEncryptedBackup(output.path)) {
        throw const FormatException('The received backup is incomplete.');
      }
      return LocalSyncTransfer(
        file: output,
        generation: generation != null && generation >= 0 ? generation : 0,
        writer: writer,
        nonce: nonce,
        target: target,
        sourceIp: sourceIp,
      );
    } catch (_) {
      if (output != null && await output.exists()) await output.delete();
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  static Future<LocalSyncTransfer> _receiveViaIosNative({
    required ({String address, int port}) endpoint,
    required String code,
    required String interfaceType,
    required Duration connectionTimeout,
    void Function(int received, int? total)? onProgress,
  }) async {
    File? output;
    try {
      final prefs = await SharedPreferences.getInstance();
      final challengeResult = await IosLanSyncBridge.fetchChallenge(
        host: endpoint.address,
        port: endpoint.port,
        path: '/challenge?g=${prefs.getInt(syncGenerationPreferenceKey) ?? 0}',
        interfaceType: interfaceType,
        timeout: connectionTimeout > const Duration(seconds: 12)
            ? connectionTimeout
            : const Duration(seconds: 12),
      );
      if (challengeResult.statusCode != HttpStatus.ok) {
        throw const FormatException('The sender is unavailable.');
      }
      final challenge = jsonDecode(challengeResult.body);
      if (challenge is! Map<String, dynamic> ||
          challenge['type'] != 'holt_local_sync_v1' ||
          challenge['nonce'] is! String) {
        throw const FormatException('This is not a Holt transfer.');
      }
      final nonce = challenge['nonce'] as String;
      if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(nonce)) {
        throw const FormatException('Invalid transfer challenge.');
      }
      final proof = _proof(normalizeCode(code), nonce);
      final directory = await getTemporaryDirectory();
      output = File(
        p.join(
          directory.path,
          'holt_sync_${DateTime.now().microsecondsSinceEpoch}.holt.backup',
        ),
      );
      final transferResult = await IosLanSyncBridge.downloadTransfer(
        host: endpoint.address,
        port: endpoint.port,
        proof: proof,
        outputPath: output.path,
        maxBytes: _maximumBytes,
        interfaceType: interfaceType,
        timeout: const Duration(seconds: 20),
        onProgress: onProgress,
      );
      if (transferResult.statusCode != HttpStatus.ok) {
        throw const LocalSyncRejected();
      }
      final expected = transferResult.contentLength;
      if ((expected >= 0 && transferResult.received != expected) ||
          !await BackupService.isEncryptedBackup(output.path)) {
        throw const FormatException('The received backup is incomplete.');
      }
      final generation = int.tryParse(transferResult.generation);
      String writer;
      try {
        writer = utf8.decode(base64Url.decode(transferResult.writer));
      } catch (_) {
        writer = '';
      }
      return LocalSyncTransfer(
        file: output,
        generation: generation != null && generation >= 0 ? generation : 0,
        writer: writer,
        nonce: nonce,
        target: '${endpoint.address}:${endpoint.port}',
        iosInterfaceType: interfaceType,
      );
    } catch (_) {
      if (output != null && await output.exists()) await output.delete();
      rethrow;
    }
  }

  static Future<({String target, String? sourceIp, String? iosInterfaceType})?>
  _probeFirstReachable({
    required List<String> targets,
    required List<String> localLanIps,
    Duration timeout = const Duration(milliseconds: 2500),
  }) async {
    final candidates = targets.take(8).toList(growable: false);
    if (candidates.isEmpty) return null;
    final completer =
        Completer<
          ({String target, String? sourceIp, String? iosInterfaceType})?
        >();
    var pending = 0;

    void launchProbe(
      Future<({String target, String? sourceIp, String? iosInterfaceType})?>
      probe,
    ) {
      pending++;
      probe
          .then((winner) {
            if (winner != null && !completer.isCompleted) {
              completer.complete(winner);
            }
          })
          .catchError((Object _) {})
          .whenComplete(() {
            pending--;
            if (pending == 0 && !completer.isCompleted) {
              completer.complete(null);
            }
          });
    }

    for (final target in candidates) {
      final ({String address, int port}) endpoint;
      try {
        endpoint = parseTarget(target);
      } catch (_) {
        continue;
      }
      if (IosLanSyncBridge.isSupported) {
        launchProbe(() async {
          final ok = await IosLanSyncBridge.probe(
            host: endpoint.address,
            port: endpoint.port,
            interfaceType: 'wifi',
            timeout: timeout,
          );
          return ok
              ? (target: target, sourceIp: null, iosInterfaceType: 'wifi')
              : null;
        }());
      }
      final sourceIp = matchingLocalSourceIp(endpoint.address, localLanIps);
      if (sourceIp != null) {
        launchProbe(() async {
          try {
            final socket = await Socket.connect(
              endpoint.address,
              endpoint.port,
              sourceAddress: InternetAddress(sourceIp),
              timeout: timeout,
            );
            socket.destroy();
            return (target: target, sourceIp: sourceIp, iosInterfaceType: null);
          } catch (_) {
            return null;
          }
        }());
      }
      launchProbe(() async {
        try {
          final socket = await Socket.connect(
            endpoint.address,
            endpoint.port,
            timeout: timeout,
          );
          socket.destroy();
          return (target: target, sourceIp: null, iosInterfaceType: null);
        } catch (_) {
          return null;
        }
      }());
    }
    if (pending == 0) return null;
    return completer.future;
  }

  static Future<LocalSyncTransfer> receiveAny({
    required List<String> targets,
    required String code,
    void Function(int received, int? total)? onProgress,
  }) async {
    final localLanIps = await localPhysicalLanAddresses();
    final orderedTargets = prioritizeTargets(targets, localLanIps);
    Object? lastError;

    // 1. Fast parallel TCP probe (prefers iOS Wi-Fi interface & same-subnet
    //    source binding to bypass TUN-mode VPNs without waiting 5s per dead IP).
    final probed = await _probeFirstReachable(
      targets: orderedTargets,
      localLanIps: localLanIps,
    );
    if (probed != null) {
      try {
        return await receive(
          target: probed.target,
          code: code,
          onProgress: onProgress,
          connectionTimeout: const Duration(seconds: 8),
          sourceIp: probed.sourceIp,
          iosInterfaceType: probed.iosInterfaceType,
        );
      } on LocalSyncRejected {
        rethrow;
      } catch (error) {
        lastError = error;
      }
    }

    // 2. Fallback sweep across remaining prioritized targets.
    final perTargetTimeout = orderedTargets.length > 1
        ? const Duration(seconds: 5)
        : const Duration(seconds: 10);
    for (final target in orderedTargets) {
      final endpoint = parseTarget(target);
      final routes = <({String? sourceIp, String? iosInterfaceType})>[
        if (IosLanSyncBridge.isSupported)
          (sourceIp: null, iosInterfaceType: 'wifi'),
        if (IosLanSyncBridge.isSupported)
          (sourceIp: null, iosInterfaceType: 'ethernet'),
        if (matchingLocalSourceIp(endpoint.address, localLanIps)
            case final src?)
          (sourceIp: src, iosInterfaceType: null),
        (sourceIp: null, iosInterfaceType: null),
      ];
      for (final route in routes) {
        if (probed != null &&
            probed.target == target &&
            probed.sourceIp == route.sourceIp &&
            probed.iosInterfaceType == route.iosInterfaceType) {
          continue;
        }
        try {
          return await receive(
            target: target,
            code: code,
            onProgress: onProgress,
            connectionTimeout: perTargetTimeout,
            sourceIp: route.sourceIp,
            iosInterfaceType: route.iosInterfaceType,
          );
        } on LocalSyncRejected {
          rethrow;
        } catch (error) {
          lastError = error;
        }
      }
    }
    throw lastError ??
        const SocketException('No private Wi-Fi address is available.');
  }

  /// 兩種答案各有各的簽名，中途被改成另一種就對不上。
  @visibleForTesting
  static String resultProof(
    String code,
    String nonce, {
    required bool applied,
  }) => _proof(code, '$nonce:${applied ? 'applied' : 'declined'}');

  static String _proof(String code, String nonce) =>
      Hmac(sha256, utf8.encode(code)).convert(utf8.encode(nonce)).toString();
}

class LocalDeviceSyncHost {
  final HttpServer _server;
  final File _artifact;
  final String _code;
  final DateTime _contentAt;
  final void Function()? _onDelivered;
  final void Function(bool? applied)? _onResult;
  final void Function()? _onInterrupted;
  final void Function()? _onExpired;
  final void Function(int sent, int total)? _onProgress;
  final List<String> addresses;
  StreamSubscription<HttpRequest>? _subscription;
  String? _challenge;
  DateTime? _challengeAt;
  String? _challengeSource;
  Timer? _expiry;
  bool _used = false;
  bool _closed = false;
  int _failedProofs = 0;
  int? _deliveryGeneration;

  /// 送達之後才有；對方回報時用它簽名。
  String? _resultNonce;

  LocalDeviceSyncHost._({
    required HttpServer server,
    required File artifact,
    required String code,
    required DateTime contentAt,
    required this.addresses,
    void Function()? onDelivered,
    void Function(bool? applied)? onResult,
    void Function()? onInterrupted,
    void Function()? onExpired,
    void Function(int sent, int total)? onProgress,
  }) : _server = server,
       _artifact = artifact,
       _code = code,
       _contentAt = contentAt,
       _onDelivered = onDelivered,
       _onResult = onResult,
       _onInterrupted = onInterrupted,
       _onExpired = onExpired,
       _onProgress = onProgress;

  int get port => _server.port;
  bool get isUsed => _used;
  bool get isClosed => _closed;

  void _startPairingTimer() {
    _expiry?.cancel();
    _expiry = Timer(LocalDeviceSyncService.pairingLifetime, () {
      _onExpired?.call();
      unawaited(close());
    });
  }

  void _listen() {
    _startPairingTimer();
    _subscription = _server.listen((request) {
      unawaited(_handle(request));
    });
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    var delivered = false;
    bool? result;
    final remoteAddress = request.connectionInfo?.remoteAddress.address ?? '';
    try {
      if (_closed ||
          (_used && request.uri.path != '/result') ||
          request.method != 'GET' ||
          !LocalDeviceSyncService.isPrivateIpv4(remoteAddress)) {
        response.statusCode = HttpStatus.forbidden;
      } else if (request.uri.path == '/result') {
        result = _verifiedResult(request.uri.queryParameters['p'] ?? '');
        if (result == null) response.statusCode = HttpStatus.forbidden;
      } else if (request.uri.path == '/challenge') {
        final now = DateTime.now();
        final isFreshWindow =
            _challenge != null &&
            _challengeAt != null &&
            now.difference(_challengeAt!) < const Duration(seconds: 10);
        if (isFreshWindow && _challengeSource != remoteAddress) {
          response.statusCode = HttpStatus.tooManyRequests;
        } else {
          if (!isFreshWindow) {
            final random = Random.secure();
            _challenge = List.generate(
              32,
              (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
            ).join();
            _challengeAt = now;
            _challengeSource = remoteAddress;
            final receiverGeneration =
                int.tryParse(request.uri.queryParameters['g'] ?? '') ?? 0;
            final safeReceiverGeneration = receiverGeneration.clamp(
              0,
              1000000000,
            );
            final prefs = await SharedPreferences.getInstance();
            final localGeneration =
                prefs.getInt(syncGenerationPreferenceKey) ?? 0;
            _deliveryGeneration =
                (safeReceiverGeneration > localGeneration
                    ? safeReceiverGeneration
                    : localGeneration) +
                1;
          }
          response.headers.contentType = ContentType.json;
          response.write(
            jsonEncode({'type': 'holt_local_sync_v1', 'nonce': _challenge}),
          );
        }
      } else if (request.uri.path == '/transfer') {
        final challenge = _challenge;
        final proof = request.headers.value('X-Holt-Proof') ?? '';
        _challenge = null;
        final challengeSource = _challengeSource;
        _challengeSource = null;
        if (challenge == null ||
            _challengeAt == null ||
            challengeSource != remoteAddress ||
            DateTime.now().difference(_challengeAt!) >
                const Duration(minutes: 1) ||
            !_constantTimeEquals(
              proof,
              LocalDeviceSyncService._proof(_code, challenge),
            )) {
          _failedProofs++;
          response.statusCode = HttpStatus.forbidden;
          if (_failedProofs >= 5) {
            // 關掉要讓發送頁知道，不然它還掛著一個已經沒用的 QR。
            _onExpired?.call();
            unawaited(close());
          }
        } else {
          _used = true;
          _expiry?.cancel();
          response.headers.contentType = ContentType.binary;
          final total = await _artifact.length();
          response.contentLength = total;
          response.headers.set(
            'X-Holt-Generation',
            '${_deliveryGeneration ?? 1}',
          );
          response.headers.set(
            'X-Holt-Writer',
            base64Url.encode(utf8.encode(Platform.localHostname)),
          );
          var sent = 0;
          await response.addStream(
            _artifact.openRead().map((chunk) {
              sent += chunk.length;
              _onProgress?.call(sent, total);
              return chunk;
            }),
          );
          await response.close();
          delivered = true;
          _resultNonce = challenge;
        }
      } else {
        response.statusCode = HttpStatus.notFound;
      }
    } catch (_) {
      if (_used && !delivered) {
        // A disconnected receiver did not consume the one-use transfer.
        _used = false;
        _startPairingTimer();
        _onInterrupted?.call();
      }
      try {
        response.statusCode = HttpStatus.internalServerError;
      } catch (_) {}
    } finally {
      try {
        if (!delivered) await response.close();
      } catch (_) {
        // 對方先斷線；該記的結果下面照記。
      }
      try {
        if (delivered) await _waitForResult();
        if (result != null) await _finish(result);
      } catch (error) {
        debugPrint('Sync host cleanup failed: ${error.runtimeType}');
      }
    }
  }

  bool? _verifiedResult(String proof) {
    final nonce = _resultNonce;
    if (nonce == null) return null;
    for (final applied in const <bool>[true, false]) {
      final expected = LocalDeviceSyncService.resultProof(
        _code,
        nonce,
        applied: applied,
      );
      if (_constantTimeEquals(proof, expected)) {
        // 只收一次。
        _resultNonce = null;
        return applied;
      }
    }
    return null;
  }

  /// 送達不等於接力完成：對方可能在差異頁按取消。加密檔已經用不到，先刪掉，
  /// server 留著等回報。
  Future<void> _waitForResult() async {
    _expiry?.cancel();
    _expiry = Timer(LocalDeviceSyncService.resultLifetime, () {
      _onResult?.call(null);
      unawaited(close());
    });
    _onDelivered?.call();
    await BackupService.discardExportArtifact(_artifact.path);
  }

  Future<void> _finish(bool applied) async {
    if (applied) {
      await LocalDeviceSyncService.markSynchronized(
        generation: _deliveryGeneration,
        writer: Platform.localHostname,
        at: _contentAt,
      );
    }
    _onResult?.call(applied);
    await close();
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return difference == 0;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _expiry?.cancel();
    await _subscription?.cancel();
    await _server.close(force: true);
    await BackupService.discardExportArtifact(_artifact.path);
  }
}
