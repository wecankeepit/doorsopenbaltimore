import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'email_signin_screen.dart';
import 'phone_signin_screen.dart';
import '../../services/hybrid_user_service.dart';
import '../../services/auth_navigation_service.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: ['email'],
  );




  Future<void> _signInWithGoogle() async {
    try {
      print('Starting Google Sign-In...');

      // Trigger the authentication flow
      final GoogleSignInAccount? googleUser = await _googleSignIn.signIn();

      if (googleUser == null) {
        // User cancelled the sign-in
        print('User cancelled sign-in');
        return;
      }

      print('Google user authenticated: ${googleUser.email}');

      // Obtain the auth details from the request
      final GoogleSignInAuthentication googleAuth = await googleUser.authentication;
      print('Got authentication tokens');

      // Create a new credential
      final credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );

      print('Created Firebase credential');

      // Sign in to Firebase with the Google credential
      final UserCredential userCredential =
          await FirebaseAuth.instance.signInWithCredential(credential);

      print('Firebase sign-in successful: ${userCredential.user?.email}');

      // Set signInRoute for analytics
      if (userCredential.user != null) {
        await _setSignInRoute(userCredential.user!, 'Google');
        
        // Navigate directly to appropriate screen using the new navigation service
        await AuthNavigationService.navigateAfterAuth(context, userCredential.user!);
      }
    } catch (e) {
      print('Sign-in error: $e');
      // Handle sign-in errors
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Sign-in failed: ${e.toString()}'),
            backgroundColor: Colors.red,
            action: SnackBarAction(
              label: 'Details',
              onPressed: () {
                // Show detailed error in a dialog
                showDialog(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Sign-in Error'),
                    content: Text(e.toString()),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('OK'),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      }
    }
  }

  Future<void> _signInWithApple() async {
    try {
      print('Starting Apple Sign-In...');

      // Check if Apple Sign-In is available
      final isAvailable = await SignInWithApple.isAvailable();
      if (!isAvailable) {
        throw Exception('Apple Sign-In is not available on this device');
      }

      // Trigger the authentication flow
      final appleCredential = await SignInWithApple.getAppleIDCredential(
        scopes: [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
      );

      print('Apple user authenticated: ${appleCredential.email ?? "email not provided"}');

      // Create an OAuthCredential from the Apple ID credential
      final oauthCredential = OAuthProvider('apple.com').credential(
        idToken: appleCredential.identityToken,
        accessToken: appleCredential.authorizationCode,
      );

      print('Created Firebase credential');

      // Sign in to Firebase with the Apple credential
      final UserCredential userCredential =
          await FirebaseAuth.instance.signInWithCredential(oauthCredential);

      print('Firebase sign-in successful: ${userCredential.user?.email}');

      // Set signInRoute for analytics
      if (userCredential.user != null) {
        await _setSignInRoute(userCredential.user!, 'Apple');
        
        // Navigate directly to appropriate screen using the new navigation service
        await AuthNavigationService.navigateAfterAuth(context, userCredential.user!);
      }
    } catch (e) {
      print('Apple Sign-in error: $e');
      // Handle sign-in errors
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Apple Sign-in failed: ${e.toString()}'),
            backgroundColor: Colors.red,
            action: SnackBarAction(
              label: 'Details',
              onPressed: () {
                // Show detailed error in a dialog
                showDialog(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Apple Sign-in Error'),
                    content: Text(e.toString()),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('OK'),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      }
    }
  }

  void _navigateToEmailSignIn() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => const EmailSignInScreen(),
      ),
    );
  }

  void _navigateToPhoneSignIn() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => const PhoneSignInScreen(),
      ),
    );
  }

  Future<void> _signOut() async {
    try {
      await FirebaseAuth.instance.signOut();
      await _googleSignIn.signOut();
      print('Signed out successfully');
    } catch (e) {
      print('Sign out error: $e');
    }
  }

  /// Get the day and date for the event
  String _getDayAndDate() {
    // Doors Open Baltimore 2025 is scheduled for October 25, 2025
    final eventDateTime = DateTime(2025, 10, 25); // October 25, 2025
    
    // Get the day of the week
    final dayOfWeek = _getDayOfWeekName(eventDateTime.weekday);
    
    return '$dayOfWeek, OCTOBER 25';
  }

  /// Convert weekday number to day name
  String _getDayOfWeekName(int weekday) {
    const days = [
      'SUNDAY',    // 7 (DateTime uses 1-7, but we want Sunday to be 7)
      'MONDAY',    // 1
      'TUESDAY',   // 2
      'WEDNESDAY', // 3
      'THURSDAY',  // 4
      'FRIDAY',    // 5
      'SATURDAY',  // 6
    ];
    
    // DateTime.weekday returns 1-7 (Monday=1, Sunday=7)
    // We want to map this to our array where Sunday=0, Monday=1, etc.
    final index = weekday == 7 ? 0 : weekday;
    return days[index];
  }

  /// Set the signInRoute field for analytics and ensure user profile exists
  /// In TRUE hybrid mode: Create users in production first, then sync to local emulator
  Future<void> _setSignInRoute(User user, String route) async {
    try {
      print('🔧 TRUE HYBRID MODE: Setting signInRoute for user ${user.uid} with route: $route');
      print('🔧 TRUE HYBRID MODE: Will create user in PRODUCTION first, then sync to emulator');
      
      // Check if user profile already exists in LOCAL emulator
      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      
      if (!userDoc.exists) {
        // Create minimal user profile using hybrid service
        final Map<String, dynamic> userData = {
          'uid': user.uid,
          'email': user.email ?? 'unknown@example.com',
          'signInRoute': route,
          'partySize': null, // Will be set when user first checks in
          'randomColor': HybridUserService.generateRandomColor(),
          'roles': <String, dynamic>{},
          // Don't set greetingName - this will trigger GreetingScreen
        };

        await HybridUserService.createUserProfile(user, userData);

        print('🔧 TRUE HYBRID MODE: User profile created in production and synced to emulator for $route user: ${user.uid}');
      } else {
        // Update signInRoute for existing user and ensure all required fields are present
        final userData = {
          'uid': user.uid,
          'email': user.email ?? 'unknown@example.com',
          'signInRoute': route,
          'randomColor': HybridUserService.generateRandomColor(),
          'roles': <String, dynamic>{},
        };
        
        await HybridUserService.createUserProfile(user, userData);
        
        print('🔧 HYBRID MODE: Updated signInRoute and missing fields for existing user: ${user.uid}');
      }
      
      print('Set signInRoute to $route for user: ${user.uid}');
    } catch (e) {
      print('Error setting signInRoute: $e');
    }
  }

  /// Generate a random bright color for visual linking
  String _generateRandomColor() {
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        color: Colors.black, // Black background like mockup
        child: SafeArea(
          child: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: MediaQuery.of(context).size.height - MediaQuery.of(context).padding.top - MediaQuery.of(context).padding.bottom,
              ),
              child: IntrinsicHeight(
                child: Column(
                  children: [
                    // Top section with WELCOME text
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.all(16.0),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            const SizedBox(height: 40),
                            RichText(
                              textAlign: TextAlign.center,
                              text: TextSpan(
                                children: [
                                  const TextSpan(
                                    text: 'ARE YOU READY TO NAVIGATE ',
                                    style: TextStyle(
                                      fontSize: 28, // Reduced from 32 to prevent overflow
                                      fontWeight: FontWeight.w900,
                                      color: Colors.white,
                                      height: 1.1,
                                      letterSpacing: -1,
                                    ),
                                  ),
                                  TextSpan(
                                    text: 'DOORS OPEN BALTIMORE',
                                    style: TextStyle(
                                      fontSize: 28, // Reduced from 32 to prevent overflow
                                      fontWeight: FontWeight.w900,
                                      color: const Color(0xFFFFD700), // Yellow color to match design
                                      height: 1.1,
                                      letterSpacing: -1,
                                    ),
                                  ),
                                  const TextSpan(
                                    text: ' THIS YEAR ON ',
                                    style: TextStyle(
                                      fontSize: 28, // Reduced from 32 to prevent overflow
                                      fontWeight: FontWeight.w900,
                                      color: Colors.white,
                                      height: 1.1,
                                      letterSpacing: -1,
                                    ),
                                  ),
                                  TextSpan(
                                    text: _getDayAndDate(),
                                    style: TextStyle(
                                      fontSize: 28, // Reduced from 32 to prevent overflow
                                      fontWeight: FontWeight.w900,
                                      color: const Color(0xFFFFD700), // Yellow color to match design
                                      height: 1.1,
                                      letterSpacing: -1,
                                    ),
                                  ),
                                  const TextSpan(
                                    text: '?',
                                    style: TextStyle(
                                      fontSize: 28, // Reduced from 32 to prevent overflow
                                      fontWeight: FontWeight.w900,
                                      color: Colors.white,
                                      height: 1.1,
                                      letterSpacing: -1,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 20), // Add some spacing before yellow section
                          ],
                        ),
                      ),
                    ),
                    
                    // Yellow section with buttons (like mockup)
                    Flexible(
                      child: Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.identity()
                          ..rotateZ(-0.1) // Slight rotation like mockup
                          ..scale(1.1), // Slight scale like mockup
                        child: Container(
                          color: const Color(0xFFFFD700), // Yellow like mockup
                          child: Transform(
                            alignment: Alignment.center,
                            transform: Matrix4.identity()..rotateZ(0.1), // Counter-rotate content
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 40.0),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  // Phone Sign-In Button (Primary)
                                  SizedBox(
                                    width: double.infinity,
                                    height: 64,
                                    child: ElevatedButton(
                                      onPressed: _navigateToPhoneSignIn,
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
                                      child: const Text(
                                        'PHONE SIGN-IN',
                                        style: TextStyle(
                                          fontSize: 24,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: 1.2,
                                        ),
                                      ),
                                    ),
                                  ),

                                  // Flexible space to center the continue section
                                  const Spacer(),

                                  // "I prefer to sign in with" text with clickable options
                                  RichText(
                                    textAlign: TextAlign.center,
                                    text: TextSpan(
                                      style: const TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.black,
                                        letterSpacing: 0.8,
                                        height: 1.0, // Single line spacing
                                      ),
                                      children: [
                                        const TextSpan(
                                          text: 'I prefer to sign in with\n',
                                        ),
                                        if (defaultTargetPlatform == TargetPlatform.android) ...[
                                          TextSpan(
                                            text: 'my Google account\n',
                                            style: const TextStyle(
                                              decoration: TextDecoration.underline,
                                            ),
                                            recognizer: TapGestureRecognizer()
                                              ..onTap = _signInWithGoogle,
                                          ),
                                        ] else if (defaultTargetPlatform == TargetPlatform.iOS) ...[
                                          TextSpan(
                                            text: 'my Apple account\n',
                                            style: const TextStyle(
                                              decoration: TextDecoration.underline,
                                            ),
                                            recognizer: TapGestureRecognizer()
                                              ..onTap = _signInWithApple,
                                          ),
                                        ],
                                        TextSpan(
                                          text: 'my email',
                                          style: const TextStyle(
                                            decoration: TextDecoration.underline,
                                          ),
                                          recognizer: TapGestureRecognizer()
                                            ..onTap = _navigateToEmailSignIn,
                                        ),
                                      ],
                                    ),
                                  ),
                                  
                                  // Flexible space to center the continue section
                                  const Spacer(),
                                ],
                              ),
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
        ),
      ),
    );
  }
}
