import 'package:flutter/material.dart';

import '../services/google_service_account_auth.dart';
import '../services/locale_strings.dart';
import '../services/vertex_claude_service.dart';
import '../theme/app_theme.dart';
import 'api_key_field.dart';

class ApiVertexAiSettingsCard extends StatelessWidget {
  final TextEditingController serviceAccountJsonController;
  final TextEditingController projectIdController;
  final TextEditingController locationController;
  final bool obscureServiceAccountJson;
  final Color borderColor;
  final ValueChanged<String> onServiceAccountJsonChanged;
  final ValueChanged<String> onProjectIdChanged;
  final ValueChanged<String> onLocationChanged;
  final VoidCallback onToggleObscureServiceAccountJson;
  final VoidCallback onImportJsonFile;

  const ApiVertexAiSettingsCard({
    super.key,
    required this.serviceAccountJsonController,
    required this.projectIdController,
    required this.locationController,
    required this.obscureServiceAccountJson,
    required this.borderColor,
    required this.onServiceAccountJsonChanged,
    required this.onProjectIdChanged,
    required this.onLocationChanged,
    required this.onToggleObscureServiceAccountJson,
    required this.onImportJsonFile,
  });

  Widget _buildGlassCard({required Widget child}) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: YanciTheme.spacingMd,
        vertical: YanciTheme.spacingXs,
      ),
      decoration: BoxDecoration(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(YanciTheme.radiusMd),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: child,
    );
  }

  InputDecoration _textFieldDecoration({
    required String hintText,
    double? fontSize,
  }) {
    final hintStyle = YanciTheme.bodySmall.copyWith(
      color: YanciTheme.textSecondary.withValues(alpha: 0.4),
    );
    return InputDecoration(
      hintText: hintText,
      hintStyle: fontSize == null
          ? hintStyle
          : hintStyle.copyWith(fontSize: fontSize),
      border: InputBorder.none,
      contentPadding: const EdgeInsets.symmetric(vertical: 12),
      isDense: true,
    );
  }

  Widget _buildDivider() {
    return Divider(
      color: YanciTheme.textSecondary.withValues(alpha: 0.1),
      height: 1,
    );
  }

  Widget _buildQuickChips({
    required List<String> values,
    required String current,
    required ValueChanged<String> onSelected,
  }) {
    final normalizedCurrent = current.trim().toLowerCase();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: values
            .map((value) {
              final selected = value.toLowerCase() == normalizedCurrent;
              return GestureDetector(
                onTap: () => onSelected(value),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? YanciTheme.accent.withValues(alpha: 0.14)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: selected
                          ? YanciTheme.accent.withValues(alpha: 0.55)
                          : YanciTheme.textSecondary.withValues(alpha: 0.22),
                      width: 0.8,
                    ),
                  ),
                  child: Text(
                    value,
                    style: YanciTheme.bodySmall.copyWith(
                      fontSize: 11,
                      color: selected
                          ? YanciTheme.accent
                          : YanciTheme.textSecondary,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
              );
            })
            .toList(growable: false),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final parsed = GoogleServiceAccountCredentials.tryParse(
      serviceAccountJsonController.text,
    );

    return _buildGlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: ApiKeyField(
                  controller: serviceAccountJsonController,
                  hintText: L.pick(
                    en: 'Service Account JSON (paste or import)',
                    zhTW: 'Service Account JSON（貼上內容或匯入檔案）',
                    zhCN: 'Service Account JSON（粘贴内容或导入文件）',
                  ),
                  obscureText: obscureServiceAccountJson,
                  onChanged: onServiceAccountJsonChanged,
                  onToggleObscure: onToggleObscureServiceAccountJson,
                ),
              ),
              TextButton.icon(
                onPressed: onImportJsonFile,
                style: TextButton.styleFrom(
                  foregroundColor: YanciTheme.accent,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.upload_file_rounded, size: 16),
                label: Text(
                  L.pick(en: 'Import', zhTW: '匯入 JSON', zhCN: '导入 JSON'),
                  style: YanciTheme.bodySmall.copyWith(
                    fontSize: 11.5,
                    color: YanciTheme.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (serviceAccountJsonController.text.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                parsed != null
                    ? L.pick(
                        en: 'Parsed: ${parsed.clientEmail}',
                        zhTW: '已識別服務帳戶：${parsed.clientEmail}',
                        zhCN: '已识别服务账号：${parsed.clientEmail}',
                      )
                    : L.pick(
                        en: 'Invalid Service Account JSON (needs client_email and private_key)',
                        zhTW: 'JSON 格式無效（需包含 client_email 與 private_key）',
                        zhCN: 'JSON 格式无效（需包含 client_email 与 private_key）',
                      ),
                style: YanciTheme.bodySmall.copyWith(
                  fontSize: 11,
                  color: parsed != null
                      ? Colors.green.withValues(alpha: 0.85)
                      : Colors.orangeAccent,
                ),
              ),
            ),
          _buildDivider(),
          TextField(
            controller: projectIdController,
            style: YanciTheme.bodyText.copyWith(fontSize: 13),
            onChanged: onProjectIdChanged,
            decoration: _textFieldDecoration(
              hintText: L.pick(
                en: 'Project ID (optional — auto-read from JSON)',
                zhTW: 'Project ID（可留空，會自動從 JSON 讀取）',
                zhCN: 'Project ID（可留空，会自动从 JSON 读取）',
              ),
              fontSize: 11.5,
            ),
          ),
          _buildDivider(),
          TextField(
            controller: locationController,
            style: YanciTheme.bodyText.copyWith(fontSize: 13),
            onChanged: onLocationChanged,
            decoration: _textFieldDecoration(
              hintText: 'Location (default: global)',
              fontSize: 11.5,
            ),
          ),
          _buildQuickChips(
            values: VertexClaudeService.commonLocations,
            current: locationController.text,
            onSelected: (loc) {
              locationController.text = loc;
              onLocationChanged(loc);
            },
          ),
        ],
      ),
    );
  }
}
