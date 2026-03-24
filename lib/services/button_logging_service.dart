import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class ButtonLoggingService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  /// Log a button press to Firebase
  Future<void> logButtonPress({
    required String buttonType,
    required String siteId,
    required String siteName,
    String? additionalData,
  }) async {
    try {
      final user = _auth.currentUser;
      if (user == null) {
        print('ButtonLoggingService: No authenticated user found');
        return;
      }

      final logData = {
        'userId': user.uid,
        'userEmail': user.email ?? 'no-email@example.com', // Handle null email for phone auth users
        'buttonType': buttonType,
        'siteId': siteId,
        'siteName': siteName,
        'timestamp': FieldValue.serverTimestamp(),
        'eventYear': DateTime.now().year,
        'additionalData': additionalData,
      };

      await _firestore.collection('buttonLogs').add(logData);
      print('ButtonLoggingService: Logged $buttonType button press for site: $siteName');
    } catch (e) {
      print('ButtonLoggingService: Error logging button press: $e');
      // Don't throw - logging failures shouldn't break the app
    }
  }

  /// Log NAVIGATE TO button press
  Future<void> logNavigateToPress({
    required String siteId,
    required String siteName,
  }) async {
    await logButtonPress(
      buttonType: 'NAVIGATE_TO',
      siteId: siteId,
      siteName: siteName,
    );
  }

  /// Log ABOUT button press
  Future<void> logAboutPress({
    required String siteId,
    required String siteName,
  }) async {
    await logButtonPress(
      buttonType: 'ABOUT',
      siteId: siteId,
      siteName: siteName,
    );
  }

  /// Log I'M HERE button press
  Future<void> logImHerePress({
    required String siteId,
    required String siteName,
  }) async {
    await logButtonPress(
      buttonType: 'IM_HERE',
      siteId: siteId,
      siteName: siteName,
    );
  }
}
