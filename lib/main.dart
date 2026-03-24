import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:app_links/app_links.dart';
import 'firebase_options.dart';
import 'features/auth/auth_screen.dart';
import 'features/greeting/greeting_screen.dart';
import 'features/sites/site_list_screen.dart';
import 'services/emulator_sync_service.dart';
import 'services/checkin_service.dart';
import 'widgets/auth_guard.dart';

// Firebase configuration flags
const bool useLocalAuth = false; // Use production Auth for Functions authentication
const bool useLocalFirestore = false; // Use local Firestore emulator for development
const bool useLocalFunctions = false; // Set to true to use local Functions for adminDeleteUser

Future<void> _configureFirebaseEmulators() async {
  // FORCE PRODUCTION MODE FOR PHYSICAL DEBUGGING
  // DO NOT configure any emulators - force production mode
  // This ensures magic links point to production URLs
}

void main() async {
  try {
    WidgetsFlutterBinding.ensureInitialized();
    
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );

    // Get App Check debug token for development
    if (kDebugMode) {
      try {
        // This will print the debug token to console
        // Add it to Firebase Console → App Check → Apps → Android → Debug tokens
        print('🔑 To get App Check debug token, check logcat for:');
        print('🔑 "DebugAppCheckProvider" or "AppCheckDebugSecret"');
      } catch (e) {
        print('⚠️ Could not log debug info: $e');
      }
    }

    // Configure emulators for debug mode
    await _configureFirebaseEmulators();

    // PRODUCTION MODE: Skip HybridUserService initialization
    // This ensures the app uses production Firestore consistently for all operations

    // Handle email link authentication
    _handleEmailLinkAuth();

    runApp(const MyApp());
  } catch (e) {
    print('❌ Critical error during app initialization: $e');
    // Still run the app even if initialization fails
    // This prevents the app from crashing completely
    runApp(const MyApp());
  }
}

void _handleEmailLinkAuth() {
  // Handle deep links for email authentication
  _handleDeepLinks();
}

void _handleDeepLinks() {
  try {
    final appLinks = AppLinks();
    
    // Handle app links when app is already running
    appLinks.uriLinkStream.listen(
      (Uri uri) {
        try {
          _processEmailLink(uri.toString());
        } catch (e) {
          print('❌ Error processing email link from stream: $e');
        }
      }, 
      onError: (err) {
        print('❌ Deep link stream error: $err');
      }
    );
    
    // Handle app links when app is launched from a link
    appLinks.getInitialLink().then((Uri? uri) {
      if (uri != null) {
        try {
          _processEmailLink(uri.toString());
        } catch (e) {
          print('❌ Error processing initial email link: $e');
        }
      }
    }).catchError((err) {
      print('❌ Error getting initial link: $err');
    });
  } catch (e) {
    print('❌ Error initializing deep link handling: $e');
  }
}

// Process email link authentication when user clicks the link
Future<void> _processEmailLink(String linkUrl) async {
  try {
    String? actualFirebaseUrl;
    String? email;
    
    // Handle custom scheme URLs
    if (linkUrl.startsWith('doorsopenbaltimore://')) {
      final uri = Uri.parse(linkUrl);
      
      // Extract the original Firebase URL and email from custom scheme
      actualFirebaseUrl = uri.queryParameters['url'];
      email = uri.queryParameters['email'];
    } else {
      // Direct Firebase URL
      actualFirebaseUrl = linkUrl;
      
      // Try to extract email from URL parameters
      try {
        final uri = Uri.parse(linkUrl);
        email = uri.queryParameters['email'];
      } catch (e) {
        print('⚠️ Could not extract email from URL: $e');
      }
    }
    
    // Check if this is a Firebase auth link
    if (actualFirebaseUrl != null && (actualFirebaseUrl.contains('__/auth/action') || actualFirebaseUrl.contains('auth-success'))) {
      // If no email extracted, try SharedPreferences
      if (email == null) {
        final prefs = await SharedPreferences.getInstance();
        email = prefs.getString('email_for_signin');
      }
      
      if (email != null && FirebaseAuth.instance.isSignInWithEmailLink(actualFirebaseUrl)) {
        // Complete the sign-in with the email link
        final credential = await FirebaseAuth.instance.signInWithEmailLink(
          email: email,
          emailLink: actualFirebaseUrl,
        );
        
        // Create user profile if needed
        if (credential.user != null) {
          await _createUserProfileFromEmailLink(credential.user!);
          
          // Clear the stored email
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove('email_for_signin');
        }
      } else {
        print('❌ No valid email found for email link authentication');
      }
    }
  } catch (e) {
    print('❌ Error processing email link: $e');
  }
}

