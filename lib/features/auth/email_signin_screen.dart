import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:http/http.dart' as http;
import 'auth_screen.dart';
import '../greeting/greeting_screen.dart';
import '../sites/site_list_screen.dart';
import '../../services/hybrid_user_service.dart';
import '../../services/auth_navigation_service.dart';
import '../../services/input_validation_service.dart';

class EmailSignInScreen extends StatefulWidget {
  const EmailSignInScreen({super.key});

  @override
  State<EmailSignInScreen> createState() => _EmailSignInScreenState();
}

class _EmailSignInScreenState extends State<EmailSignInScreen> {
  final TextEditingController _emailController = TextEditingController();
  final FirebaseAuth _auth = FirebaseAuth.instance;
  bool _isLoading = false;
  bool _emailSent = false;
  Timer? _authPollingTimer;
  String? _sessionId;

  @override
  void initState() {
    super.initState();
    // Configure Firebase Auth for email link authentication
    _configureEmailLinkAuth();
  }

  void _configureEmailLinkAuth() {
    // Set the action code settings for email link authentication
    _auth.setSettings(
      appVerificationDisabledForTesting: false, // Production mode
    );
  }

  Future<void> _sendSignInLink() async {
    if (_emailController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter your email address'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final email = _emailController.text.trim();
      
      // Generate unique session ID for this authentication attempt
      _sessionId = _generateSessionId();
      print('📱 Generated session ID: $_sessionId');
      
      // Configure the action code settings
      // Use production URL for physical debugging mode
      final actionCodeSettings = ActionCodeSettings(
        url: 'https://your-firebase-project-id.firebaseapp.com/auth-success?email=${Uri.encodeComponent(email)}&sessionId=$_sessionId',
        handleCodeInApp: true,
        iOSBundleId: 'com.example.doorsopenbaltimore',
        androidPackageName: 'com.example.doorsopenbaltimore',
        androidInstallApp: true,
        androidMinimumVersion: '21',
      );

      // Send the sign-in link
      await _auth.sendSignInLinkToEmail(
        email: email,
        actionCodeSettings: actionCodeSettings,
      );

      setState(() {
        _emailSent = true;
        _isLoading = false;
      });

      // Store the email for verification
      await _storeEmailForVerification(email);

      // Start polling for authentication
      _startAuthPolling();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Sign-in link sent to $email'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      setState(() => _isLoading = false);
      
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error sending sign-in link: ${e.toString()}'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _storeEmailForVerification(String email) async {
    // Store the email in SharedPreferences for verification
    // This is needed to complete the sign-in when the link is clicked
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('email_for_signin', email);
    print('Email stored for verification: $email');
  }

  Future<void> _createUserProfile(User user) async {
    try {
      // Create minimal user profile - let GreetingScreen handle the full setup
      final Map<String, dynamic> userData = {
        'uid': user.uid,
        'email': user.email ?? 'unknown@example.com',
        'signInRoute': 'email',
        'randomColor': HybridUserService.generateRandomColor(),
        'roles': <String, dynamic>{},
        // Don't set greetingName - this will trigger GreetingScreen
      };

      print('🔧 HYBRID MODE: Creating user profile with data: $userData');
      
      // Use hybrid user service for true hybrid mode
      await HybridUserService.createUserProfile(user, userData);

      print('✅ HYBRID MODE: User profile created successfully for: ${user.uid}');
      
      // Verify the document was created (check local emulator since that's what the app uses)
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      
      print('Verification - Document exists in emulator: ${doc.exists}');
      print('Verification - Document data: ${doc.data()}');
    } catch (e) {
      print('Error creating user profile: $e');
      rethrow; // Re-throw to see the error in the UI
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

  String _generateSessionId() {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final random = Random();
    return List.generate(16, (index) => chars[random.nextInt(chars.length)]).join();
  }

  void _startAuthPolling() {
    if (_sessionId == null) {
      print('❌ No session ID - cannot start polling');
      return;
    }
    
    print('🔄 Starting magic link status polling for session: $_sessionId');
    
    // Poll every 2 seconds for authentication status
    _authPollingTimer = Timer.periodic(const Duration(seconds: 2), (timer) async {
      try {
        // First check if user is already authenticated (from deep link handling)
        final currentUser = FirebaseAuth.instance.currentUser;
        if (currentUser != null) {
          print('✅ User already authenticated via deep link: ${currentUser.email}');
          timer.cancel();
          await _handleAlreadyAuthenticated(currentUser);
          return;
        }
        
        final response = await http.get(
          Uri.parse('https://us-central1-your-firebase-project-id.cloudfunctions.net/checkMagicLinkStatus?sessionId=$_sessionId'),
        );
        
        if (response.statusCode == 200) {
          final data = json.decode(response.body);
          final isAuthenticated = data['authenticated'] == true;
          final email = data['email'];
          
          print('🔍 Status check - Session: $_sessionId, Authenticated: $isAuthenticated');
          
          if (isAuthenticated && email != null) {
            print('✅ Magic link authenticated for: $email');
            timer.cancel();
            await _handleMagicLinkSuccess(email);
          }
        } else {
          print('⚠️ Status check failed: ${response.statusCode}');
        }
      } catch (e) {
        print('⚠️ Status check error: $e');
      }
    });
    
    // Stop polling after 10 minutes
    Timer(const Duration(minutes: 10), () {
      if (_authPollingTimer?.isActive == true) {
        print('⏰ Magic link polling timeout');
        _authPollingTimer?.cancel();
      }
    });
  }

  Future<void> _handleAlreadyAuthenticated(User user) async {
    try {
      print('🎉 User already authenticated via deep link: ${user.email}');
      
      // Stop the polling timer since authentication is complete
      _authPollingTimer?.cancel();
      
      // Clear stored email
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('email_for_signin');
      
      // Navigate directly to appropriate screen using the new navigation service
      await AuthNavigationService.navigateAfterAuth(context, user);
      
    } catch (e) {
      print('❌ Error handling already authenticated user: $e');
    }
  }

  Future<void> _handleMagicLinkSuccess(String email) async {
    try {
      print('🎉 Processing magic link success for: $email');
      
      if (_sessionId == null) {
        print('❌ No session ID available');
        return;
      }
      
      // Get Firebase Auth user and temporary password from Cloud Function
      print('🔧 Creating Firebase Auth user...');
      
      final userResponse = await http.post(
        Uri.parse('https://us-central1-your-firebase-project-id.cloudfunctions.net/createMagicLinkUser'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'sessionId': _sessionId,
          'email': email,
        }),
      );
      
      if (userResponse.statusCode == 200) {
        final userData = json.decode(userResponse.body);
        final tempPassword = userData['tempPassword'];
        final uid = userData['uid'];
        
        print('✅ Firebase Auth user created with UID: $uid');
        print('🔧 Signing in with temporary password...');
        
        // Sign in with email and temporary password
        final credential = await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: email,
          password: tempPassword,
        );
        
        print('🎉 Firebase Auth sign-in successful: ${credential.user?.email}');
        
        // Create user profile using HybridUserService
        final userProfileData = {
          'uid': credential.user!.uid,
          'email': credential.user!.email ?? email,
          'signInRoute': 'email',
          'randomColor': HybridUserService.generateRandomColor(),
          'roles': <String, dynamic>{},
          // Don't set greetingName - this will trigger GreetingScreen
        };
        
        await HybridUserService.createUserProfile(credential.user!, userProfileData);
        print('✅ User profile created/updated for magic link user: ${credential.user!.uid}');
        
        // Stop the polling timer since authentication is complete
        _authPollingTimer?.cancel();
        
        // Clear stored email
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('email_for_signin');
        
        print('🎉 Magic link authentication completed successfully!');
        
        // Show success message and navigate directly
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Magic link authentication successful! Loading...'),
              backgroundColor: Colors.green,
              duration: Duration(seconds: 2),
            ),
          );
          
          // Navigate directly to appropriate screen using the new navigation service
          await AuthNavigationService.navigateAfterAuth(context, credential.user!);
        }
        
      } else {
        print('❌ Failed to create Firebase Auth user: ${userResponse.statusCode}');
        print('❌ Response: ${userResponse.body}');
        
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Authentication failed. Please try again.'),
              backgroundColor: Colors.red,
            ),
          );
        }
      }
      
    } catch (e) {
      print('❌ Error handling magic link success: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Authentication error: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }
  
  void _handleSuccessfulAuthentication(User user) async {
    try {
      print('🎉 Processing successful authentication for: ${user.email}');
      
      // Create user profile using HybridUserService
      final userData = {
        'uid': user.uid,
        'email': user.email ?? 'unknown@example.com',
        'signInRoute': 'email',
        'randomColor': HybridUserService.generateRandomColor(),
        'roles': <String, dynamic>{},
        // Don't set greetingName - this will trigger GreetingScreen
      };
      
      await HybridUserService.createUserProfile(user, userData);
      print('✅ User profile created/updated for magic link user: ${user.uid}');
      
      // Clear stored email
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('email_for_signin');
      
      // Navigation will happen automatically via AuthWrapper
      print('✅ Magic link authentication completed - AuthWrapper will handle navigation');
      
    } catch (e) {
      print('❌ Error handling successful authentication: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        color: const Color(0xFFFFD700), // Yellow background like mockup
        child: SafeArea(
          child: Column(
            children: [
              // Header with back button
              Container(
                color: const Color(0xFFFFD700),
                padding: const EdgeInsets.all(16.0),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(
                        Icons.arrow_back,
                        color: Colors.black,
                        size: 32,
                      ),
                    ),
                    const SizedBox(width: 16),
                    const Text(
                      'SIGN IN WITH EMAIL',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                        color: Colors.black,
                        letterSpacing: -1,
                      ),
                    ),
                  ],
                ),
              ),

              // Main content
              Expanded(
                child: GestureDetector(
                  onTap: () => FocusScope.of(context).unfocus(),
                  behavior: HitTestBehavior.opaque,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(32.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                      const SizedBox(height: 40),
                      
                      if (!_emailSent) ...[
                        // Email input section
                        const Text(
                          'ENTER YOUR EMAIL ADDRESS',
                          style: TextStyle(
                            fontSize: 36,
                            fontWeight: FontWeight.w900,
                            color: Colors.black,
                            height: 1.0,
                            letterSpacing: -1,
                          ),
                        ),

                        const SizedBox(height: 48),

                        // Email input field
                        TextField(
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.done,
                          textCapitalization: TextCapitalization.none,
                          autocorrect: false,
                          enableSuggestions: false,
                          onChanged: (value) {
                            setState(() {
                              // Trigger rebuild to update validation feedback
                            });
                          },
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            color: Colors.black,
                          ),
                          decoration: InputDecoration(
                            hintText: 'your.email@example.com',
                            hintStyle: const TextStyle(
                              color: Colors.grey,
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                            ),
                            helperText: _emailController.text.isNotEmpty
                                ? InputValidationService.getEmailValidationFeedback(_emailController.text)
                                : null,
                            helperStyle: TextStyle(
                              color: _emailController.text.isNotEmpty
                                  ? (InputValidationService.isEmailInputValid(_emailController.text) ? Colors.green : Colors.red)
                                  : Colors.grey,
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                            ),
                            border: UnderlineInputBorder(
                              borderSide: BorderSide(
                                color: _emailController.text.isNotEmpty
                                    ? (InputValidationService.isEmailInputValid(_emailController.text) ? Colors.green : Colors.red)
                                    : Colors.black, 
                                width: 4
                              ),
                            ),
                            focusedBorder: UnderlineInputBorder(
                              borderSide: BorderSide(
                                color: _emailController.text.isNotEmpty
                                    ? (InputValidationService.isEmailInputValid(_emailController.text) ? Colors.green : Colors.red)
                                    : Colors.black, 
                                width: 4
                              ),
                            ),
                            enabledBorder: UnderlineInputBorder(
                              borderSide: BorderSide(
                                color: _emailController.text.isNotEmpty
                                    ? (InputValidationService.isEmailInputValid(_emailController.text) ? Colors.green : Colors.red)
                                    : Colors.black, 
                                width: 4
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(height: 48),

                        // Send link button
                        SizedBox(
                          width: double.infinity,
                          height: 64,
                          child: ElevatedButton(
                            onPressed: _isLoading || !InputValidationService.isEmailInputValid(_emailController.text) 
                                ? null 
                                : _sendSignInLink,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _isLoading || !InputValidationService.isEmailInputValid(_emailController.text)
                                  ? Colors.grey[300]
                                  : Colors.black,
                              foregroundColor: _isLoading || !InputValidationService.isEmailInputValid(_emailController.text)
                                  ? Colors.grey[600]
                                  : const Color(0xFFFFD700),
                              shape: const RoundedRectangleBorder(
                                borderRadius: BorderRadius.zero,
                              ),
                              side: BorderSide(
                                color: _isLoading || !InputValidationService.isEmailInputValid(_emailController.text)
                                    ? Colors.grey[400]!
                                    : Colors.black,
                                width: 4,
                              ),
                            ),
                            child: _isLoading
                                ? const SizedBox(
                                    height: 24,
                                    width: 24,
                                    child: CircularProgressIndicator(
                                      color: Color(0xFFFFD700),
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text(
                                    InputValidationService.getEmailSaveButtonText(_emailController.text),
                                    style: const TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 1.2,
                                    ),
                                  ),
                          ),
                        ),
                      ] else ...[
                        // Email sent confirmation
                        const Text(
                          'CHECK YOUR EMAIL',
                          style: TextStyle(
                            fontSize: 48,
                            fontWeight: FontWeight.w900,
                            color: Colors.black,
                            height: 1.0,
                            letterSpacing: -1,
                          ),
                        ),

                        const SizedBox(height: 32),

                        Text(
                          'We sent a sign-in link to:',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: Colors.black.withOpacity(0.8),
                          ),
                        ),

                        const SizedBox(height: 16),

                        Text(
                          _emailController.text.trim(),
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                            color: Colors.black,
                          ),
                        ),

                        const SizedBox(height: 32),

                        const Text(
                          'Click the link in your email to sign in. The link will expire in 1 hour.',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            color: Colors.black,
                            height: 1.4,
                          ),
                        ),

                        const SizedBox(height: 48),

                        // Resend magic link button
                        SizedBox(
                          width: double.infinity,
                          height: 64,
                          child: ElevatedButton(
                            onPressed: () async {
                              // Resend the magic link
                              await _sendSignInLink();
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.black,
                              foregroundColor: const Color(0xFFFFD700),
                              shape: const RoundedRectangleBorder(
                                borderRadius: BorderRadius.zero,
                              ),
                              side: const BorderSide(
                                color: Colors.black,
                                width: 4,
                              ),
                            ),
                            child: const Text(
                              'RESEND MAGIC LINK',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.2,
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(height: 16),

                        // Change email button
                        SizedBox(
                          width: double.infinity,
                          height: 64,
                          child: ElevatedButton(
                            onPressed: () {
                              setState(() {
                                _emailSent = false;
                              });
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              foregroundColor: Colors.black,
                              shape: const RoundedRectangleBorder(
                                borderRadius: BorderRadius.zero,
                              ),
                              side: const BorderSide(
                                color: Colors.black,
                                width: 4,
                              ),
                            ),
                            child: const Text(
                              'CHANGE EMAIL ADDRESS',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.2,
                              ),
                            ),
                          ),
                        ),
                      ],
                      
                      // Add bottom padding to prevent content from being cut off
                      const SizedBox(height: 32),
                    ],
                  ),
                ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _emailController.dispose();
    _authPollingTimer?.cancel();
    super.dispose();
  }
}
