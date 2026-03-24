import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../features/auth/auth_screen.dart';
import '../features/greeting/greeting_screen.dart';
import '../features/sites/site_list_screen.dart';
import 'hybrid_user_service.dart';

/// Simple authentication navigation service that handles direct navigation
/// after successful authentication, eliminating complex state detection
class AuthNavigationService {
  
  /// Navigate to the appropriate screen after successful authentication
  static Future<void> navigateAfterAuth(BuildContext context, User user) async {
    try {
      
      // Check if user needs greeting setup
      final needsGreeting = await _checkIfNeedsGreeting(user);
      
      if (needsGreeting) {
        _navigateToGreeting(context);
      } else {
        _navigateToSites(context);
      }
    } catch (e) {
      print('❌ AuthNavigationService: Error during navigation: $e');
      // On error, stay on current screen and show error
      _showError(context, 'Navigation error: $e');
    }
  }
  
  /// Check if user needs to complete greeting setup
  static Future<bool> _checkIfNeedsGreeting(User user) async {
    try {
      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      
      if (!userDoc.exists) {
        return true;
      }
      
      final userData = userDoc.data();
      final greetingName = userData?['greetingName'] as String?;
      
      final needsGreeting = greetingName == null || greetingName.isEmpty;
      return needsGreeting;
    } catch (e) {
      print('❌ AuthNavigationService: Error checking greeting status: $e');
      // On error, assume needs greeting to be safe
      return true;
    }
  }
  
  /// Navigate to greeting screen
  static void _navigateToGreeting(BuildContext context) {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (context) => const GreetingScreen()),
      (route) => false,
    );
  }
  
  /// Navigate to sites screen
  static void _navigateToSites(BuildContext context) {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (context) => const SiteListScreen()),
      (route) => false,
    );
  }
  
  /// Show error message
  static void _showError(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.red,
      ),
    );
  }
  
  /// Navigate to auth screen (for sign out or unauthenticated users)
  static void navigateToAuth(BuildContext context) {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (context) => const AuthScreen()),
      (route) => false,
    );
  }
}