// Create user profile for email link authentication
Future<void> _createUserProfileFromEmailLink(User user) async {
  try {
    // Generate random color for user
    final colors = ['#FF0000', '#00FF00', '#0000FF', '#FFFF00', '#FF00FF', '#00FFFF', '#FFA500', '#800080', '#008000', '#000080'];
    final randomColor = colors[(DateTime.now().millisecondsSinceEpoch) % colors.length];
    
    final userData = {
      'uid': user.uid,
      'email': user.email ?? 'unknown@example.com',
      'signInRoute': 'email',
      'randomColor': randomColor,
      'roles': <String, dynamic>{},
      'createdAt': FieldValue.serverTimestamp(),
      // Don't set greetingName - this will trigger GreetingScreen
    };
    
    await FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .set(userData);
    
    // Add a small delay to ensure the user profile is fully written to Firestore
    // before the AuthWrapper checks for it
    await Future.delayed(const Duration(milliseconds: 500));
  } catch (e) {
    print('Error creating user profile from email link: $e');
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Doors Open Baltimore',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
        useMaterial3: true,
      ),
      home: const AuthGuard(
        child: MainApp(),
      ),
    );
  }
}

class AuthWrapper extends StatefulWidget {
const AuthWrapper({super.key});

  @override
  State<AuthWrapper> createState() => _AuthWrapperState();

  /// Simple check for deleted accounts - detects "NO NAME SET" state immediately
  static Future<bool> checkForDeletedAccount(BuildContext context) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        return false; // Not authenticated
      }

      // Get user document to check greetingName
      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();

      if (!userDoc.exists) {
        await _signOutDeletedUser(context);
        return false;
      }

      final userData = userDoc.data() as Map<String, dynamic>?;
      final greetingName = userData?['greetingName'] as String?;
      final isDeletedByAdmin = userData?['isDeletedByAdmin'] as bool? ?? false;

      // Only treat as deleted if explicitly marked by admin OR if greetingName is "NO NAME SET"
      if (isDeletedByAdmin || greetingName == "NO NAME SET") {
        await _signOutDeletedUser(context);
        return false;
      }

      // Users without greetingName are just new users, not deleted
      return true; // User is valid
    } catch (e) {
      // If we can't check, assume user is valid to avoid false positives
      return true;
    }
  }

  /// Sign out user who was deleted by admin
  static Future<void> _signOutDeletedUser(BuildContext context) async {
    try {
      // Immediately sign out first to stop all Firebase operations
      await FirebaseAuth.instance.signOut();
      
      // Show a message to the user after sign-out
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Your account has been removed by an admin.'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 2),
          ),
        );
      }
      
      // Clean up local state
      await _cleanupLocalState();
      
    } catch (e) {
      // Force sign-out even if there's an error
      try {
        await FirebaseAuth.instance.signOut();
      } catch (signOutError) {
        print('Emergency sign out failed: $signOutError');
      }
    }
  }

  /// Clean up local state after sign-out
  static Future<void> _cleanupLocalState() async {
    try {
      // Clear SharedPreferences to remove any cached state
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
      
      // Clear Firestore offline cache to prevent permission errors
      try {
        await FirebaseFirestore.instance.clearPersistence();
      } catch (cacheError) {
        // This is expected if there are active listeners
      }
      
    } catch (e) {
      // Cleanup error - non-critical
    }
  }

  /// Static version of auth error handler for use in static methods (legacy)
  static Future<void> _handleAuthTokenErrorStatic() async {
    // Use the new cleanup approach
    await _cleanupLocalState();
  }
}

class _AuthWrapperState extends State<AuthWrapper> {
  StreamSubscription<User?>? _authSubscription;
  bool _isAuthReady = false;
  bool _isCheckingAuth = false;
  User? _currentUser;
  Future<bool>? _authReadyFuture;
  
  /// Clear user-specific SharedPreferences to prevent cross-user contamination
  Future<void> _clearUserSpecificPreferences(User user) async {
    try {
      final checkInService = CheckInService();
      await checkInService.clearUserSpecificPreferences();
    } catch (e) {
      // Don't block auth flow if cleanup fails
    }
  }

  /// Auto-sync emulator data for user in hybrid mode
  Future<void> _autoSyncForUser(User user) async {
    try {
      await EmulatorSyncService.autoSyncIfNeeded(
        specificUserId: user.uid,
      );
    } catch (e) {
      // Don't block auth flow if sync fails
    }
  }

  /// Sync I'M HERE state with queue state for user
  Future<void> _syncQueueStateForUser(User user) async {
    try {
      final checkInService = CheckInService();
      await checkInService.syncHereLocationWithQueue();
    } catch (e) {
      // Don't block auth flow if sync fails
    }
  }

  /// Ensure authentication is ready and token is valid before proceeding
  Future<bool> _ensureAuthReady() async {
    if (_isCheckingAuth) {
      return _isAuthReady;
    }
    if (_isAuthReady) {
      return true; // Skip validation if already ready
    }
    
    _isCheckingAuth = true;
    
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        _isAuthReady = false;
        return false;
      }
      
      // Get token without forcing refresh first - only refresh if needed
      try {
        await user.getIdToken(false);
      } catch (tokenError) {
        try {
          await user.getIdToken(true); // Force refresh only if needed
        } catch (refreshError) {
          // For newly authenticated users, the token might not be immediately available
          // Give them a short grace period
          await Future.delayed(const Duration(milliseconds: 500));
          try {
            await user.getIdToken(false);
          } catch (finalError) {
            rethrow; // This will be caught by the outer try-catch
          }
        }
      }
      
