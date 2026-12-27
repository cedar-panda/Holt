// ignore_for_file: invalid_use_of_protected_member

part of 'chat_screen.dart';

/// 右滑引用、雙擊看時間、互貼。
extension _ChatQuoteStampMethods on _ChatScreenState {
  /// 兩則訊息隔這麼久，中間才橫著標時間。
  static const Duration _timeBlockGap = Duration(minutes: 5);
  static const int _stampExcerptLength = 24;

  // ═══ 引用 ═══

  /// 這顆氣泡看得到的字；純圖片／純表情給一個代稱。
  String _bubblePlainText(
    String raw, {
    required bool isUser,
    required bool hasImage,
  }) {
    final shown = MarriageService.stripHiddenCertMetadata(raw);
    // 使用者自己打的方括號是正文，只有角色的才是聲音標籤。
    final text =
        (isUser
                ? TtsService.stripFunctionalMarkers(shown)
                : VoiceStripParser.preview(shown))
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
    if (text.isNotEmpty) return text;
    return hasImage
        ? L.pick(en: '[photo]', zhTW: '[圖片]', zhCN: '[图片]')
        : L.pick(en: '[sticker]', zhTW: '[表情]', zhCN: '[表情]');
  }

  static String _clip(String text, int maxLength) =>
      text.characters.length <= maxLength
      ? text
      : '${text.characters.take(maxLength)}…';

  void _quoteItem(_DisplayItem item) {
    _refreshChatState(
      () => _pendingQuote = MessageQuote(
        fromUser: item.isUser,
        text: _clip(
          _bubblePlainText(
            item.text,
            isUser: item.isUser,
            hasImage: item.imagePaths.isNotEmpty,
          ),
          MessageQuote.maxLength,
        ),
      ),
    );
    _composerFocus.requestFocus();
  }

  Widget _buildPendingQuote(MessageQuote quote) => Padding(
    key: const ValueKey('pending-quote'),
    padding: const EdgeInsets.fromLTRB(20, 2, 8, 0),
    child: Row(
      children: [
        Expanded(
          child: MessageQuoteLine(
            quote: quote,
            color: _boundChatForeground?.secondary,
          ),
        ),
        IconButton(
          tooltip: L.pick(en: 'Cancel reply', zhTW: '取消回覆', zhCN: '取消回复'),
          onPressed: () => _refreshChatState(() => _pendingQuote = null),
          constraints: const BoxConstraints.tightFor(width: 44, height: 36),
          padding: EdgeInsets.zero,
          icon: Icon(
            Icons.close_rounded,
            size: 16,
            color:
                _boundChatForeground?.secondary ??
                YanciTheme.textSecondary.withValues(alpha: 0.5),
          ),
        ),
      ],
    ),
  );

  /// 已送出的那則：引用掛在使用者氣泡右上方，對齊氣泡右緣。
  Widget _buildSentQuote(MessageQuote quote, {Color? color}) => Padding(
    padding: EdgeInsets.fromLTRB(
      MediaQuery.sizeOf(context).width * 0.2,
      6,
      YanciTheme.spacingMd + 6 + (_showChatAvatar ? 48 : 0),
      0,
    ),
    child: Align(
      alignment: Alignment.centerRight,
      child: MessageQuoteLine(quote: quote, color: color),
    ),
  );

  // ═══ 時間 ═══

  void _toggleMessageTime(int messageId) => _refreshChatState(() {
    if (!_shownTimeIds.remove(messageId)) _shownTimeIds.add(messageId);
  });

  bool _startsTimeBlock(List<_DisplayItem> items, int index) {
    final sentAt = items[index].sentAt;
    if (sentAt == null) return false;
    for (var i = index - 1; i >= 0; i--) {
      final previous = items[i].sentAt;
      if (previous == null) continue;
      return sentAt.difference(previous) >= _timeBlockGap;
    }
    return true;
  }

  /// user 隔天（按日期）回到這個窗口的第一則。只看 user 自己的上一則：
  /// 中間角色主動發過消息也一樣算。
  bool _startsNewDay(List<_DisplayItem> items, int index) {
    final item = items[index];
    final sentAt = item.sentAt;
    if (!item.isUser || sentAt == null) return false;
    for (var i = index - 1; i >= 0; i--) {
      final previous = items[i].sentAt;
      if (previous == null || !items[i].isUser) continue;
      // 半夜連著聊、剛好跨過零點的不算。
      return sentAt.difference(previous) >= _timeBlockGap &&
          ConversationTimeContext.calendarDaysBetween(previous, sentAt) >= 1;
    }
    return false;
  }

  /// 日期一直寫出來；平常的時間標籤當天只寫幾點，隔幾天回來看不出來。
  Widget _buildDayDivider(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    final clock = '${two(time.hour)}:${two(time.minute)}';
    final weekday = L
        .pick(
          en: 'Mon|Tue|Wed|Thu|Fri|Sat|Sun',
          zhTW: '週一|週二|週三|週四|週五|週六|週日',
          zhCN: '周一|周二|周三|周四|周五|周六|周日',
        )
        .split('|')[time.weekday - 1];
    final isThisYear = time.year == DateTime.now().year;
    final date = L.pick(
      en: '${isThisYear ? '' : '${time.year}/'}${time.month}/${time.day}',
      zhTW: '${isThisYear ? '' : '${time.year}年'}${time.month}月${time.day}日',
      zhCN: '${isThisYear ? '' : '${time.year}年'}${time.month}月${time.day}日',
    );
    return _buildLineLabel('$date $weekday $clock');
  }

