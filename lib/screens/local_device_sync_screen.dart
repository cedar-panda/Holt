import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../services/app_error_log_service.dart';
import '../services/backup_service.dart';
import '../services/ios_lan_sync_bridge.dart';
import '../services/local_device_sync_service.dart';
import '../services/locale_strings.dart';
import '../services/sync_diff.dart';
import '../theme/app_theme.dart';
import '../widgets/qr_code_painter.dart';
import '../widgets/selection_handles.dart';
import '../theme/holt_page_transitions.dart';

enum _DiffChoice { cancel, reverse, apply }

class LocalDeviceSyncScreen extends StatefulWidget {
  const LocalDeviceSyncScreen({super.key, this.initialLink});

  final Uri? initialLink;

  @override
  State<LocalDeviceSyncScreen> createState() => _LocalDeviceSyncScreenState();
}

class _LocalDeviceSyncScreenState extends State<LocalDeviceSyncScreen> {
  final _addressController = TextEditingController();
  final _codeController = TextEditingController();
  LocalDeviceSyncHost? _host;
  LocalSyncStatus? _syncStatus;
  DateTime? _preSyncAt;
  Timer? _countdown;
  List<String>? _linkTargets;
  String? _pairingCode;
  String? _status;
  String? _error;
  int _mode = 0;
  int _remainingSeconds = 0;
  int? _doneBytes;
  int? _totalBytes;
  bool _busy = false;
  bool _delivered = false;

  /// 已經送達，在等對方按套用。
  bool _awaitingResult = false;
  DateTime? _lastProgressUpdate;

  /// 收完了、後面某一步才失敗的檔案。留著重試，不必再傳一次；離開這頁就刪。
  ({LocalSyncTransfer transfer, String code})? _received;

  String _t(String en, String zhTW, String zhCN) =>
      L.pick(en: en, zhTW: zhTW, zhCN: zhCN);

  @override
  void initState() {
    super.initState();
    unawaited(IosLanSyncBridge.keepScreenAwake(true));
    unawaited(_loadStatus());
    final link = widget.initialLink;
    if (link != null) _acceptLink(link);
  }

  @override
  void dispose() {
    unawaited(IosLanSyncBridge.keepScreenAwake(false));
    _countdown?.cancel();
    _addressController.dispose();
    _codeController.dispose();
    final host = _host;
    if (host != null) unawaited(host.close().catchError((Object _) {}));
    unawaited(_discardReceived());
    super.dispose();
  }

  Future<void> _discardReceived() async {
    final received = _received;
    _received = null;
    if (received == null) return;
    unawaited(
      LocalDeviceSyncService.reportResult(
        transfer: received.transfer,
        code: received.code,
        applied: false,
      ),
    );
    final file = received.transfer.file;
    if (await file.exists()) await file.delete();
  }

  Future<void> _loadStatus() async {
    final values = await Future.wait<Object?>([
      LocalDeviceSyncService.status(),
      BackupService.getPreSyncBackupTime(),
    ]);
    if (!mounted) return;
    setState(() {
      _syncStatus = values[0] as LocalSyncStatus;
      _preSyncAt = values[1] as DateTime?;
    });
  }

  bool _acceptLink(Uri uri) {
    try {
      final parsed = LocalDeviceSyncService.parseSyncUri(uri);
      _linkTargets = parsed.targets;
      _addressController.text = parsed.targets.first;
      _codeController.text = parsed.code;
      _mode = 2;
      _error = null;
      _status = _t(
        'Pairing link received. Review the source, then continue.',
        '已收到配對連結。請先確認來源，再繼續。',
        '已收到配对链接。请先确认来源，再继续。',
      );
      if (mounted) setState(() {});
      return true;
    } on FormatException {
      return false;
    }
  }