      _isAuthReady = true;
      return true;
    } catch (e) {
      if (e.toString().contains('INVALID_REFRESH_TOKEN') || 
          e.toString().contains('UNAUTHENTICATED') ||
          e.toString().contains('INVALID_CUSTOM_TOKEN')) {
        await _handleAuthTokenError();
      }
      
      _isAuthReady = false;
      return false;
    } finally {
      _isCheckingAuth = false;
    }
  }
  
  @override
  void initState() {
    super.initState();
    
    // Listen to auth state changes with proper disposal and error handling
    _authSubscription = FirebaseAuth.instance.authStateChanges().listen(
(User? user) {
        // Only update state if the user actually changed
        bool userChanged = (_currentUser?.uid != user?.uid);
        _currentUser = user;
        
        // Reset auth ready state when user changes
        if (userChanged) {
          // Only reset auth ready state if user is null (signed out)
          // For newly signed in users, give them a chance to be validated
          if (user == null) {
            _isAuthReady = false;
          } else {
            _isAuthReady = false; // Still reset, but will be re-validated
          }
          _isCheckingAuth = false;
          _authReadyFuture = null; // Clear cached future
          
          // Clear user-specific SharedPreferences to prevent cross-user contamination
          if (user != null) {
            _clearUserSpecificPreferences(user);
          }
          
          // Auto-sync emulator data for new user in hybrid mode
          if (user != null) {
            _autoSyncForUser(user);
          }
          
          // Sync I'M HERE state with queue state for new user
          if (user != null) {
            _syncQueueStateForUser(user);
          }
        }
        
        // Only call setState if user actually changed to avoid unnecessary rebuilds
        if (mounted && userChanged) {
          setState(() {});
        }
      },
      onError: (error) {
        // Handle auth errors, especially token refresh failures
        if (error.toString().contains('INVALID_REFRESH_TOKEN') || 
            error.toString().contains('UNAUTHENTICATED') ||
            error.toString().contains('INVALID_CUSTOM_TOKEN')) {
          _handleAuthTokenError();
        }
      },
    );
    
    // Also check immediately for current user
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final currentUser = FirebaseAuth.instance.currentUser;
      // Only call setState if we don't already have this user tracked
      if (currentUser != null && mounted && _currentUser?.uid != currentUser.uid) {
        _currentUser = currentUser;
        setState(() {});
      }
    });
  }

  /// Handle authentication token errors by clearing invalid state
  Future<void> _handleAuthTokenError() async {
    try {
      // Clear SharedPreferences to remove any cached state
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
      
      // Force sign out to clear invalid Firebase state
      await FirebaseAuth.instance.signOut();
      
      // Trigger a rebuild to show auth screen
      if (mounted) {
        setState(() {});
      }
    } catch (e) {
      print('Error during token error handling: $e');
    }
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Get current user directly instead of using StreamBuilder
    final currentUser = FirebaseAuth.instance.currentUser;
    
    // Show AuthScreen if user is not logged in
    if (currentUser == null) {
      return const AuthScreen();
    }

    // User is logged in, ensure auth is ready before accessing Firestore
    // Cache the future to avoid creating new futures on every rebuild
    _authReadyFuture ??= _ensureAuthReady();
    
    return FutureBuilder<bool>(
      future: _authReadyFuture,
      builder: (context, authSnapshot) {
        if (authSnapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(
              child: CircularProgressIndicator(),
            ),
          );
        }

        if (!authSnapshot.hasData || !authSnapshot.data!) {
          return const AuthScreen();
        }

        // Auth is ready, now check if they've completed greeting setup
        // Add a small delay for newly authenticated users to ensure user document is created
        return FutureBuilder<Widget>(
          future: _processUserDocument(currentUser),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Scaffold(
                body: Center(
                  child: CircularProgressIndicator(),
                ),
              );
            }
            
            if (snapshot.hasError) {
              return const AuthScreen();
            }
            
            return snapshot.data ?? const AuthScreen();
          },
        );
      },
    );
  }

  /// Process user document with phone number check and return appropriate widget
  Future<Widget> _processUserDocument(User currentUser) async {
    try {
      // Add a delay for newly authenticated users to ensure user document is created
      // Increased delay for magic link authentication to ensure profile is fully created
      await Future.delayed(const Duration(milliseconds: 1000));
      
      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(currentUser.uid)
          .get();
      
      // If user document doesn't exist, show GreetingScreen
      if (!userDoc.exists) {
        return const GreetingScreen();
      }

      final userData = userDoc.data() as Map<String, dynamic>?;
      final greetingName = userData?['greetingName'];
      
      if (userData == null || 
          !userData.containsKey('greetingName') ||
          greetingName == null ||
          greetingName.toString().isEmpty) {
        return const GreetingScreen();
      }

      // User has completed setup, show main app
      return const SiteListScreen();
      
    } catch (e) {
      return const AuthScreen();
    }
  }
  
  // Defensive phone number method removed - conversion process is now robust
}

