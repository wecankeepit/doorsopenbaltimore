import 'package:flutter/material.dart';

class NumberBadgeWidget extends StatelessWidget {
  final Widget child;
  final int? count;
  final Color badgeColor;
  final Color textColor;
  final double badgeSize;
  final EdgeInsets padding;
  final bool showZero;

  const NumberBadgeWidget({
    super.key,
    required this.child,
    this.count,
    this.badgeColor = Colors.red,
    this.textColor = Colors.white,
    this.badgeSize = 20.0,
    this.padding = const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    this.showZero = false,
  });

  @override
  Widget build(BuildContext context) {
    final shouldShowBadge = count != null && (count! > 0 || showZero);
    
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        if (shouldShowBadge)
          Positioned(
            left: 18,
            top: -12,
            child: Container(
              constraints: BoxConstraints(minWidth: badgeSize),
              height: badgeSize,
              padding: padding,
               decoration: BoxDecoration(
                 color: badgeColor,
                 borderRadius: BorderRadius.circular(4),
               ),
               child: Text(
                 count! > 99 ? '99+' : count.toString(),
                 style: TextStyle(
                   color: textColor,
                   fontSize: 10,
                   fontWeight: FontWeight.bold,
                   fontFamily: 'ArchivoBlack',
                 ),
               ),
            ),
          ),
      ],
    );
  }
}

class StarBadgeWidget extends StatelessWidget {
  final Widget child;
  final int? count;
  final Color badgeColor;
  final Color textColor;
  final double badgeSize;
  final EdgeInsets padding;
  final bool showZero;

  const StarBadgeWidget({
    super.key,
    required this.child,
    this.count,
    this.badgeColor = Colors.amber,
    this.textColor = Colors.white,
    this.badgeSize = 20.0,
    this.padding = const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    this.showZero = false,
  });

  @override
  Widget build(BuildContext context) {
    final shouldShowBadge = count != null && (count! > 0 || showZero);
    
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        if (shouldShowBadge)
          Positioned(
            right: 18,
            top: -12,
            child: Container(
              constraints: BoxConstraints(minWidth: badgeSize),
              height: badgeSize,
              padding: padding,
               decoration: BoxDecoration(
                 color: badgeColor,
                 borderRadius: BorderRadius.circular(4),
               ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.star,
                    size: 12,
                    color: textColor,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    count! > 99 ? '99+' : count.toString(),
                    style: TextStyle(
                      color: textColor,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'ArchivoBlack',
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
