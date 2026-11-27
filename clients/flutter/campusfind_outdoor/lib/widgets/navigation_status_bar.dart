import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/theme.dart';
import '../viewmodels/navigation_view_model.dart';
import '../utils/navigation_display.dart';
import 'navigation_instruction_strip.dart';

/// The navigation status bar shown during a live session
/// (ORIGINAL PHASE 7 — extracted verbatim from MapScreen so the state-aware
/// label/icon projection is testable).
///
/// Exposure only: the icon and label switch on the canonical state; the
/// Phase 5 floor-transition blackout text and the rerouting line behave
/// exactly as before. The segment instruction strip (Phase 3 model) renders
/// inside the same card when the route carries segments.
class NavigationStatusBar extends StatelessWidget {
  const NavigationStatusBar({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<NavigationViewModel>(
      builder: (context, nav, _) {
        final arrived = nav.isArrived;
        final colors = context.appColors;
        return Container(
          padding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 10,
          ),
          decoration: BoxDecoration(
            color: colors.cardBackground,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colors.cardBorder),
            boxShadow: [
              BoxShadow(
                color: colors.shadow,
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            children: [
              Icon(
                _statusIcon(nav),
                size: 16,
                color: _statusIconColor(nav, colors),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      navigationStatusLabel((
                        state: nav.navigationState,
                        destinationName: nav.destinationSpace?.name,
                        pauseMessage: nav.pauseMessage,
                        rerouteFailed: nav.rerouteFailed,
                        isActive: nav.isActive,
                        positioningStatus: nav.positioningStatus,
                      )),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight:
                            arrived ? FontWeight.w700 : FontWeight.w600,
                        color: arrived ? colors.success : colors.textPrimary,
                      ),
                    ),
                    NavigationInstructionStrip(nav: nav),
                    if (nav.isRerouting)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          'Recalculating route...',
                          style: TextStyle(
                            fontSize: 10,
                            color: colors.danger,
                          ),
                        ),
                      ),
                    if (nav.isPartialRoute)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          nav.activeRoute?.partialRouteWarning ??
                              'Route incomplete — follow the available path and '
                                  'navigate manually where needed',
                          style: TextStyle(
                            fontSize: 10,
                            color: colors.warning,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  IconData _statusIcon(NavigationViewModel nav) {
    if (nav.isArrived) return Icons.check_circle;
    if (nav.isPaused) return Icons.gps_off;
    return nav.subState == NavigationSubState.indoor
        ? Icons.wifi
        : nav.subState == NavigationSubState.transitioning
            ? Icons.swap_vert
            : Icons.gps_fixed;
  }

  Color _statusIconColor(NavigationViewModel nav, AppSemanticColors colors) {
    if (nav.isArrived) return colors.success;
    if (nav.isPaused) return colors.warning;
    return nav.subState == NavigationSubState.indoor
        ? colors.info
        : nav.subState == NavigationSubState.transitioning
            ? colors.warning
            : AppTheme.primary;
  }
}
