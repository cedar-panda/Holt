import 'package:flutter/services.dart';

import 'locale_strings.dart';

enum LegalDocument {
  terms,
  disclaimer;

  String get title => switch (this) {
    terms => L.pick(en: 'Terms of use', zhTW: '使用條款', zhCN: '使用条款'),
    disclaimer => L.pick(en: 'Disclaimer', zhTW: '免責聲明', zhCN: '免责声明'),
  };

  String get asset {
    final language = L.pick(en: 'en', zhTW: 'zh-TW', zhCN: 'zh-CN');
    return 'assets/legal/$name.$language.txt';
  }

  Future<String> load() => rootBundle.loadString(asset);
}
