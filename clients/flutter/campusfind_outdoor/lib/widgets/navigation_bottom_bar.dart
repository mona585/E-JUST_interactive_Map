import 'package:flutter/material.dart';

import '../config/theme.dart';

/// Compact navigation bar shown in place of the dynamic content panel while
/// a navigation session is ACTIVE (Navigation Refinement).
///
/// Minimal chrome so the map gets maximum space:
///  * leading pulsing-style indicator + "Navigation active" label,
///  * trailing expand control — re-opens the full dynamic panel WITHOUT
///    ending navigation (the panel offers the minimize control to come back),
///  * trailing close control — ends navigation through the EXISTING
///    `NavigationViewModel.terminateNavigation` flow (wired by MainShell).
///
/// Tapping anywhere on the bar body also expands the panel.
class NavigationBottomBar extends StatelessWidget {
  const NavigationBottomBar({
    super.key,
    required this.onClose,
    required this.onExpand,
    this.subtitle,
  });

  /// Ends the session via existing termination/cleanup flows.
  final VoidCallback onClose;

  /// Re-opens the dynamic panel; navigation must stay active.
  final VoidCallback onExpand;

  /// Optional one-line status (e.g. current floor / destination name).
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: Material(
          color: colors.cardBackground,
          borderRadius: BorderRadius.circular(16),
          elevation: 6,
          shadowColor: colors.shadow,
          child: InkWell(
            onTap: onExpand,
            borderRadius: BorderRadius.circular(16),
            child: Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: colors.cardBorder),
              ),
              child: Row(
                children: [
                  const SizedBox(width: 6),
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: colors.success.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(Icons.navigation,
                        size: 18, color: colors.success),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Navigation active',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                                color: colors.textPrimary)),
                        if (subtitle != null && subtitle!.isNotEmpty)
                          Text(subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 11,
                                  color: colors.textTertiary)),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Open panel',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.keyboard_arrow_up,
                        size: 22, color: colors.textSecondary),
                    onPressed: onExpand,
                  ),
                  IconButton(
                    tooltip: 'End directions',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.close, size: 22, color: colors.danger),
                    onPressed: onClose,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