  Future<void> _pasteLink() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
    if (text == null || !_acceptLink(Uri.tryParse(text) ?? Uri())) {
      setState(
        () => _error = _t(
          'Invalid Holt sync link.',
          '無效的 Holt 同步連結。',
          '无效的 Holt 同步链接。',
        ),
      );
    }
  }

  Future<void> _scanLink() async {
    final raw = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (_) => const _SyncQrScannerScreen()),
    );
    if (!mounted || raw == null) return;
    if (!_acceptLink(Uri.tryParse(raw) ?? Uri())) {
      setState(
        () => _error = _t(
          'This is not a valid Holt sync QR code.',
          '這不是有效的 Holt 接力 QR 碼。',
          '这不是有效的 Holt 接力 QR 码。',
        ),
      );
    }
  }

  Future<void> _startSending() async {
    if (_busy) return;
    _countdown?.cancel();
    await _host?.close();
    final code = LocalDeviceSyncService.createPairingCode();
    setState(() {
      _mode = 1;
      _busy = true;
      _host = null;
      _pairingCode = code;
      _delivered = false;
      _awaitingResult = false;
      _error = null;
      _doneBytes = null;
      _totalBytes = null;
      _status = _t('Preparing encrypted backup…', '正在準備加密備份…', '正在准备加密备份…');
    });
    // 先讓「正在準備」畫出來，再開始打包。
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    try {
      final host = await LocalDeviceSyncService.startHost(
        code: code,
        onProgress: _updateProgress,
        onDelivered: _onDelivered,
        onResult: _onResult,
        onInterrupted: _onInterrupted,
        onExpired: () {
          if (!mounted) return;
          _countdown?.cancel();
          setState(() {
            _host = null;
            _pairingCode = null;
            _clearProgress();
            _error = _t(
              'Pairing is no longer valid. Create a new code.',
              '配對已失效，請重新產生。',
              '配对已失效，请重新生成。',
            );
          });
        },
      );
      if (!mounted) {
        await host.close();
        return;
      }
      setState(() {
        _host = host;
        _busy = false;
        _status = _t(
          'Scan this QR with the other device.',
          '請用另一台設備掃描此 QR。',
          '请用另一台设备扫描此 QR。',
        );
        _startCountdown();
      });
    } catch (error) {
      if (!mounted) return;
      final detail = error is FormatException
          ? error.message
          : error.runtimeType.toString();
      setState(() {
        _busy = false;
        _clearProgress();
        _error = _t(
          'Could not start transfer ($detail). Check local-network permission, Wi-Fi and storage.',
          '無法開始傳輸（$detail），請確認區域網路權限、Wi-Fi 與儲存空間。',
          '无法开始传输（$detail），请确认局域网权限、Wi-Fi 与存储空间。',
        );
      });
    }
  }

  void _startCountdown() {
    _countdown?.cancel();
    _remainingSeconds = LocalDeviceSyncService.pairingLifetime.inSeconds;
    _countdown = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _remainingSeconds <= 0) return;
      setState(() => _remainingSeconds--);
    });
  }

  void _onDelivered() {
    if (!mounted) return;
    _countdown?.cancel();
    setState(() {
      _clearProgress();
      _awaitingResult = true;
      _status = _t(
        'Delivered. Waiting for the other device to apply it. Keep this page open.',
        '已經送到了，等對方按套用。先別離開這一頁。',
        '已经送到了，等对方按应用。先别离开这一页。',
      );
    });
  }

  void _onResult(bool? applied) {
    if (!mounted) return;
    setState(() {
      _host = null;
      _pairingCode = null;
      _awaitingResult = false;
      _delivered = applied == true;
      _status = switch (applied) {
        true => _t(
          'The other device applied it. Both now match.',
          '對方已經套用，兩台一致了。',
          '对方已经应用，两台一致了。',
        ),
        false => _t(
          'The other device did not apply it. Nothing changed on either side.',
          '對方沒有套用，兩邊的內容都沒變。',
          '对方没有应用，两边的内容都没变。',
        ),
        null => _t(
          'No reply from the other device. Check whether it was applied; this device will count it as not relayed.',
          '一直沒收到對方的回報，請看一下對方有沒有套用。這台會先當作還沒接力。',
          '一直没收到对方的回报，请看一下对方有没有应用。这台会先当作还没接力。',
        ),
      };
    });
    unawaited(_loadStatus());
  }

  void _onInterrupted() {
    if (!mounted) return;
    setState(() {
      _clearProgress();
      _status = _t(
        'The transfer was interrupted. Try again on the other device.',
        '傳到一半斷了，請在另一台再試一次。',
        '传到一半断了，请在另一台再试一次。',
      );
      _startCountdown();
    });
  }

  /// 失敗或取消後別留著「正在…」和停住的進度條。
  void _clearProgress() {
    _status = null;
    _doneBytes = null;
    _totalBytes = null;
  }

  void _updateProgress(int done, int? total) {
    if (!mounted) return;
    final now = DateTime.now();
    if (_lastProgressUpdate != null &&
        now.difference(_lastProgressUpdate!) <
            const Duration(milliseconds: 120) &&
        done != total) {
      return;
    }
    _lastProgressUpdate = now;
    setState(() {
      _doneBytes = done;
      _totalBytes = total;
      if (_mode == 1) {
        _status = _t('Sending…', '正在傳過去…', '正在传过去…');
      }
    });
  }

  Future<bool> _confirmInspect(List<String> targets) async {
    final inspect = await showHoltDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_t('Inspect incoming data?', '檢查接力資料？', '检查接力数据？')),
        content: Text(
          _t(
            'Source: ${targets.join(', ')}. Holt will download and compare it first; nothing is replaced until you confirm.',
            '來源：${targets.join('、')}。Holt 會先下載並比對，確認前不會覆蓋任何資料。',
            '来源：${targets.join('、')}。Holt 会先下载并比对，确认前不会覆盖任何数据。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(L.get('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_t('Download and compare', '下載並比對', '下载并比对')),
          ),
        ],
      ),
    );
    return inspect == true;
  }

  /// SQL 錯誤後面會跟著整句語法和參數（可能是聊天內容），只留原因。
  static String _errorDetail(Object error) {
    if (error is FormatException) return error.message;
    final reason = error
        .toString()
        .split(RegExp(r'\n|Causing statement|parameters:'))
        .first
        .trim();
    return reason.length > 200 ? '${reason.substring(0, 200)}…' : reason;
  }

  Future<void> _receive() async {
    if (_busy) return;
    final code = _codeController.text.trim();
    List<String> targets;
    try {
      if (!LocalDeviceSyncService.isValidCode(code)) {
        throw const FormatException();
      }
      targets = _linkTargets ?? <String>[_addressController.text.trim()];
      for (final target in targets) {
        LocalDeviceSyncService.parseTarget(target);
      }
    } on FormatException {
      setState(
        () => _error = _t(
          'Enter a private Wi-Fi address and complete code.',
          '請輸入區網位址與完整配對碼。',
          '请输入局域网地址与完整配对码。',
        ),
      );
      return;
    }
    final kept = _received;
    final reused =
        kept != null && kept.code == code && await kept.transfer.file.exists()
        ? kept.transfer
        : null;
    if (reused == null) await _discardReceived();
    if (!mounted) return;
    if (reused == null && !await _confirmInspect(targets)) return;
    if (!mounted) return;
    _received = null;

    LocalSyncTransfer? transfer;
    PreparedSyncBackup? prepared;
    var failed = false;
    var reported = false;
    void report({required bool applied}) {
      final received = transfer;
      if (received == null || reported) return;
      reported = true;
      unawaited(
        LocalDeviceSyncService.reportResult(
          transfer: received,
          code: code,
          applied: applied,
        ),
      );
    }

    try {
      setState(() {
        _busy = true;
        _error = null;
        _doneBytes = null;
        _totalBytes = null;
        _status = _t('Connecting…', '正在連線…', '正在连接…');
      });
      transfer =
          reused ??
          await LocalDeviceSyncService.receiveAny(
            targets: targets,
            code: code,
            onProgress: (done, total) {
              _updateProgress(done, total);
              if (mounted) {
                setState(
                  () => _status = _t(
                    'Receiving encrypted backup…',
                    '正在接收加密備份…',
                    '正在接收加密备份…',
                  ),
                );
              }
            },
          );
      if (!mounted) return;
      setState(
        () => _status = _t('Verifying and comparing…', '正在驗證並比對…', '正在验证并比对…'),
      );
      prepared = await BackupService.prepareEncryptedSyncBundle(
        path: transfer.file.path,
        password: LocalDeviceSyncService.normalizeCode(code),
      );
      final local = await BackupService.loadSyncComparisonData();
      final lastAt = (await LocalDeviceSyncService.status()).lastAt;
      final diff = compareSyncContent(
        localMessages: local.messages,
        remoteMessages: [
          ..._rows(prepared.data['messages']),
          ..._rows(prepared.data['group_messages']),
        ],
        localMemories: local.memories,
        remoteMemories: _rows(prepared.data['memories']),
        localOnlyContent: countLocalOnlyContent(
          localTables: local.content,
          localPreferences: local.preferences,
          remote: prepared.data,
          since: lastAt,
        ),
      );
      if (!mounted) return;
      setState(() => _busy = false);
      final choice = await _showDiff(diff);
      if (choice == _DiffChoice.cancel || choice == null) return;
      if (choice == _DiffChoice.reverse) {
        report(applied: false);
        await prepared.discard();
        prepared = null;
        if (mounted) await _startSending();
        return;
      }
      if (diff.hasLocalOnlyContent && !await _confirmForcedOverwrite()) return;
      if (!mounted) return;
      setState(() {
        _busy = true;
        _status = _t('Saving rollback snapshot…', '正在保存可回滾快照…', '正在保存可回滚快照…');
      });
      await BackupService.savePreSyncBackup();
      if (!mounted) return;
      setState(
        () => _status = _t('Applying received data…', '正在套用接力資料…', '正在应用接力数据…'),
      );
      await prepared.apply();
      prepared = null;
      await LocalDeviceSyncService.markSynchronized(
        generation: transfer.generation,
        writer: transfer.writer,
      );
      report(applied: true);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      unawaited(
        AppErrorLogService.record(
          error: error,
          trigger: 'local_device_sync_receive',
          source: 'storage',
        ),
      );
      if (!mounted) return;
      failed = true;
      final detail = _errorDetail(error);
      // 已經收完才出錯就跟網路無關，要說停在哪一步，別叫人去查 Wi-Fi。
      final stage = _status ?? '';
      setState(
        () => _error = transfer != null
            ? _t(
                'The file arrived, but this step failed: $stage\n$detail',
                '檔案已經收到，但卡在這一步：$stage\n$detail',
                '文件已经收到，但卡在这一步：$stage\n$detail',
              )
            : _t(
                'Sync failed ($detail). Check local-network permission, Wi-Fi, VPN local-network setting, pairing code and sender page.',
                '同步失敗（$detail）。請確認區域網路權限、同一 Wi-Fi、VPN 是否開啟「允許區域網路」、配對碼與發送頁仍開啟。',
                '同步失败（$detail）。请确认局域网权限、同一 Wi-Fi、VPN 是否开启“允许局域网”、配对码与发送页仍开启。',
              ),
      );
    } finally {
      await prepared?.discard();
      if (failed && transfer != null && mounted) {
        _received = (transfer: transfer, code: code);
      } else {
        report(applied: false);
        if (transfer != null && await transfer.file.exists()) {
          await transfer.file.delete();
        }
      }
      if (mounted) {
        setState(() {
          _busy = false;
          // 反向發送時這一頁已經換成發送端的狀態，不能清。
          if (_mode == 2) _clearProgress();
        });
      }
    }
  }

  Iterable<Map<String, Object?>> _rows(Object? value) sync* {
    if (value is! List) return;
    for (final row in value.whereType<Map>()) {
      yield Map<String, Object?>.from(row);
    }
  }

  /// 消息和記憶以外、覆蓋後也會消失或變回對方版本的。
  String _localOnlyText(SyncDiffSummary diff) {
    if (diff.localOnlyContent.isEmpty) return '';
    final items = [
      for (final MapEntry(key: kind, value: count)
          in diff.localOnlyContent.entries)
        '${_contentLabel(kind)} $count',
    ];
    return _t(
      '\n\nAlso only on this device, or newer here: ${items.join(', ')}.',
      '\n\n另外這些只有本機有，或本機比較新：${items.join('、')}。',
      '\n\n另外这些只有本机有，或本机比较新：${items.join('、')}。',
    );
  }

  String _contentLabel(SyncContentKind kind) => switch (kind) {
    SyncContentKind.characters => _t('character profiles', '角色設定', '角色设定'),
    SyncContentKind.personas => _t('your personas', '你的人設', '你的人设'),
    SyncContentKind.diaries => _t('diaries', '日記', '日记'),
    SyncContentKind.notes => _t('sticky notes', '便利貼', '便利贴'),
    SyncContentKind.saved => _t('saved items', '收藏', '收藏'),
    SyncContentKind.stickers => _t('stickers', '表情', '表情'),
    SyncContentKind.timeline => _t('timeline entries', '時間線', '时间线'),
    SyncContentKind.rpStories => _t('RP story entries', 'RP 劇情', 'RP 剧情'),
    SyncContentKind.groups => _t('group settings', '群聊資料', '群聊资料'),
    SyncContentKind.calendar => _t('mood calendar days', '心情日曆與手帳', '心情日历与手帐'),
    SyncContentKind.anniversaries => _t('anniversaries', '紀念日', '纪念日'),
  };

  Future<_DiffChoice?> _showDiff(
    SyncDiffSummary diff,
  ) => showHoltDialog<_DiffChoice>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: Text(_t('Difference check', '接力差異確認', '接力差异确认')),
      content: SingleChildScrollView(
        child: Text(
          _t(
            'Other device adds ${diff.remoteExtraMessages} messages in ${diff.remoteExtraWindows} windows and ${diff.remoteOnlyMemories} memories. This device has ${diff.localUniqueMessages} messages in ${diff.localUniqueWindows} windows and ${diff.localOnlyMemories} memories that would disappear.${_localOnlyText(diff)}',
            '對方多 ${diff.remoteExtraMessages} 則消息、${diff.remoteExtraWindows} 個窗口與 ${diff.remoteOnlyMemories} 條記憶。本機有 ${diff.localUniqueMessages} 則消息、${diff.localUniqueWindows} 個窗口與 ${diff.localOnlyMemories} 條記憶會在覆蓋後消失。${_localOnlyText(diff)}',
            '对方多 ${diff.remoteExtraMessages} 条消息、${diff.remoteExtraWindows} 个窗口与 ${diff.remoteOnlyMemories} 条记忆。本机有 ${diff.localUniqueMessages} 条消息、${diff.localUniqueWindows} 个窗口与 ${diff.localOnlyMemories} 条记忆会在覆盖后消失。${_localOnlyText(diff)}',
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, _DiffChoice.cancel),
          child: Text(L.get('cancel')),
        ),
        if (diff.hasLocalOnlyContent)
          TextButton(
            onPressed: () => Navigator.pop(context, _DiffChoice.reverse),
            child: Text(_t('Send this device instead', '先把這台傳過去', '先把这台传过去')),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _DiffChoice.apply),
          child: Text(
            diff.hasLocalOnlyContent
                ? _t('Still replace…', '仍然覆蓋…', '仍然覆盖…')
                : _t('Apply', '套用', '应用'),
          ),
        ),
      ],
    ),
  );

  Future<bool> _confirmForcedOverwrite() async =>
      await showHoltDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            _t('Replace local-only content?', '確定覆蓋本機獨有內容？', '确定覆盖本机独有内容？'),
          ),
          content: Text(
            _t(
              'A rollback snapshot will be kept for 24 hours.',
              '會先保留一份 24 小時內可還原的同步前快照。',
              '会先保留一份 24 小时内可还原的同步前快照。',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(L.get('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(_t('Replace', '確認覆蓋', '确认覆盖')),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _restorePreSync() async {
    if (_busy) return;
    final confirmed = await showHoltDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_t('Restore pre-sync data?', '還原同步前資料？', '还原同步前数据？')),
        content: Text(
          _t(
            'Current data will be replaced by the snapshot saved before the last sync.',
            '目前資料會被上次同步前的快照覆蓋。',
            '当前数据会被上次同步前的快照覆盖。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(L.get('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_t('Restore', '還原', '还原')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _status = _t('Restoring snapshot…', '正在還原快照…', '正在还原快照…');
    });
    try {
      await BackupService.restorePreSyncBackup();
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _t(
            'Could not restore the snapshot.',
            '無法還原同步前快照。',
            '无法还原同步前快照。',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_t('Copied.', '已複製。', '已复制。'))));
    }
  }

  Future<void> _back() async {
    if (_busy) return;
    if (_host == null) {
      setState(() {
        _mode = 0;
        _error = null;
        _clearProgress();
      });
      return;
    }
    final stop = await showHoltDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          _awaitingResult
              ? _t('Leave now?', '現在離開？', '现在离开？')
              : _t('Stop sending?', '停止發送？', '停止发送？'),
        ),
        content: Text(
          _awaitingResult
              ? _t(
                  'The other device has not replied yet. This device will count it as not relayed.',
                  '對方還沒回報有沒有套用。離開的話，這台會先當作還沒接力。',
                  '对方还没回报有没有应用。离开的话，这台会先当作还没接力。',
                )
              : _t(
                  'The QR and pairing code will stop working.',
                  'QR 與配對碼會立即失效。',
                  'QR 与配对码会立即失效。',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(L.get('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              _awaitingResult
                  ? _t('Leave', '離開', '离开')
                  : _t('Stop', '停止', '停止'),
            ),
          ),
        ],
      ),
    );
    if (stop != true) return;
    await _host?.close();
    if (mounted) {
      setState(() {
        _host = null;
        _pairingCode = null;
        _awaitingResult = false;
        _clearProgress();
        _mode = 0;
      });
    }
  }

  Widget _choice(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(padding: const EdgeInsets.all(16)),
      child: Row(
        children: [
          Icon(icon, color: YanciTheme.accent),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: YanciTheme.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: YanciTheme.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final host = _host;
    // 開始傳了就收起 QR，那份只能用一次。
    final link =
        host == null ||
            _pairingCode == null ||
            _awaitingResult ||
            _doneBytes != null
        ? null
        : LocalDeviceSyncService.buildSyncLink(
            addresses: host.addresses,
            port: host.port,
            code: _pairingCode!,
          );
    final progress =
        _doneBytes != null && _totalBytes != null && _totalBytes! > 0
        ? (_doneBytes! / _totalBytes!).clamp(0.0, 1.0)
        : null;
    return PopScope(
      canPop: !_busy && host == null && _mode == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        backgroundColor: YanciTheme.backgroundGradient.first,
        appBar: AppBar(
          title: Text(_t('QR relay sync', 'QR 接力同步', 'QR 接力同步')),
          backgroundColor: Colors.transparent,
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _t(
                    'Transfer one encrypted copy when changing devices. It does not merge simultaneous edits.',
                    '換設備時接力傳送一份加密資料；不合併兩台同時產生的修改。',
                    '换设备时接力传送一份加密数据；不合并两台同时产生的修改。',
                  ),
                  style: TextStyle(
                    color: YanciTheme.textSecondary,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 14),
                if (_syncStatus != null)
                  Text(
                    _syncStatus!.lastWriter.isEmpty
                        ? _t(
                            'This device has not been relayed yet.',
                            '這台還沒有接力過。',
                            '这台还没有接力过。',
                          )
                        : _syncStatus!.hasUnsyncedChanges
                        ? _t(
                            'This device has changes not relayed yet.',
                            '這台有上次同步後的新內容。',
                            '这台有上次同步后的新内容。',
                          )
                        : _t(
                            'Matches the last relay from ${_syncStatus!.lastWriter}.',
                            '這台與上次由 ${_syncStatus!.lastWriter} 接力的內容一致。',
                            '这台与上次由 ${_syncStatus!.lastWriter} 接力的内容一致。',
                          ),
                    style: TextStyle(
                      color: YanciTheme.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                if (_preSyncAt != null)
                  TextButton.icon(
                    onPressed: _busy ? null : _restorePreSync,
                    icon: const Icon(Icons.restore_rounded),
                    label: Text(
                      _t(
                        'Restore pre-sync snapshot (24h)',
                        '還原同步前快照（24 小時）',
                        '还原同步前快照（24 小时）',
                      ),
                    ),
                  ),
                const SizedBox(height: 14),
                if (_mode == 0) ...[
                  _choice(
                    Icons.qr_code_2_rounded,
                    _t('Send from this device', '從這台設備發送', '从这台设备发送'),
                    _t(
                      'Show a one-use QR code.',
                      '顯示一次性 QR 配對碼。',
                      '显示一次性 QR 配对码。',
                    ),
                    _startSending,
                  ),
                  _choice(
                    Icons.download_rounded,
                    _t('Receive on this device', '在這台設備接收', '在这台设备接收'),
                    _t(
                      'Scan in Holt, use the system camera, or paste a link.',
                      '在 Holt 內掃碼、用系統相機，或貼上連結。',
                      '在 Holt 内扫码、用系统相机，或粘贴链接。',
                    ),
                    () => setState(() => _mode = 2),
                  ),
                ] else if (_mode == 1) ...[
                  if (link != null) ...[
                    Center(child: HoltQrCode(data: link)),
                    const SizedBox(height: 10),
                    Text(
                      _t(
                        'Expires in ${_remainingSeconds ~/ 60}:${(_remainingSeconds % 60).toString().padLeft(2, '0')}',
                        '剩餘 ${_remainingSeconds ~/ 60}:${(_remainingSeconds % 60).toString().padLeft(2, '0')}',
                        '剩余 ${_remainingSeconds ~/ 60}:${(_remainingSeconds % 60).toString().padLeft(2, '0')}',
                      ),
                      textAlign: TextAlign.center,
                    ),
                    TextButton.icon(
                      onPressed: () => _copy(link),
                      icon: const Icon(Icons.copy_rounded),
                      label: Text(_t('Copy link', '複製連結', '复制链接')),
                    ),
                    SelectableText(
                      _pairingCode!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: YanciTheme.accent,
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                      selectionControls: steadySelectionControls,
                    ),
                  ],
                  if (!_delivered && !_awaitingResult && _doneBytes == null)
                    FilledButton(
                      onPressed: _busy ? null : _startSending,
                      child: Text(_t('Generate new QR', '重新產生 QR', '重新生成 QR')),
                    ),
                  if (_delivered)
                    const Icon(Icons.check_circle_outline_rounded, size: 40),
                ] else ...[
                  TextField(
                    controller: _addressController,
                    enabled: !_busy,
                    keyboardType: TextInputType.url,
                    onChanged: (_) => _linkTargets = null,
                    decoration: InputDecoration(
                      labelText: _t('Sender address', '發送端位址', '发送端地址'),
                      hintText: '192.168.1.2:12345',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _codeController,
                    enabled: !_busy,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: _t(
                        'One-time pairing code',
                        '一次性配對碼',
                        '一次性配对码',
                      ),
                    ),
                  ),
                  TextButton.icon(
                    key: const ValueKey('sync-scan-qr'),
                    onPressed: _busy ? null : _scanLink,
                    icon: const Icon(Icons.qr_code_scanner_rounded),
                    label: Text(_t('Scan QR code', '掃描 QR 碼', '扫描 QR 码')),
                  ),
                  TextButton.icon(
                    onPressed: _busy ? null : _pasteLink,
                    icon: const Icon(Icons.content_paste_rounded),
                    label: Text(_t('Paste sync link', '貼上同步連結', '粘贴同步链接')),
                  ),
                  FilledButton(
                    onPressed: _busy ? null : _receive,
                    child: Text(
                      _received == null
                          ? _t('Review incoming data', '檢查接力資料', '检查接力数据')
                          : _t(
                              'Retry with the received file',
                              '用收到的檔案再試一次',
                              '用收到的文件再试一次',
                            ),
                    ),
                  ),
                ],
                if (_status != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _status!,
                    style: TextStyle(color: YanciTheme.textSecondary),
                  ),
                ],
                if (_busy || _awaitingResult || progress != null) ...[
                  const SizedBox(height: 12),
                  Semantics(
                    label: _status,
                    value: progress == null
                        ? null
                        : '${(progress * 100).round()}%',
                    child: LinearProgressIndicator(value: progress),
                  ),
                  if (progress != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '${(progress * 100).toStringAsFixed(0)}%',
                        textAlign: TextAlign.center,
                      ),
                    ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 14),
                  Text(_error!, style: const TextStyle(color: Colors.red)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SyncQrScannerScreen extends StatefulWidget {
  const _SyncQrScannerScreen();

  @override
  State<_SyncQrScannerScreen> createState() => _SyncQrScannerScreenState();
}

class _SyncQrScannerScreenState extends State<_SyncQrScannerScreen> {
  bool _finished = false;

  String _t(String en, String zhTW, String zhCN) =>
      L.pick(en: en, zhTW: zhTW, zhCN: zhCN);

  void _onDetect(BarcodeCapture capture) {
    if (_finished) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue?.trim();
      if (barcode.format != BarcodeFormat.qrCode ||
          raw == null ||
          raw.isEmpty) {
        continue;
      }
      _finished = true;
      unawaited(_playQrScanFeedback());
      Navigator.of(context).pop(raw);
      return;
    }
  }

  static Future<void> _playQrScanFeedback() async {
    try {
      await HapticFeedback.mediumImpact();
    } catch (_) {}
    try {
      final player = AudioPlayer();
      unawaited(
        Future<void>.delayed(const Duration(seconds: 2), () async {
          try {
            await player.dispose();
          } catch (_) {}
        }),
      );
      await player.play(BytesSource(_buildScanChimeWav()), volume: 0.7);
    } catch (_) {
      try {
        await SystemSound.play(SystemSoundType.click);
      } catch (_) {}
    }
  }

  static Uint8List _buildScanChimeWav() {
    const sampleRate = 22050;
    const durationMs = 110;
    const numSamples = sampleRate * durationMs ~/ 1000;
    const dataSize = numSamples * 2;
    final bytes = ByteData(44 + dataSize);
    // RIFF header
    bytes.setUint32(0, 0x52494646, Endian.big); // "RIFF"
    bytes.setUint32(4, 36 + dataSize, Endian.little);
    bytes.setUint32(8, 0x57415645, Endian.big); // "WAVE"
    // fmt chunk
    bytes.setUint32(12, 0x666D7420, Endian.big); // "fmt "
    bytes.setUint32(16, 16, Endian.little);
    bytes.setUint16(20, 1, Endian.little); // PCM
    bytes.setUint16(22, 1, Endian.little); // mono
    bytes.setUint32(24, sampleRate, Endian.little);
    bytes.setUint32(28, sampleRate * 2, Endian.little);
    bytes.setUint16(32, 2, Endian.little);
    bytes.setUint16(34, 16, Endian.little);
    // data chunk
    bytes.setUint32(36, 0x64617461, Endian.big); // "data"
    bytes.setUint32(40, dataSize, Endian.little);
    for (var i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final env = math.sin(math.pi * i / numSamples);
      final freq = i < numSamples ~/ 2 ? 1174.66 : 1567.98;
      final sample = (math.sin(2 * math.pi * freq * t) * env * 14000).round();
      bytes.setInt16(44 + i * 2, sample.clamp(-32768, 32767), Endian.little);
    }
    return bytes.buffer.asUint8List();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(_t('Scan relay QR', '掃描接力 QR 碼', '扫描接力 QR 码')),
        foregroundColor: Colors.white,
        backgroundColor: Colors.black,
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            onDetect: _onDetect,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Text(
                  error.errorCode == MobileScannerErrorCode.permissionDenied
                      ? _t(
                          'Camera permission is required. Allow it in system settings, then open the scanner again.',
                          '需要相機權限。請到系統設定允許後，再重新打開掃碼頁。',
                          '需要相机权限。请到系统设置允许后，再重新打开扫码页。',
                        )
                      : _t('Could not start the camera.', '無法啟動相機。', '无法启动相机。'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, height: 1.5),
                ),
              ),
            ),
          ),
          IgnorePointer(
            child: Center(
              child: Semantics(
                label: _t(
                  'Place the relay QR code inside the frame',
                  '請將接力 QR 碼放進框內',
                  '请将接力 QR 码放进框内',
                ),
                child: Container(
                  width: 244,
                  height: 244,
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.white, width: 2),
                    borderRadius: BorderRadius.circular(22),
                  ),
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: SafeArea(
              minimum: const EdgeInsets.fromLTRB(24, 24, 24, 28),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: .62),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                  child: Text(
                    _t(
                      'Point at the one-use QR code shown on the sending device.',
                      '對準發送端顯示的一次性 QR 碼。',
                      '对准发送端显示的一次性 QR 码。',
                    ),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, height: 1.35),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
