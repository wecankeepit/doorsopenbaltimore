import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

class UserColorService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  /// Get the user's random color from their profile
  Future<String?> getUserRandomColor() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return null;

      final doc = await _firestore
          .collection('users')
          .doc(user.uid)
          .get();

      if (doc.exists) {
        final data = doc.data() as Map<String, dynamic>;
        return data['randomColor'] as String?;
      }
      
      return null;
    } catch (e) {
      print('Error getting user random color: $e');
      return null;
    }
  }

  /// Convert hex color string to Color object
  static Color hexToColor(String hex) {
    // Remove # if present
    hex = hex.replaceAll('#', '');
    // Add alpha if not present
    if (hex.length == 6) {
      hex = 'FF$hex';
    }
    return Color(int.parse(hex, radix: 16));
  }

  /// Determine if a color is light or dark for contrast
  static bool isLightColor(Color color) {
    // Calculate relative luminance
    final luminance = (0.299 * color.red + 0.587 * color.green + 0.114 * color.blue) / 255;
    return luminance > 0.5;
  }

  /// Get the appropriate text color (black or white) for maximum contrast
  static Color getContrastTextColor(Color backgroundColor) {
    return isLightColor(backgroundColor) ? Colors.black : Colors.white;
  }

  /// Get user's background color with fallback
  Future<Color> getUserBackgroundColor() async {
    final randomColorHex = await getUserRandomColor();
    
    if (randomColorHex != null) {
      return hexToColor(randomColorHex);
    }
    
    // Fallback to yellow (current default)
    return const Color(0xFFFFD700);
  }

  /// Get user's background color with contrast text color
  Future<Map<String, Color>> getUserColors() async {
    final backgroundColor = await getUserBackgroundColor();
    final textColor = getContrastTextColor(backgroundColor);
    
    return {
      'background': backgroundColor,
      'text': textColor,
    };
  }
}