  Widget _buildTimeDivider(DateTime time) {
    final now = DateTime.now();
    final days = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(time.year, time.month, time.day)).inDays;
    final clock =
        '${time.hour.toString().padLeft(2, '0')}:'
        '${time.minute.toString().padLeft(2, '0')}';
    final label = switch (days) {
      0 => clock,
      1 => L.pick(en: 'Yesterday $clock', zhTW: '昨天 $clock', zhCN: '昨天 $clock'),
      _ when time.year == now.year => '${time.month}/${time.day} $clock',
      _ => '${time.year}/${time.month}/${time.day} $clock',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 10.5,
          color:
              _boundChatForeground?.secondary ??
              YanciTheme.textSecondary.withValues(alpha: 0.5),
          fontFamily: YanciTheme.fontFamily,
        ),
      ),
    );
  }

  // ═══ 貼貼 ═══

  List<MessageStamp> _stampsForPart(
    Message message, {
    required int part,
    required int partCount,
  }) => <MessageStamp>[
    for (final stamp in message.stamps)
      // 拆法可能跟貼的時候不同（換顯示模式、編輯過），超出的歸到最後一顆。
      if (stamp.part.clamp(0, partCount - 1) == part) stamp,
  ];

  Future<void> _saveStamps(int messageId, List<MessageStamp> stamps) async {
    await DatabaseHelper.updateMessageStamps(messageId, stamps);
    if (!mounted) return;
    _refreshChatState(() {
      for (final messages in <List<Message>>[_messages, _olderMessages]) {
        final index = messages.indexWhere((m) => m.id == messageId);
        if (index >= 0) messages[index] = messages[index].withStamps(stamps);
      }
    });
  }

  Message? _loadedMessage(int messageId) => _messages
      .followedBy(_olderMessages)
      .where((m) => m.id == messageId)
      .firstOrNull;

  Future<void> _stampCharacterBubble(
    _DisplayItem item,
    String face,
    Offset position,
  ) async {
    final message = _loadedMessage(item.dbMessageId!);
    if (message == null) return;
    await _saveStamps(item.dbMessageId!, <MessageStamp>[
      ...message.stamps,
      MessageStamp.place(
        face: face,
        fromUser: true,
        x: position.dx,
        y: position.dy,
        part: item.part,
        untold: true,
      ),
    ]);
  }

  Future<void> _removeStamp(int messageId, MessageStamp stamp) async {
    final message = _loadedMessage(messageId);
    if (message == null) return;
    await _saveStamps(messageId, <MessageStamp>[
      for (final item in message.stamps)
        if (item.id != stamp.id) item,
    ]);
  }

  /// 被貼的那顆氣泡上的字。
  String _stampedLine(Message message, int part) {
    final parts = _splitReplyActive && message.splitMode
        ? splitReplyParagraphs(MessageStamp.strip(message.text))
        : const <String>[];
    return _clip(
      _bubblePlainText(
        parts.length > 1
            ? parts[part.clamp(0, parts.length - 1)]
            : message.text,
        isUser: message.isUser,
        hasImage: message.imagePaths.isNotEmpty,
      ),
      _stampExcerptLength,
    );
  }

  /// 貼的當下不請求回覆，等使用者說下一句話時，把這之前貼的寫成一則隱藏的
  /// 使用者訊息排在那句前面。還沒說就撕掉的不算。
  Future<void> _insertStampEvent() async {
    final stamped = await DatabaseHelper.getMessagesWithUntoldStamps(
      widget.conversationId,
    );
    final events = <(int, String)>[
      for (final message in stamped)
        for (final stamp in message.stamps)
          if (stamp.untold)
            (
              stamp.id,
              MessageStamp.userEvent(
                stamp.face,
                _stampedLine(message, stamp.part),
              ),
            ),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    if (events.isEmpty) return;
    final pending = Message(
      conversationId: widget.conversationId,
      characterId: _activeCharacterId,
      userPersonaId: _userPersona?.id,
      userPersonaSnapshot: _userPersona?.toPromptSnapshot() ?? '',
      text: events.map((event) => event.$2).join('\n'),
      isUser: true,
    );
    final id = await DatabaseHelper.insertMessage(pending);
    if (mounted) {
      final event = Message.fromMap(<String, dynamic>{
        ...pending.toMap(),
        'id': id,
      });
      _refreshChatState(() => _messages.add(event));
    }
    for (final message in stamped) {
      await _saveStamps(message.id!, <MessageStamp>[
        for (final stamp in message.stamps) stamp.told,
      ]);
    }
  }

  /// 角色這輪回覆裡的貼貼，貼到使用者最近那句看得見的話上。重新生成同一輪
  /// 會先撕掉上次貼的，不會越貼越多。
  Future<void> _applyCharacterStamps(String reply) async {
    final faces = MessageStamp.facesIn(reply);
    if (faces.isEmpty) return;
    final target = _messages
        .where(
          (m) =>
              m.isUser &&
              m.id != null &&
              !m.isStampEvent &&
              !m.isWindowContinueMarker &&
              !m.isRpChapterContinuation &&
              !_ChatScreenState._callActionRe.hasMatch(m.text.trim()),
        )
        .lastOrNull;
    if (target == null) return;
    await _saveStamps(target.id!, <MessageStamp>[
      for (final stamp in target.stamps)
        if (stamp.fromUser) stamp,
      MessageStamp.scatter(faces.first),
    ]);
  }

  /// 只貼了一張、沒有說話的回覆：貼紙已經在對方氣泡上，不再畫空氣泡。
  bool _isStampOnlyReply(Message message) =>
      !message.isUser &&
      message.imagePaths.isEmpty &&
      MessageStamp.facesIn(message.text).isNotEmpty &&
      VisibleModelOutput.finalOnly(MessageStamp.strip(message.text)).isEmpty;
}
