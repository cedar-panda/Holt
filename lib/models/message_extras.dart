import 'dart:convert';
import 'dart:math' as math;

/// 這則訊息在回覆哪一句（右滑氣泡引用）。只存當時看得到的那句話，
/// 原訊息之後被編輯或刪除，引用不跟著變。
class MessageQuote {
  const MessageQuote({required this.fromUser, required this.text});

  static const int maxLength = 120;

  /// true＝引用的是使用者自己說過的話。
  final bool fromUser;
  final String text;

  /// 模型看到的前綴。不隨介面語言改變，否則會動到已送出的快取前綴。
  String get promptPrefix =>
      fromUser ? '（接著我自己說的「$text」）\n' : '（回覆你說的「$text」）\n';

  String encode() => jsonEncode(<String, Object?>{'u': fromUser, 't': text});

  static MessageQuote? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw);
      if (map is Map && map['t'] is String) {
        return MessageQuote(
          fromUser: map['u'] == true,
          text: map['t'] as String,
        );
      }
    } on FormatException {
      // 引用只是附加資訊，壞掉就當沒有，不能讓整則訊息打不開。
    }
    return null;
  }
}

/// 啪地貼在氣泡上的 emoji／顏文字。
class MessageStamp {
  const MessageStamp({
    required this.id,
    required this.face,
    required this.fromUser,
    required this.x,
    required this.y,
    required this.angle,
    this.part = 0,
    this.untold = false,
  });

  /// 角度由 app 決定，貼下去就固定。
  factory MessageStamp.place({
    required String face,
    required bool fromUser,
    required double x,
    required double y,
    int part = 0,
    bool untold = false,
  }) => MessageStamp(
    id: DateTime.now().microsecondsSinceEpoch,
    face: face,
    fromUser: fromUser,
    x: x,
    y: y,
    angle: (math.Random().nextDouble() - 0.5) * _maxAngle * 2,
    part: part,
    untold: untold,
  );

  /// 角色自己貼：挑上緣或下緣的左右兩側，不蓋住中間的字。
  factory MessageStamp.scatter(String face) {
    final random = math.Random();
    final side = random.nextDouble() * 0.18;
    return MessageStamp.place(
      face: face,
      fromUser: false,
      x: random.nextBool() ? side : 1 - side,
      y: random.nextBool() ? 0.02 : 0.98,
    );
  }

  static const double _maxAngle = 0.42;

  /// 貼下去的時刻（微秒），也當識別碼。
  final int id;
  final String face;
  final bool fromUser;

  /// 中心點在氣泡裡的位置，0～1。
  final double x;
  final double y;
  final double angle;

  /// 多氣泡回覆的第幾顆。
  final int part;

  /// 使用者貼了、還沒跟角色說；下一句話送出時一起帶過去。
  final bool untold;

  MessageStamp get told => MessageStamp(
    id: id,
    face: face,
    fromUser: fromUser,
    x: x,
    y: y,
    angle: angle,
    part: part,
  );

  bool get isFresh => DateTime.now().microsecondsSinceEpoch - id < 1500 * 1000;

  /// 模型貼貼的寫法：`[stamp:(^o^)]`。表情本身可以帶一對中括號（`[o_o]`）。
  static const String _tagSource =
      r'\[stamp:((?:\[[^\[\]\n]*\]|[^\[\]\n]){1,60})\]';
  static final RegExp _tag = RegExp(_tagSource);
  static final RegExp _tagOrPartial = RegExp('$_tagSource|\\[stamp:[^\\n]*\$');

  static List<String> facesIn(String text) => <String>[
    for (final match in _tag.allMatches(text))
      if (match.group(1)!.trim().isNotEmpty) match.group(1)!.trim(),
  ];

  /// 拿掉標記（含串流到一半的）。
  static String strip(String text) => text.contains('[stamp:')
      ? text.replaceAll(_tagOrPartial, '').trimRight()
      : text;

  static const String userEventPrefix = '[user_stamp:';

  /// 使用者貼了角色的氣泡，寫給模型看的一行；畫面上不顯示。
  static String userEvent(String face, String bubbleText) =>
      '$userEventPrefix$face|$bubbleText]';

  static const String _untoldKey = 'n';

  /// 用來從資料庫挑出還有 [untold] 貼貼的訊息。
  static const String untoldMarker = '"$_untoldKey":1';

  static String encodeAll(List<MessageStamp> stamps) => stamps.isEmpty
      ? ''
      : jsonEncode(<Object?>[
          for (final stamp in stamps)
            <String, Object?>{
              'id': stamp.id,
              'f': stamp.face,
              'u': stamp.fromUser,
              'x': stamp.x,
              'y': stamp.y,
              'a': stamp.angle,
              'p': stamp.part,
              if (stamp.untold) _untoldKey: 1,
            },
        ]);

  static List<MessageStamp> decodeAll(String? raw) {
    if (raw == null || raw.isEmpty) return const <MessageStamp>[];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const <MessageStamp>[];
      return <MessageStamp>[
        for (final map in list.whereType<Map>())
          if (map['f'] is String && map['id'] is int)
            MessageStamp(
              id: map['id'] as int,
              face: map['f'] as String,
              fromUser: map['u'] == true,
              x: (map['x'] as num?)?.toDouble() ?? 1,
              y: (map['y'] as num?)?.toDouble() ?? 0,
              angle: (map['a'] as num?)?.toDouble() ?? 0,
              part: (map['p'] as num?)?.toInt() ?? 0,
              untold: map[_untoldKey] == 1,
            ),
      ];
    } on FormatException {
      return const <MessageStamp>[];
    }
  }
}
