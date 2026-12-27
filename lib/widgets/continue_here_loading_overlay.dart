import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'orbit_loading_indicator.dart';

class ContinueHereLoadingOverlay extends StatelessWidget {
  const ContinueHereLoadingOverlay({
    super.key,
    required this.title,
    required this.detail,
  });

  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        ModalBarrier(
          key: const ValueKey('continue-here-loading-barrier'),
          dismissible: false,
          color: Colors.black.withValues(alpha: YanciTheme.isDark ? .24 : .12),
        ),
        SafeArea(
          child: Center(
            child: Semantics(
              container: true,
              liveRegion: true,
              label: '$title $detail',
              child: ExcludeSemantics(
                child: Material(
                  key: const ValueKey('continue-here-loading-card'),
                  color: Colors.transparent,
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 320),
                    margin: const EdgeInsets.symmetric(horizontal: 28),
                    padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
                    decoration: BoxDecoration(
                      color: YanciTheme.themedOverlaySurface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: YanciTheme.themedOverlayBorder,
                        width: .8,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: YanciTheme.isDark ? .22 : .10,
                          ),
                          blurRadius: 24,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        OrbitLoadingIndicator(
                          size: 24,
                          color: YanciTheme.accent,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                style: TextStyle(
                                  color: YanciTheme.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  fontFamily: YanciTheme.fontFamily,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                detail,
                                style: TextStyle(
                                  color: YanciTheme.textSecondary,
                                  fontSize: 12,
                                  height: 1.35,
                                  fontFamily: YanciTheme.fontFamily,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
