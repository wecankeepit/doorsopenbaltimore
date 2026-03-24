import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../greeting/greeting_screen.dart';
import '../../services/auth_navigation_service.dart';
import '../../services/input_validation_service.dart';

class PhoneSignInScreen extends StatefulWidget {
  const PhoneSignInScreen({super.key});

  @override
  State<PhoneSignInScreen> createState() => _PhoneSignInScreenState();
}

class _PhoneSignInScreenState extends State<PhoneSignInScreen> {
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _codeController = TextEditingController();
  final FirebaseAuth _auth = FirebaseAuth.instance;
  bool _isLoading = false;
  
  /// Generate a random color for new users
  String _generateRandomColor() {
    final colors = ['#FF0000', '#00FF00', '#0000FF', '#FFFF00', '#FF00FF', '#00FFFF', '#FFA500', '#800080', '#008000', '#000080'];
    final random = Random();
    return colors[random.nextInt(colors.length)];
  }
  
  /// Create user profile in Firestore
  Future<void> _createUserProfile(User user, Map<String, dynamic> userData) async {
    await FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .set(userData);
  }
  bool _codeSent = false;
  String? _verificationId;
  Map<String, dynamic>? _pendingNonAppExplorer;
  int? _resendToken;

  @override
  void dispose() {
    _phoneController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  String _formatPhoneNumber(String phoneNumber) {
    // Remove all non-digit characters except +
    String cleaned = phoneNumber.replaceAll(RegExp(r'[^\d+]'), '');
    
    // If it already has country code, return as is
    if (cleaned.startsWith('+')) {
      return cleaned;
    }
    
    // If it starts with 1 and is 11 digits, add +
    if (cleaned.startsWith('1') && cleaned.length == 11) {
      return '+$cleaned';
    }
    
    // If it's 10 digits, assume US number and add +1
    if (cleaned.length == 10) {
      return '+1$cleaned';
    }
    
    // If it's 11 digits and doesn't start with 1, might be international
    if (cleaned.length == 11 && !cleaned.startsWith('1')) {
      return '+$cleaned';
    }
    
    // For other cases, assume US and add +1
    return '+1$cleaned';
  }

  String _formatPhoneNumberForDisplay(String phoneNumber) {
    // Remove all non-digit characters
    String digits = phoneNumber.replaceAll(RegExp(r'[^\d]'), '');
    
    // Handle different length cases
    if (digits.length == 0) {
      return '';
    } else if (digits.length <= 3) {
      return '($digits';
    } else if (digits.length <= 6) {
      return '(${digits.substring(0, 3)}) ${digits.substring(3)}';
    } else if (digits.length <= 10) {
      return '(${digits.substring(0, 3)}) ${digits.substring(3, 6)}-${digits.substring(6)}';
    } else {
      // Handle 11 digits (with country code)
      if (digits.startsWith('1') && digits.length == 11) {
        digits = digits.substring(1); // Remove the 1
      }
      if (digits.length == 10) {
        return '(${digits.substring(0, 3)}) ${digits.substring(3, 6)}-${digits.substring(6)}';
      }
      return phoneNumber; // Return original if can't format
    }
  }

  void _onPhoneNumberChanged(String value) {
    // Get cursor position before formatting
    int cursorPosition = _phoneController.selection.baseOffset;
    
    // Format the phone number
    String formatted = _formatPhoneNumberForDisplay(value);
    
    // Update the controller
    _phoneController.value = _phoneController.value.copyWith(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }

  Future<void> _sendVerificationCode() async {
    if (_phoneController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter your phone number'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    // Extract digits only from the phone number
    String digitsOnly = _phoneController.text.replaceAll(RegExp(r'[^\d]'), '');
    
    // Check if we have exactly 10 digits
    if (digitsOnly.length != 10) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a complete 10-digit phone number'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    setState(() => _isLoading = true);
    
    // Safety timeout to prevent endless loading
    Timer(const Duration(seconds: 70), () {
      if (_isLoading && mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Request timed out. Please try again.'),
            backgroundColor: Colors.orange,
            duration: Duration(seconds: 3),
          ),
        );
        print('⏰ Safety timeout triggered - reset loading state');
      }
    });

    try {
      String phoneNumber = _phoneController.text.trim();
      
      // Clean and format phone number
      phoneNumber = _formatPhoneNumber(phoneNumber);
      
      print('Formatted phone number: $phoneNumber');
      print('🔍 Checking for Non-App Explorer BEFORE sending SMS...');
      print('🔍 Looking for phone number: $phoneNumber');
      
      // Check if this phone number belongs to a Non-App Explorer or converted app user BEFORE sending SMS
      final existingUser = await _checkForNonAppExplorer(phoneNumber);
      print('🔍 _checkForNonAppExplorer result: $existingUser');
      
      if (existingUser != null) {
        final isConvertedAppUser = existingUser['isConvertedAppUser'] == true;
        
        if (isConvertedAppUser) {
          print('🎯 FOUND Converted App User with phone: $phoneNumber');
          print('🎯 User data: ${existingUser.toString()}');
          print('🎯 SKIPPING SMS - signing in existing app user directly');
          
          // Sign in the existing converted app user directly using email/password
          await _signInExistingConvertedUser(phoneNumber, existingUser);
          return;
        } else {
          print('🎯 FOUND Non-App Explorer with phone: $phoneNumber');
          print('🎯 Non-App Explorer data: ${existingUser.toString()}');
          print('🎯 SKIPPING SMS - using email/password authentication for verified user');
          
          // Convert Non-App Explorer using email/password auth (no SMS needed)
          await _convertNonAppExplorerWithEmailAuth(phoneNumber, existingUser);
          return;
        }
      }
      
      print('❌ NO Non-App Explorer found - proceeding with SMS verification');
      print('❌ This means SMS will be sent to: $phoneNumber');
      print('Starting phone verification process...');

      await _auth.verifyPhoneNumber(
        phoneNumber: phoneNumber,
        verificationCompleted: (PhoneAuthCredential credential) async {
          setState(() => _isLoading = false);
          await _signInWithCredential(credential);
        },
        verificationFailed: (FirebaseAuthException e) {
          setState(() => _isLoading = false);
          print('Verification failed - Code: ${e.code}, Message: ${e.message}');
          
          String errorMessage = 'Verification failed: ';
          switch (e.code) {
            case 'invalid-phone-number':
              errorMessage += 'Invalid phone number format';
              break;
            case 'too-many-requests':
              errorMessage += 'Too many requests. Please try again later';
              break;
            case 'quota-exceeded':
              errorMessage += 'SMS quota exceeded. Please try again later';
              break;
            default:
              errorMessage += e.message ?? 'Unknown error';
          }
          
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(errorMessage),
              backgroundColor: Colors.red,
              duration: const Duration(seconds: 5),
            ),
          );
        },
        codeSent: (String verificationId, int? resendToken) {
          print('=== FIREBASE SMS SENT SUCCESSFULLY ===');
          print('Phone number: $phoneNumber');
          print('Verification ID: $verificationId');
          print('Resend token: $resendToken');
          print('Time: ${DateTime.now()}');
          print('=== CHECK FIREBASE CONSOLE NOW ===');
          
          setState(() {
            _verificationId = verificationId;
            _resendToken = resendToken;
            _codeSent = true;
            _isLoading = false;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Verification code sent to $phoneNumber'),
              backgroundColor: Colors.green,
            ),
          );
        },
        codeAutoRetrievalTimeout: (String verificationId) {
          setState(() => _isLoading = false);
          _verificationId = verificationId;
          print('Auto-retrieval timeout reached for verification ID: $verificationId');
        },
        timeout: const Duration(seconds: 60),
      );
    } catch (e) {
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error sending verification code: ${e.toString()}'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _resendVerificationCode() async {
    if (_phoneController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Phone number not found. Please try again.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    // Extract digits only from the phone number
    String digitsOnly = _phoneController.text.replaceAll(RegExp(r'[^\d]'), '');
    
    // Check if we have exactly 10 digits
    if (digitsOnly.length != 10) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a complete 10-digit phone number'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      String phoneNumber = _phoneController.text.trim();
      phoneNumber = _formatPhoneNumber(phoneNumber);
      
      print('Resending verification code to: $phoneNumber');
      
      await _auth.verifyPhoneNumber(
        phoneNumber: phoneNumber,
        verificationCompleted: (PhoneAuthCredential credential) async {
          setState(() => _isLoading = false);
          await _signInWithCredential(credential);
        },
        verificationFailed: (FirebaseAuthException e) {
          setState(() => _isLoading = false);
          print('Resend verification failed - Code: ${e.code}, Message: ${e.message}');
          
          String errorMessage = 'Resend failed: ';
          switch (e.code) {
            case 'invalid-phone-number':
              errorMessage += 'Invalid phone number format';
              break;
            case 'too-many-requests':
              errorMessage += 'Too many requests. Please try again later';
              break;
            case 'quota-exceeded':
              errorMessage += 'SMS quota exceeded. Please try again later';
              break;
            default:
              errorMessage += e.message ?? 'Unknown error';
          }
          
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(errorMessage),
              backgroundColor: Colors.red,
              duration: const Duration(seconds: 5),
            ),
          );
        },
        codeSent: (String verificationId, int? resendToken) {
          print('=== RESEND SMS SENT SUCCESSFULLY ===');
          print('Phone number: $phoneNumber');
          print('Verification ID: $verificationId');
          print('Resend token: $resendToken');
          print('Time: ${DateTime.now()}');
          
          setState(() {
            _verificationId = verificationId;
            _resendToken = resendToken;
            _isLoading = false;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('New verification code sent to $phoneNumber'),
              backgroundColor: Colors.green,
            ),
          );
        },
        codeAutoRetrievalTimeout: (String verificationId) {
          setState(() => _isLoading = false);
          _verificationId = verificationId;
          print('Resend auto-retrieval timeout reached for verification ID: $verificationId');
        },
        timeout: const Duration(seconds: 60),
        forceResendingToken: _resendToken,
      );
    } catch (e) {
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error resending verification code: ${e.toString()}'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _verifyCode() async {
    if (_codeController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter the verification code'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    if (_verificationId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Verification ID not found. Please try again.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final credential = PhoneAuthProvider.credential(
        verificationId: _verificationId!,
        smsCode: _codeController.text.trim(),
      );

      await _signInWithCredential(credential);
    } catch (e) {
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Invalid verification code: ${e.toString()}'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _signInWithCredential(PhoneAuthCredential credential) async {
    try {
      final UserCredential userCredential = await _auth.signInWithCredential(credential);
      
      if (userCredential.user != null) {
        // Check if we have a pending Non-App Explorer conversion
        if (_pendingNonAppExplorer != null) {
          print('🎯 Converting pending Non-App Explorer to app user: ${userCredential.user!.uid}');
          
          // This is a Non-App Explorer converting to app user
          await _convertNonAppExplorerToAppUser(userCredential.user!, _pendingNonAppExplorer!);
          setState(() => _isLoading = false);
          
          print('✅ Non-App Explorer converted to app user: ${userCredential.user!.phoneNumber}');
          
          // Clear the pending conversion
          _pendingNonAppExplorer = null;
          
          // Navigate directly to appropriate screen using the new navigation service
          if (mounted) {
            await AuthNavigationService.navigateAfterAuth(context, userCredential.user!);
          }
          return;
        }
        
        // Regular phone sign-in flow - create user profile with basic data
        final userData = {
          'uid': userCredential.user!.uid,
          'phoneNumber': userCredential.user!.phoneNumber,
          'createdAt': FieldValue.serverTimestamp(),
          'signInRoute': 'Phone',
          'randomColor': _generateRandomColor(),
          'roles': <String, dynamic>{},
          // Don't set greetingName - this will trigger GreetingScreen
        };
        
        await _createUserProfile(userCredential.user!, userData);
        
        setState(() => _isLoading = false);
        
        print('Phone sign-in successful: ${userCredential.user?.phoneNumber}');
        
        // Navigate directly to appropriate screen using the new navigation service
        if (mounted) {
          await AuthNavigationService.navigateAfterAuth(context, userCredential.user!);
        }
      }
    } catch (e) {
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Sign-in failed: ${e.toString()}'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }


  Future<void> _setSignInRoute(User user, String route) async {
    try {
      // Ensure user has randomColor and other required fields
      final userData = {
        'uid': user.uid,
        'email': user.email ?? 'unknown@example.com',
        'signInRoute': route,
        'randomColor': _generateRandomColor(),
        'roles': <String, dynamic>{},
      };
      
      await _createUserProfile(user, userData);
      print('SignInRoute and missing fields set for user: ${user.uid}');
    } catch (e) {
      print('Error setting signInRoute: $e');
    }
  }

  /// Check if a phone number belongs to a Non-App Explorer or a converted app user
  Future<Map<String, dynamic>?> _checkForNonAppExplorer(String phoneNumber) async {
    try {
      print('🔍 _checkForNonAppExplorer called with: $phoneNumber');
      
      // Convert formatted phone number to different formats for lookup
      String phone10Digit = _extract10DigitPhone(phoneNumber);
      String phone11Digit = '1$phone10Digit';
      
      print('🔍 Search formats: original="$phoneNumber", 10-digit="$phone10Digit", 11-digit="$phone11Digit"');
      
      // First, query users collection for Non-App Explorer with any of these phone number formats
      print('🔍 Querying Firestore for noAppUser=true...');
      final noAppQuerySnapshot = await FirebaseFirestore.instance
          .collection('users')
          .where('noAppUser', isEqualTo: true)
          .get();
      
      print('🔍 Found ${noAppQuerySnapshot.docs.length} Non-App Explorer users in database');
      
      // Filter results to match any of our phone number formats
      for (var doc in noAppQuerySnapshot.docs) {
        final data = doc.data();
        final storedPhone = data['phoneNumber'] as String?;
        
        print('🔍 Checking no-app user: ${data['greetingName']} with phone: "$storedPhone"');
        print('🔍 Comparing against: phoneNumber="$phoneNumber", phone10Digit="$phone10Digit", phone11Digit="$phone11Digit"');
        
        if (storedPhone != null && 
            (storedPhone == phoneNumber || 
             storedPhone == phone10Digit || 
             storedPhone == phone11Digit)) {
          print('✅ MATCH FOUND! Non-App Explorer: ${data['greetingName']} with stored phone: $storedPhone');
          return {
            'id': doc.id,
            ...data,
          };
        } else {
          print('❌ No match for stored phone: "$storedPhone"');
          print('❌ storedPhone == phoneNumber: ${storedPhone == phoneNumber}');
          print('❌ storedPhone == phone10Digit: ${storedPhone == phone10Digit}');
          print('❌ storedPhone == phone11Digit: ${storedPhone == phone11Digit}');
        }
      }
      
      // Second, check for existing app users with this phone number (including converted users)
      print('🔍 Querying Firestore for users with phone number...');
      
      // Try each phone number format
      final phoneFormats = [phoneNumber, phone10Digit, phone11Digit];
      
      for (String phoneFormat in phoneFormats) {
        print('🔍 Checking for users with phone: "$phoneFormat"');
        
        try {
          final phoneQuerySnapshot = await FirebaseFirestore.instance
              .collection('users')
              .where('phoneNumber', isEqualTo: phoneFormat)
              .get();
          
          print('🔍 Found ${phoneQuerySnapshot.docs.length} users with phone: "$phoneFormat"');
          
          for (var doc in phoneQuerySnapshot.docs) {
            final data = doc.data();
            final isNoAppUser = data['noAppUser'] as bool? ?? false;
            final convertedFromNonApp = data['convertedFromNonApp'] as bool? ?? false;
            
            print('🔍 Checking user: ${data['greetingName']} - noAppUser: $isNoAppUser, convertedFromNonApp: $convertedFromNonApp');
            
            // If this is a converted app user, return it
            if (!isNoAppUser && convertedFromNonApp) {
              print('✅ MATCH FOUND! Converted App User: ${data['greetingName']} with phone: $phoneFormat');
              return {
                'id': doc.id,
                'isConvertedAppUser': true, // Flag to indicate this is already an app user
                ...data,
              };
            }
          }
        } catch (e) {
          print('❌ Error querying for phone "$phoneFormat": $e');
        }
      }
      
      print('❌ NO matching user found with phone number: $phoneNumber');
      return null;
    } catch (e) {
      print('❌ Error checking for phone number user: $e');
      print('❌ This error should be resolved with updated Firestore rules');
      return null;
    }
  }

  /// Extract 10-digit phone number from formatted phone number
  String _extract10DigitPhone(String phoneNumber) {
    // Remove all non-digit characters
    String digits = phoneNumber.replaceAll(RegExp(r'[^\d]'), '');
    
    // If it's 11 digits and starts with 1, remove the 1
    if (digits.length == 11 && digits.startsWith('1')) {
      return digits.substring(1);
    }
    
    // If it's 10 digits, return as is
    if (digits.length == 10) {
      return digits;
    }
    
    // For other cases, return the last 10 digits
    if (digits.length > 10) {
      return digits.substring(digits.length - 10);
    }
    
    return digits;
  }


  /// Sign in an existing converted app user using their temporary email/password
  Future<void> _signInExistingConvertedUser(String phoneNumber, Map<String, dynamic> userData) async {
    try {
      print('🔑 Signing in existing converted app user with phone: $phoneNumber');
      
      // Extract party size from existing user data or email
      int? partySize = userData['partySize'] as int?;
      if (partySize == null && userData['email'] != null) {
        // Try to extract party size from email format: 7539512580ps3@nonapp.doorsopenbaltimore.local
        final email = userData['email'] as String;
        final psMatch = RegExp(r'ps(\d+)@').firstMatch(email);
        if (psMatch != null) {
          partySize = int.tryParse(psMatch.group(1)!);
        }
      }
      
      // Generate the same temporary email and deterministic password that was used during conversion
      final cleanPhone = phoneNumber.replaceAll(RegExp(r'[^\d]'), '');
      final tempEmail = partySize != null 
          ? '${cleanPhone}ps${partySize}@nonapp.doorsopenbaltimore.local'
          : '${cleanPhone}@nonapp.doorsopenbaltimore.local';
      final tempPassword = _generateDeterministicPassword(phoneNumber);
      
      print('🔑 Using temp email: $tempEmail');
      
      // Sign in with the deterministic temporary email/password
      await _auth.signInWithEmailAndPassword(
        email: tempEmail,
        password: tempPassword,
      );
      print('✅ Signed in with existing temp credentials');
      
      setState(() => _isLoading = false);
      
      // Show success message and navigate
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Welcome back! Signed in successfully.'),
            backgroundColor: Colors.green,
          ),
        );
        
        // Navigate directly to appropriate screen using the new navigation service
        final currentUser = FirebaseAuth.instance.currentUser;
        if (currentUser != null) {
          await AuthNavigationService.navigateAfterAuth(context, currentUser);
        }
      }
      
    } catch (e) {
      print('❌ Error signing in existing converted user: $e');
      setState(() => _isLoading = false);
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error signing in: ${e.toString()}'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  /// Convert a Non-App Explorer to an app user using email/password authentication
  Future<void> _convertNonAppExplorerWithEmailAuth(String phoneNumber, Map<String, dynamic> nonAppExplorer) async {
    try {
      print('🚀 Converting Non-App Explorer with email/password auth: $phoneNumber');
      
      // Get party size from the no-app explorer document first (most reliable)
      print('🔍 DEBUG: nonAppExplorer data keys: ${nonAppExplorer.keys.toList()}');
      print('🔍 DEBUG: nonAppExplorer partySize field: ${nonAppExplorer['partySize']}');
      int? partySize = nonAppExplorer['partySize'] as int?;
      
      if (partySize != null) {
        print('🚀 Found party size from no-app explorer document: $partySize');
      } else {
        print('⚠️ Party size missing from no-app explorer document, trying fallbacks...');
        
        // Fallback 1: try to get party size from check-ins
        try {
          partySize = await _getPartySizeFromPhoneCheckIns(phoneNumber);
          if (partySize != null) {
            print('🚀 Found party size from check-ins: $partySize');
          }
        } catch (e) {
          print('⚠️ Could not get party size from check-ins: $e');
        }
        
        // Fallback 2: If still null, default to 1 (most common case)
        if (partySize == null) {
          partySize = 1;
          print('🚀 Using default party size: $partySize');
        }
      }
      
      // Generate a temporary email with party size embedded and deterministic password for this phone number
      final cleanPhone = phoneNumber.replaceAll(RegExp(r'[^\d]'), '');
      final tempEmail = partySize != null 
          ? '${cleanPhone}ps${partySize}@nonapp.doorsopenbaltimore.local'
          : '${cleanPhone}@nonapp.doorsopenbaltimore.local';
      final tempPassword = _generateDeterministicPassword(phoneNumber);
      
      print('🚀 Generated temp email with party size: $tempEmail');
      
      // Create user with email/password authentication
      final UserCredential userCredential = await _auth.createUserWithEmailAndPassword(
        email: tempEmail,
        password: tempPassword,
      );
      
      print('🚀 Email/password user created: ${userCredential.user?.uid}');
      
      if (userCredential.user != null) {
        // Create user profile without greetingName to force greeting screen
        final userData = {
          'uid': userCredential.user!.uid,
          'email': tempEmail,
          'phoneNumber': cleanPhone, // Use the same digits as in the email
          'noAppUser': false, // Convert to app user
          'signInRoute': 'Phone',
          'randomColor': _generateRandomColor(),
          'roles': <String, dynamic>{},
          'createdAt': FieldValue.serverTimestamp(),
          'convertedFromNonApp': true, // Track that this was converted
          'tempEmail': true, // Mark as temporary email conversion
          'partySize': partySize, // Preserve party size from no-app check-ins
          'partySizeSource': 'noAppConversion', // Mark where party size came from
          // Don't set greetingName - this will trigger GreetingScreen
        };
        
        print('🚀 Creating user profile with data: $userData');
        print('🚀 Phone number being saved: $phoneNumber');
        
        await _createUserProfile(userCredential.user!, userData);
        print('✅ Non-App Explorer converted to app user: ${userCredential.user!.uid}');
        
        // Immediate verification of what was actually saved
        final savedDoc = await FirebaseFirestore.instance
            .collection('users')
            .doc(userCredential.user!.uid)
            .get();
        if (savedDoc.exists) {
          final savedData = savedDoc.data() as Map<String, dynamic>;
          print('🔍 IMMEDIATE VERIFICATION - Saved partySize: ${savedData['partySize']}');
          print('🔍 IMMEDIATE VERIFICATION - All saved data: $savedData');
        } else {
          print('❌ IMMEDIATE VERIFICATION - Document not found!');
        }
        
        // Verify the user was created with phoneNumber field
        final verifyDoc = await FirebaseFirestore.instance
            .collection('users')
            .doc(userCredential.user!.uid)
            .get();
        if (verifyDoc.exists) {
          final verifyData = verifyDoc.data() as Map<String, dynamic>;
          print('✅ Verification - User document contains phoneNumber: ${verifyData.containsKey('phoneNumber')}');
          print('✅ Verification - phoneNumber value: ${verifyData['phoneNumber']}');
          print('✅ Verification - partySize value: ${verifyData['partySize']}');
          print('✅ Verification - convertedFromNonApp: ${verifyData['convertedFromNonApp']}');
          print('✅ Verification - All fields: ${verifyData.keys.toList()}');
        } else {
          print('❌ Verification - User document not found after creation!');
        }
        
        // Delete the old Non-App Explorer document
        await FirebaseFirestore.instance
            .collection('users')
            .doc(nonAppExplorer['id'])
            .delete();
        print('✅ Deleted old Non-App Explorer document: ${nonAppExplorer['id']}');
        
        setState(() => _isLoading = false);
        
        // Show success message and navigate
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Welcome back! You\'ve been converted to an app user.'),
              backgroundColor: Colors.green,
            ),
          );
          
          // Navigate directly to appropriate screen using the new navigation service
          await AuthNavigationService.navigateAfterAuth(context, userCredential.user!);
        }
      }
      
    } catch (e) {
      print('❌ Error converting Non-App Explorer with email auth: $e');
      setState(() => _isLoading = false);
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error during conversion: ${e.toString()}'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }


  /// Get party size from the most recent check-in for a phone number
  Future<int?> _getPartySizeFromPhoneCheckIns(String phoneNumber) async {
    try {
      // Generate multiple phone number formats to search
      final digitsOnly = phoneNumber.replaceAll(RegExp(r'[^\d]'), '');
      final phone10Digit = digitsOnly.length >= 10 ? digitsOnly.substring(digitsOnly.length - 10) : digitsOnly;
      final phone11Digit = digitsOnly.length == 11 ? digitsOnly : null;
      
      final phoneFormats = [phoneNumber, phone10Digit];
      if (phone11Digit != null) phoneFormats.add(phone11Digit);
      
      // Search for the most recent check-in with party size
      for (String phoneFormat in phoneFormats) {
        final querySnapshot = await FirebaseFirestore.instance
            .collection('checkIns')
            .where('phoneNumber', isEqualTo: phoneFormat)
            .where('noAppUser', isEqualTo: true)
            .where('eventYear', isEqualTo: DateTime.now().year)
            .orderBy('timestamp', descending: true)
            .limit(1)
            .get();
        
        if (querySnapshot.docs.isNotEmpty) {
          final data = querySnapshot.docs.first.data();
          final partySize = data['partySize'] as int?;
          if (partySize != null) {
            print('🎯 Found party size $partySize for phone $phoneFormat');
            return partySize;
          }
        }
      }
      
      print('⚠️ No party size found for phone number: $phoneNumber');
      return null;
    } catch (e) {
      print('❌ Error getting party size from phone check-ins: $e');
      return null;
    }
  }

  /// Generate a deterministic password based on phone number
  /// This ensures we can always recreate the same password for the same phone number
  String _generateDeterministicPassword(String phoneNumber) {
    // Use phone number as seed to generate consistent password
    final cleanPhone = phoneNumber.replaceAll(RegExp(r'[^\d]'), '');
    final seed = cleanPhone.hashCode;
    final random = Random(seed);
    
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789!@#\$%^&*';
    return String.fromCharCodes(
      Iterable.generate(16, (_) => chars.codeUnitAt(random.nextInt(chars.length)))
    );
  }

  /// Convert a Non-App Explorer to an app user after SMS verification
  Future<void> _convertNonAppExplorerToAppUser(User user, Map<String, dynamic> nonAppExplorer) async {
    try {
      print('🚀 Converting Non-App Explorer to app user after SMS verification: ${user.uid}');
      
      // Get party size from the most recent check-in for this phone number
      int? partySize = await _getPartySizeFromPhoneCheckIns(user.phoneNumber ?? '');
      print('🚀 Found party size from check-ins: $partySize');
      
      // Create user profile with the existing Non-App Explorer data but mark as app user
      final userData = {
        'uid': user.uid,
        'phoneNumber': user.phoneNumber,
        'email': user.email,
        'noAppUser': false, // Convert to app user
        'signInRoute': 'Phone',
        'randomColor': _generateRandomColor(),
        'roles': <String, dynamic>{},
        'createdAt': FieldValue.serverTimestamp(),
        'convertedFromNonApp': true, // Track that this was converted
        'partySize': partySize, // Preserve party size from no-app check-ins
        // Preserve other data from Non-App Explorer
        'greetingName': nonAppExplorer['greetingName'],
        // Don't set greetingName if it doesn't exist - this will trigger GreetingScreen
      };
      
      print('🚀 Creating user profile with data: $userData');
      
      await _createUserProfile(user, userData);
      print('✅ Non-App Explorer converted to app user: ${user.uid}');
      
      // Delete the old Non-App Explorer document
      await FirebaseFirestore.instance
          .collection('users')
          .doc(nonAppExplorer['id'])
          .delete();
      print('✅ Deleted old Non-App Explorer document: ${nonAppExplorer['id']}');
      
      print('✅ Non-App Explorer conversion completed successfully');
      
    } catch (e) {
      print('❌ Error converting Non-App Explorer to app user: $e');
      rethrow; // Re-throw to handle in calling method
    }
  }


  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: SingleChildScrollView(
          child: Container(
            constraints: BoxConstraints(
              minHeight: MediaQuery.of(context).size.height - MediaQuery.of(context).padding.top - MediaQuery.of(context).padding.bottom,
            ),
            child: Stack(
              children: [
                // Background with yellow accent at bottom
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  height: MediaQuery.of(context).size.height * 0.3,
                  child: Container(
                    color: const Color(0xFFFFD700),
                  ),
                ),
                
                // Main content container
                Center(
                  child: Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.identity()..rotateZ(-0.05), // Reduced rotation
                    child: Container(
                      margin: const EdgeInsets.all(20),
                      width: double.infinity,
                      constraints: const BoxConstraints(maxWidth: 400),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFD700),
                        border: Border.all(color: Colors.black, width: 4),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(24.0),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Back button
                            Row(
                              children: [
                                IconButton(
                                  onPressed: () => Navigator.of(context).pop(),
                                  icon: const Icon(
                                    Icons.arrow_back,
                                    color: Colors.black,
                                    size: 28,
                                  ),
                                ),
                                const Spacer(),
                              ],
                            ),
                            
                            const SizedBox(height: 10),
                              
                              // Title
                              const Text(
                                'SIGN IN WITH PHONE',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 32,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.black,
                                  letterSpacing: 1.5,
                                ),
                              ),
                              
                              const SizedBox(height: 40),
                              
                              if (!_codeSent) ...[
                                // Phone number input
                                const Text(
                                  'Enter your phone number:',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.black,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: _phoneController,
                                  keyboardType: TextInputType.phone,
                                  onChanged: (value) {
                                    _onPhoneNumberChanged(value);
                                    setState(() {
                                      // Trigger rebuild to update validation feedback
                                    });
                                  },
                                  style: const TextStyle(
                                    fontSize: 18,
                                    color: Colors.black,
                                  ),
                                  decoration: InputDecoration(
                                    hintText: '(555) 123-4567 or 1-555-123-4567',
                                    hintStyle: TextStyle(
                                      color: Colors.black.withValues(alpha: 0.6),
                                    ),
                                    helperText: _phoneController.text.isNotEmpty
                                        ? InputValidationService.getPhoneValidationFeedback(_phoneController.text)
                                        : null,
                                    helperStyle: TextStyle(
                                      color: _phoneController.text.isNotEmpty
                                          ? (InputValidationService.isPhoneInputValid(_phoneController.text) ? Colors.green : Colors.red)
                                          : Colors.grey,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                    ),
                                    filled: true,
                                    fillColor: Colors.white,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.zero,
                                      borderSide: BorderSide(
                                        color: _phoneController.text.isNotEmpty
                                            ? (InputValidationService.isPhoneInputValid(_phoneController.text) ? Colors.green : Colors.red)
                                            : Colors.black,
                                        width: 2,
                                      ),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.zero,
                                      borderSide: BorderSide(
                                        color: _phoneController.text.isNotEmpty
                                            ? (InputValidationService.isPhoneInputValid(_phoneController.text) ? Colors.green : Colors.red)
                                            : Colors.black,
                                        width: 2,
                                      ),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.zero,
                                      borderSide: BorderSide(
                                        color: _phoneController.text.isNotEmpty
                                            ? (InputValidationService.isPhoneInputValid(_phoneController.text) ? Colors.green : Colors.red)
                                            : Colors.black,
                                        width: 3,
                                      ),
                                    ),
                                  ),
                                ),
                                
                                const SizedBox(height: 32),
                                
                                // Send code button
                                SizedBox(
                                  height: 64,
                                  child: ElevatedButton(
                                    onPressed: _isLoading || !InputValidationService.isPhoneInputValid(_phoneController.text) 
                                        ? null 
                                        : _sendVerificationCode,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _isLoading || !InputValidationService.isPhoneInputValid(_phoneController.text)
                                          ? Colors.grey[300]
                                          : Colors.black,
                                      foregroundColor: _isLoading || !InputValidationService.isPhoneInputValid(_phoneController.text)
                                          ? Colors.grey[600]
                                          : Colors.white,
                                      shape: const RoundedRectangleBorder(
                                        borderRadius: BorderRadius.zero,
                                      ),
                                      side: BorderSide(
                                        color: _isLoading || !InputValidationService.isPhoneInputValid(_phoneController.text)
                                            ? Colors.grey[400]!
                                            : Colors.black,
                                        width: 4,
                                      ),
                                    ),
                                    child: _isLoading
                                        ? const CircularProgressIndicator(
                                            color: Colors.white,
                                          )
                                        : Text(
                                            InputValidationService.getPhoneSaveButtonText(_phoneController.text),
                                            style: const TextStyle(
                                              fontSize: 18,
                                              fontWeight: FontWeight.w900,
                                              letterSpacing: 1.0,
                                            ),
                                          ),
                                  ),
                                ),
                              ] else ...[
                                // Verification code input
                                const Text(
                                  'Enter the verification code sent to your phone:',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.black,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: _codeController,
                                  keyboardType: TextInputType.number,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 24,
                                    color: Colors.black,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 4.0,
                                  ),
                                  decoration: InputDecoration(
                                    hintText: '123456',
                                    hintStyle: TextStyle(
                                      color: Colors.black.withValues(alpha: 0.4),
                                      letterSpacing: 4.0,
                                    ),
                                    filled: true,
                                    fillColor: Colors.white,
                                    border: const OutlineInputBorder(
                                      borderRadius: BorderRadius.zero,
                                      borderSide: BorderSide(
                                        color: Colors.black,
                                        width: 2,
                                      ),
                                    ),
                                    enabledBorder: const OutlineInputBorder(
                                      borderRadius: BorderRadius.zero,
                                      borderSide: BorderSide(
                                        color: Colors.black,
                                        width: 2,
                                      ),
                                    ),
                                    focusedBorder: const OutlineInputBorder(
                                      borderRadius: BorderRadius.zero,
                                      borderSide: BorderSide(
                                        color: Colors.black,
                                        width: 3,
                                      ),
                                    ),
                                  ),
                                ),
                                
                                const SizedBox(height: 32),
                                
                                // Verify code button
                                SizedBox(
                                  height: 64,
                                  child: ElevatedButton(
                                    onPressed: _isLoading ? null : _verifyCode,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.black,
                                      foregroundColor: Colors.white,
                                      shape: const RoundedRectangleBorder(
                                        borderRadius: BorderRadius.zero,
                                      ),
                                      side: const BorderSide(
                                        color: Colors.black,
                                        width: 4,
                                      ),
                                    ),
                                    child: _isLoading
                                        ? const CircularProgressIndicator(
                                            color: Colors.white,
                                          )
                                        : const Text(
                                            'VERIFY CODE',
                                            style: TextStyle(
                                              fontSize: 20,
                                              fontWeight: FontWeight.w900,
                                              letterSpacing: 1.2,
                                            ),
                                          ),
                                  ),
                                ),
                                
                                const SizedBox(height: 24),
                                
                                // Resend code button
                                TextButton(
                                  onPressed: _isLoading ? null : () async {
                                    setState(() {
                                      _codeController.clear();
                                    });
                                    await _resendVerificationCode();
                                  },
                                  child: _isLoading
                                      ? const SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(
                                            color: Colors.black,
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Text(
                                          'resend code',
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.black,
                                            decoration: TextDecoration.underline,
                                          ),
                                        ),
                                ),
                              ],
                              
                              const SizedBox(height: 32),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
