import 'package:flutter/material.dart';

import '../config/theme.dart';

/// Floating map controls (recenter, zoom, reload).
///
/// PHASE 8: the former search button is gone — search lives in the top bar.
class MapControls extends StatelessWidget {
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onRecenter;
  final VoidCallback onReload;
  final bool isLoading;
  final bool isTrackingLocation;
  final bool isLocating;
  final bool isFollowSuspended;

  const MapControls({
    super.key,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onRecenter,
    required this.onReload,
    this.isLoading = false,
    this.isTrackingLocation = false,
    this.isLocating = false,
    this.isFollowSuspended = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildControlButton(
          context: context,
          icon: isFollowSuspended
              ? Icons.near_me
              : (isLocating
                  ? Icons.gps_fixed
                  : (isTrackingLocation
                      ? Icons.my_location
                      : Icons.location_searching)),
          tooltip: isFollowSuspended ? 'Recenter' : 'My Location / Recenter View',
          onPressed: onRecenter,
          iconColor: isFollowSuspended
              ? Colors.white
              : (isTrackingLocation
                  ? AppTheme.primary
                  : context.appColors.textPrimary),
          highlight: isFollowSuspended,
        ),
        const SizedBox(height: 10),
        _buildControlButton(
          context: context,
          icon: Icons.add,
          tooltip: 'Zoom In',
          onPressed: onZoomIn,
        ),
        const SizedBox(height: 6),
        _buildControlButton(
          context: context,
          icon: Icons.remove,
          tooltip: 'Zoom Out',
          onPressed: onZoomOut,
        ),
        const SizedBox(height: 10),
        _buildControlButton(
          context: context,
          icon: isLoading ? Icons.hourglass_top : Icons.refresh,
          tooltip: 'Reload Buildings from Server',
          onPressed: isLoading ? null : onReload,
        ),
      ],
    );
  }

  Widget _buildControlButton({
    required BuildContext context,
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    bool highlight = false,
    Color? iconColor,
  }) {
    final colors = context.appColors;
    final resolvedIconColor = iconColor ?? colors.textPrimary;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: highlight ? AppTheme.primary : colors.cardBackground,
        borderRadius: BorderRadius.circular(14),
        elevation: 4,
        shadowColor: colors.shadow,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: highlight ? AppTheme.primary : colors.cardBorder,
                width: 1,
              ),
            ),
            child: Icon(
              icon,
              size: 20,
              color: highlight ? Colors.white : resolvedIconColor,
            ),
          ),
        ),
      ),
    );
  }
}
