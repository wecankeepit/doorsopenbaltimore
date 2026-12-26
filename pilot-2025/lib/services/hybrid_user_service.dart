import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import '../firebase_options.dart';

/// Service for handling user creation in true hybrid mode
/// Creates users in production Firestore first, then syncs to local emulator
class HybridUserService {
  static FirebaseFirestore? _productionFirestore;
  static FirebaseFirestore? _emulatorFirestore;
  
  // This will be set by main.dart during initialization
  static bool _useHybridUserCreation = false;

  /// Initialize the service with both production and emulator Firestore instances
  static Future<void> initialize({bool useHybridUserCreation = false}) async {
    _useHybridUserCreation = useHybridUserCreation;
    
    print('🔧 HybridUserService: Starting initialization in ${kDebugMode ? 'DEBUG' : 'RELEASE'} mode');
    print('🔧 HybridUserService: useHybridUserCreation = $_useHybridUserCreation');
    
    if (!kDebugMode) {
      print('🔧 HybridUserService: Release mode - skipping emulator setup');
      return; // Only initialize dual instances in debug mode
    }

    try {
      // Create a separate Firebase app for production access
      FirebaseApp? productionApp;
      try {
        productionApp = Firebase.app('production');
      } catch (e) {
        // App doesn't exist, create it
        productionApp = await Firebase.initializeApp(
          name: 'production',
          options: DefaultFirebaseOptions.currentPlatform,
        );
      }
      
      // Production Firestore (separate app instance)
      _productionFirestore = FirebaseFirestore.instanceFor(app: productionApp);

      // Local emulator Firestore (main app instance, already configured in main.dart)
      _emulatorFirestore = FirebaseFirestore.instance;

      print('🔧 HybridUserService: Initialized with production and emulator connections');
      print('🔧 HybridUserService: Production app: ${productionApp.name}');
      print('🔧 HybridUserService: Emulator uses main app instance');
      print('🔧 HybridUserService: Hybrid user creation: $_useHybridUserCreation');
    } catch (e) {
      print('❌ HybridUserService: Failed to initialize: $e');
    }
  }

