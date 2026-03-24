import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

class SmsService {
  final FirebaseFunctions _functions = FirebaseFunctions.instance;

  /// Send welcome SMS to a non-app user after check-in
  Future<bool> sendWelcomeSMS({
    required String phoneNumber,
    required String checkInId,
  }) async {
    try {
      print('SmsService: Sending welcome SMS to $phoneNumber for check-in $checkInId');
      
      // Check authentication status
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        print('SmsService: No authenticated user found');
        return false;
      }
      
      print('SmsService: Authenticated user: ${user.uid}');
      print('SmsService: User email: ${user.email}');
      
      // Ensure we have a valid auth token
      try {
        final token = await user.getIdToken(false);
        print('SmsService: Auth token obtained (length: ${token?.length ?? 0})');
      } catch (e) {
        print('SmsService: Failed to get auth token: $e');
        return false;
      }
      
      // Authentication verified - proceeding with SMS
      // Note: SMS deduplication is now handled server-side with transactions
      
      // Use testSMS function for SMS sending (works reliably)
      print('SmsService: Using testSMS function instead of sendWelcomeSMS...');
      final HttpsCallable callable = _functions.httpsCallable('testSMS');
      
      final result = await callable.call({
        'phoneNumber': phoneNumber,
        'checkInId': checkInId,
      });
      print('SmsService: SMS function returned: ${result.data}');

      if (result.data['success'] == true) {
        print('SmsService: SMS sent successfully. Message SID: ${result.data['messageSid']}');
        return true;
      } else {
        print('SmsService: SMS sending failed: ${result.data['message']}');
        return false;
      }
    } catch (e) {
      print('SmsService: Error sending SMS: $e');
      return false;
    }
  }

  /// Check if SMS was already sent to this phone number for the current event year
  Future<bool> _checkExistingSMS(String phoneNumber, int eventYear) async {
    try {
      final firestore = FirebaseFirestore.instance;
      
      // Query for existing check-ins with SMS sent to this phone number
      final querySnapshot = await firestore
          .collection('checkIns')
          .where('phoneNumber', isEqualTo: phoneNumber)
          .where('noAppUser', isEqualTo: true)
          .where('eventYear', isEqualTo: eventYear)
          .where('smsSent', isEqualTo: true)
          .limit(1)
          .get();
      
      final hasExistingSMS = querySnapshot.docs.isNotEmpty;
      print('SmsService: Checked for existing SMS to $phoneNumber for year $eventYear: $hasExistingSMS');
      
      return hasExistingSMS;
    } catch (e) {
      print('SmsService: Error checking existing SMS: $e');
      return false; // If we can't check, allow SMS to be sent
    }
  }

  /// Format phone number for display (e.g., "4105551234" -> "(410) 555-1234")
  String formatPhoneNumber(String phoneNumber) {
    // Remove all non-digit characters
    String digits = phoneNumber.replaceAll(RegExp(r'\D'), '');
    
    if (digits.length == 10) {
      return '(${digits.substring(0, 3)}) ${digits.substring(3, 6)}-${digits.substring(6)}';
    } else if (digits.length == 11 && digits.startsWith('1')) {
      return '(${digits.substring(1, 4)}) ${digits.substring(4, 7)}-${digits.substring(7)}';
    }
    
    return phoneNumber; // Return original if not a standard format
  }

  /// Validate phone number format
  bool isValidPhoneNumber(String phoneNumber) {
    String digits = phoneNumber.replaceAll(RegExp(r'\D'), '');
    return digits.length == 10 || (digits.length == 11 && digits.startsWith('1'));
  }
}
