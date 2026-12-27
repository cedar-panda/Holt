import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/email_draft.dart';

enum EmailDraftApp { systemMail, gmail }

class EmailDraftLauncher {
  const EmailDraftLauncher._();

  static const String _lastAppKey = 'email_draft_last_app_v1';

  static Uri buildUri(
    EmailDraft draft, {
    EmailDraftApp app = EmailDraftApp.systemMail,
  }) {
    final query =
        <String, String>{
              if (app == EmailDraftApp.gmail && draft.to.isNotEmpty)
                'to': draft.to,
              if (draft.subject.isNotEmpty) 'subject': draft.subject,
              if (draft.body.isNotEmpty) 'body': draft.body,
            }.entries
            .map(
              (entry) =>
                  '${Uri.encodeComponent(entry.key)}=${Uri.encodeComponent(entry.value)}',
            )
            .join('&');
    if (app == EmailDraftApp.gmail) {
      return Uri.parse('googlegmail:///co${query.isEmpty ? '' : '?$query'}');
    }
    return Uri(
      scheme: 'mailto',
      path: draft.to,
      // `queryParameters` follows HTML form encoding and turns spaces into
      // `+`. Some Gmail compose intents preserve those plus signs literally,
      // so mailto values use RFC-style percent encoding instead.
      query: query.isEmpty ? null : query,
    );
  }

  static Future<List<EmailDraftApp>> availableApps() async {
    final apps = <EmailDraftApp>[];
    if (await canLaunchUrl(Uri.parse('mailto:'))) {
      apps.add(EmailDraftApp.systemMail);
    }
    if (await canLaunchUrl(Uri.parse('googlegmail:///co'))) {
      apps.add(EmailDraftApp.gmail);
    }
    return apps;
  }

  static Future<EmailDraftApp?> lastApp() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_lastAppKey);
    for (final app in EmailDraftApp.values) {
      if (app.name == stored) return app;
    }
    return null;
  }

  static Future<void> saveLastApp(EmailDraftApp app) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastAppKey, app.name);
  }

  static Future<bool> open(
    EmailDraft draft, {
    EmailDraftApp app = EmailDraftApp.systemMail,
  }) async {
    final uri = buildUri(draft, app: app);
    if (!await canLaunchUrl(uri)) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
