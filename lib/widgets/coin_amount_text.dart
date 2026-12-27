import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class CoinAmountText extends StatelessWidget {
  const CoinAmountText(this.amount, {super.key, this.color});

  final int amount;

  /// null＝主題重點色。
  final Color? color;

  static const Duration rollDuration = Duration(milliseconds: 450);

  @override
  Widget build(BuildContext context) {
    // 跟主題 accent 走，和貝殼圖示一致；數字用襯線展示字。
    final style = YanciTheme.numeralSerif.copyWith(color: color);

    return Semantics(
      label: amount.toString(),
      child: ExcludeSemantics(
        // 數字變動時滾過去；首次出現不滾（begin 為 null 時從 end 起算）。
        child: TweenAnimationBuilder<int>(
          tween: IntTween(end: amount),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : rollDuration,
          curve: Curves.easeOutCubic,
          builder: (context, value, _) => Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              for (final char in value.toString().split(''))
                Text(char, style: style),
            ],
          ),
        ),
      ),
    );
  }
}
