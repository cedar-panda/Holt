import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/screens/chat_screen.dart';

void main() {
  test(
    'adaptive multi-bubble has one effective policy for every render phase',
    () {
      expect(
        splitReplyActiveForStyle(
          splitReplyEnabled: false,
          splitReplyAdaptiveEnabled: true,
          aiBubbleFlat: false,
        ),
        isTrue,
      );
      expect(
        splitReplyActiveForStyle(
          splitReplyEnabled: false,
          splitReplyAdaptiveEnabled: true,
          aiBubbleFlat: true,
        ),
        isFalse,
      );
    },
  );
}