  /// Create user profile in production first, then sync to emulator (hybrid mode)
  /// OR create in standard production mode only
  static Future<void> createUserProfile(User user, Map<String, dynamic> userData) async {
    
    if (!kDebugMode || !_useHybridUserCreation) {
      // Standard production mode: Check if user already exists (Cloud Function might have created it)
      print('🏭 HybridUserService: Standard production mode - checking if user exists first');
      
      final existingDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
          
      if (existingDoc.exists) {
        print('✅ HybridUserService: User already exists (likely created by Cloud Function)');
        final existingData = existingDoc.data() as Map<String, dynamic>;
        
        // Check if randomColor is missing and add it if needed
        if (!existingData.containsKey('randomColor') || existingData['randomColor'] == null) {
          print('🎨 HybridUserService: Adding missing randomColor to existing user');
          await FirebaseFirestore.instance
              .collection('users')
              .doc(user.uid)
              .update({'randomColor': generateRandomColor()});
        }
        
        // Update any fields that might be missing from Cloud Function
        final updateData = <String, dynamic>{};
        userData.forEach((key, value) {
          if (!existingData.containsKey(key) || existingData[key] == null) {
            updateData[key] = value;
          }
        });
        
        if (updateData.isNotEmpty) {
          await FirebaseFirestore.instance
              .collection('users')
              .doc(user.uid)
              .update(updateData);
          print('✅ HybridUserService: Updated missing fields: ${updateData.keys.join(', ')}');
        }
        return;
      }
      
      // User doesn't exist, create it manually (ensure randomColor is included)
      if (!userData.containsKey('randomColor') || userData['randomColor'] == null) {
        userData['randomColor'] = generateRandomColor();
        print('🎨 HybridUserService: Added randomColor to user data');
      }
      
      print('🔧 HybridUserService: Creating new user with data: $userData');
      print('🔧 HybridUserService: phoneNumber field present: ${userData.containsKey('phoneNumber')}');
      print('🔧 HybridUserService: phoneNumber value: ${userData['phoneNumber']}');
      
      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .set(userData);
      print('✅ HybridUserService: User created in production with randomColor');
      
      // Verify what was actually saved
      final savedDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      if (savedDoc.exists) {
        final savedData = savedDoc.data() as Map<String, dynamic>;
        print('🔍 HybridUserService: Verification - phoneNumber in saved doc: ${savedData.containsKey('phoneNumber')}');
        print('🔍 HybridUserService: Verification - saved phoneNumber value: ${savedData['phoneNumber']}');
        print('🔍 HybridUserService: Verification - all saved fields: ${savedData.keys.toList()}');
      }
      return;
    }

    // True hybrid mode: create in production first, then sync to emulator
    try {
      print('🔧 HybridUserService: TRUE HYBRID MODE - Creating user ${user.uid} in production first...');

      // Step 1: Create user in production Firestore
      if (_productionFirestore == null) {
        await initialize();
      }

      await _productionFirestore!
          .collection('users')
          .doc(user.uid)
          .set(userData);

      print('✅ HybridUserService: User created in production');

      // Step 2: Immediately sync to local emulator
      print('🔄 HybridUserService: Syncing user to local emulator...');

      if (_emulatorFirestore == null) {
        await initialize();
      }

      await _emulatorFirestore!
          .collection('users')
          .doc(user.uid)
          .set(userData);

      print('✅ HybridUserService: User synced to emulator');
      print('🎉 HybridUserService: True hybrid user creation completed');

    } catch (e) {
      print('❌ HybridUserService: Error in hybrid user creation: $e');
      
      // Fallback: create in current Firestore instance
      print('🔄 HybridUserService: Falling back to current Firestore instance...');
      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .set(userData);
    }
  }

  /// Check if Firestore is configured to use emulator
  static Future<bool> _isUsingEmulator() async {
    try {
      // Try to detect if we're using emulator by checking the host
      // This is a heuristic - in hybrid mode, the main instance uses emulator
      final instance = FirebaseFirestore.instance;
      
      // In hybrid mode, the main instance will be configured for emulator
      // We can't directly check the host, so we use the debug mode as proxy
      return kDebugMode;
    } catch (e) {
      return false;
    }
  }

  /// Update user profile in both production and emulator
  static Future<void> updateUserProfile(String userId, Map<String, dynamic> updates) async {
    if (!kDebugMode) {
      // In production mode, just update the default Firestore
      await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .update(updates);
      return;
    }

    try {
      print('🔧 HybridUserService: Updating user $userId in both databases...');

      // Update in production
      if (_productionFirestore != null) {
        await _productionFirestore!
            .collection('users')
            .doc(userId)
            .update(updates);
        print('✅ HybridUserService: User updated in production');
      }

      // Update in emulator
      if (_emulatorFirestore != null) {
        await _emulatorFirestore!
            .collection('users')
            .doc(userId)
            .update(updates);
        print('✅ HybridUserService: User updated in emulator');
      }

    } catch (e) {
      print('❌ HybridUserService: Error updating user: $e');
      
      // Fallback: update in current Firestore instance
      await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .update(updates);
    }
  }

  /// Check if hybrid mode is enabled
  static bool get isHybridMode {
    return kDebugMode; // Only use hybrid mode in debug builds
  }

  /// Generate a random bright color for visual linking
  static String generateRandomColor() {
    final colors = [
      '#FF00FF', // Magenta
      '#00FFFF', // Cyan
      '#FFFF00', // Yellow
      '#FF0000', // Red
      '#00FF00', // Green
      '#0000FF', // Blue
      '#FF8000', // Orange
      '#8000FF', // Purple
      '#FF0080', // Pink
      '#80FF00', // Lime
    ];
    colors.shuffle();
    return colors.first;
  }
}
