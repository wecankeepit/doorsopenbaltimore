import 'package:flutter/material.dart';
import 'number_badge_widget.dart';

class ChatCheckInsIconWidget extends StatelessWidget {
  final IconData icon;
  final int? checkInCount;
  final int? starRatingCount;
  final Color userBackgroundColor;
  final Color userTextColor;
  final bool isActive;
  final double size;

  const ChatCheckInsIconWidget({
    super.key,
    required this.icon,
    this.checkInCount,
    this.starRatingCount,
    required this.userBackgroundColor,
    required this.userTextColor,
    this.isActive = false,
    this.size = 32.0,
  });

  /// Determine if the background color is light (for badge color logic)
  bool _isLightBackground() {
    // Calculate relative luminance
    final luminance = (0.299 * userBackgroundColor.red + 0.587 * userBackgroundColor.green + 0.114 * userBackgroundColor.blue) / 255;
    return luminance > 0.5;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size + 24, // Extra space for badges
      height: size + 24, // Extra space for badges
      child: Stack(
        children: [
          // Center the main icon
          Positioned(
            left: 12,
            top: 12,
            child: StarBadgeWidget(
              count: starRatingCount,
              badgeColor: _isLightBackground() ? Colors.white : Colors.black,
              textColor: _isLightBackground() ? Colors.black : Colors.white,
              child: NumberBadgeWidget(
                count: checkInCount,
                badgeColor: _isLightBackground() ? Colors.white : Colors.black,
                textColor: _isLightBackground() ? Colors.black : Colors.white,
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    border: Border.all(color: userTextColor, width: 2),
                    color: isActive ? userTextColor : Colors.transparent,
                  ),
                  child: Icon(
                    icon,
                    color: isActive ? userBackgroundColor : userTextColor,
                    size: 24,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
