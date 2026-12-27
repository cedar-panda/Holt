import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/widgets/chat_backdrop.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('a warmed character is ready before the chat opens', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (value) {
            context = value;
            return const SizedBox();
          },
        ),
      ),
    );
    expect(ChatBackdrop.peekCharacter('char-a'), isNull);
    expect(ChatBackdrop.peekCharacter(null), isNull);

    await tester.runAsync(() => ChatBackdrop.warmCharacter(context, 'char-a'));

    final ready = ChatBackdrop.peekCharacter('char-a');
    expect(ready, isNotNull);
    expect(ready!.preset, isNull);
    expect(ChatBackdrop.peekGroup('char-a'), isNull);
  });
}
