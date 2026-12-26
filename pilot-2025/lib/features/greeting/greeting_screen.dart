import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../services/user_color_service.dart';
import '../sites/site_list_screen.dart';

class GreetingScreen extends StatefulWidget {
  const GreetingScreen({super.key});

  @override
  State<GreetingScreen> createState() => _GreetingScreenState();
}

class _GreetingScreenState extends State<GreetingScreen> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _volunteerNameController = TextEditingController();
  final TextEditingController _adminPasswordController = TextEditingController();
  final UserColorService _userColorService = UserColorService();
  bool _isVolunteer = false;
  bool _isAdmin = false;
  bool _adminPasswordVerified = false;
  bool _isLoading = false;
  bool _obscurePassword = true;
  
  // User color variables
  Color _userBackgroundColor = const Color(0xFFFFD700); // Default yellow
  Color _userTextColor = Colors.black;

  @override
  void initState() {
    super.initState();
    _initializeUserName();
    _loadUserColors();
  }

  Future<void> _loadUserColors() async {
    final userColors = await _userColorService.getUserColors();
    setState(() {
      _userBackgroundColor = userColors['background']!;
      _userTextColor = userColors['text']!;
    });
  }

  void _initializeUserName() {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null && user.displayName != null) {
      _nameController.text = user.displayName!;
    }
  }

  void _onNameChanged(String value) {
    final isVolunteer = value.toLowerCase().contains('volunteer');
    final isAdmin = value.toLowerCase().contains('admin');
    setState(() {
      _isVolunteer = isVolunteer && !isAdmin; // Admin takes precedence over volunteer
      _isAdmin = isAdmin;
      if (!isVolunteer) {
        _volunteerNameController.clear();
      }
      if (!isAdmin) {
        _adminPasswordController.clear();
        _adminPasswordVerified = false;
      }
    });
  }

  void _onAdminPasswordChanged(String value) {
    setState(() {
      _adminPasswordVerified = value == 'your-admin-password';
    });
  }

  Future<void> _saveUserProfile() async {
    setState(() => _isLoading = true);

    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;

      final greetingName = _isAdmin && _adminPasswordVerified
          ? 'ADMIN'
          : _isVolunteer
              ? _volunteerNameController.text.trim()
              : _nameController.text.trim();

      if (greetingName.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter a name')),
        );
        return;
      }

      // For admin users, check if password is verified
      if (_isAdmin && !_adminPasswordVerified) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter the correct admin password')),
        );
        return;
      }

      // Create user profile in Firestore
      final now = DateTime.now();
      
      // ROBUST APPROACH: Extract partySize directly from email if it's a converted user
      int? existingPartySize;
      bool convertedFromNonApp = false;
      String? partySizeSource;
      String? existingPhoneNumber;
      String? existingPartySizeSource;
      bool existingTempEmail = false;
      Map<String, dynamic> existingRoles = <String, dynamic>{};
      
      // Check if this is a converted user by examining the email format
      final email = user.email ?? '';
      if (email.contains('@nonapp.doorsopenbaltimore.local')) {
        print('🎯 GreetingScreen: Detected converted user email: $email');
        
        // Extract party size AND phone number directly from email (most reliable method)
        final emailRegex = RegExp(r'^(\d{10,11})ps(\d+)@nonapp\.doorsopenbaltimore\.local$');
        final emailMatch = emailRegex.firstMatch(email);
        
        if (emailMatch != null) {
          existingPhoneNumber = emailMatch.group(1)!; // Extract phone number from email
          existingPartySize = int.tryParse(emailMatch.group(2)!);
          convertedFromNonApp = true; // Set conversion status from email detection
          existingTempEmail = true; // Set temp email flag from email detection
          partySizeSource = 'emailExtraction';
          print('🎯 GreetingScreen: Extracted phoneNumber from email: $existingPhoneNumber');
          print('🎯 GreetingScreen: Extracted partySize from email: $existingPartySize');
          print('🎯 GreetingScreen: Set convertedFromNonApp: $convertedFromNonApp');
          print('🎯 GreetingScreen: Set tempEmail: $existingTempEmail');
        }
      }
      
      // Fallback: Try to read from Firestore if email extraction failed
      if (existingPartySize == null) {
        print('🎯 GreetingScreen: Falling back to Firestore read for partySize');
        try {
          print('🎯 GreetingScreen: Reading existing user data from Firestore...');
          final existingDoc = await FirebaseFirestore.instance
              .collection('users')
              .doc(user.uid)
              .get(const GetOptions(source: Source.server));
          
          if (existingDoc.exists) {
            final existingData = existingDoc.data() as Map<String, dynamic>;
            existingPartySize = existingData['partySize'] as int?;
            convertedFromNonApp = existingData['convertedFromNonApp'] as bool? ?? false;
            partySizeSource = existingData['partySizeSource'] as String? ?? 'firestoreRead';
            existingPhoneNumber = existingData['phoneNumber'] as String?;
            existingPartySizeSource = existingData['partySizeSource'] as String?;
            existingTempEmail = existingData['tempEmail'] as bool? ?? false;
            existingRoles = existingData['roles'] as Map<String, dynamic>? ?? <String, dynamic>{};
            
            print('🎯 GreetingScreen: Read from Firestore - phoneNumber: $existingPhoneNumber');
            print('🎯 GreetingScreen: Read from Firestore - partySize: $existingPartySize');
            print('🎯 GreetingScreen: Read from Firestore - convertedFromNonApp: $convertedFromNonApp');
            print('🎯 GreetingScreen: Read from Firestore - partySizeSource: $existingPartySizeSource');
            print('🎯 GreetingScreen: Read from Firestore - tempEmail: $existingTempEmail');
          } else {
            print('🎯 GreetingScreen: No existing user document found');
          }
        } catch (e) {
          print('🎯 GreetingScreen: Error reading from Firestore: $e');
        }
      }
      
      print('🎯 GreetingScreen: Preserving existing partySize: $existingPartySize');
      print('🎯 GreetingScreen: Preserving existing phoneNumber: $existingPhoneNumber');
      print('🎯 GreetingScreen: convertedFromNonApp: $convertedFromNonApp');
      print('🎯 GreetingScreen: partySizeSource: $partySizeSource');
      print('🎯 GreetingScreen: existingRoles: $existingRoles');
      
      final Map<String, dynamic> userData = {
        'uid': user.uid,
        'email': user.email,
        'greetingName': greetingName,
        'partySize': existingPartySize, // Preserve existing party size (important for converted users)
        'phoneNumber': existingPhoneNumber, // Preserve existing phone number (extracted from email like partySize)
        'convertedFromNonApp': convertedFromNonApp, // CRITICAL: Preserve conversion status
        'tempEmail': existingTempEmail, // Preserve temp email flag
        'partySizeSource': existingPartySizeSource ?? partySizeSource, // Preserve party size source
        'greetingNameFirstDate': now,
        'greetingNameLastDate': now,
        'roles': existingRoles, // Preserve existing roles
      };

      // Add volunteer role if applicable
      if (_isVolunteer) {
        (userData['roles'] as Map<String, dynamic>)['volunteer_2025'] = true;
      }

      // Add admin role if applicable
      if (_isAdmin) {
        (userData['roles'] as Map<String, dynamic>)['admin_2025'] = true;
      }

      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .set(userData, SetOptions(merge: true));

      // Verify the save worked correctly
      final verifyDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      if (verifyDoc.exists) {
        final verifyData = verifyDoc.data() as Map<String, dynamic>;
        print('🎯 GreetingScreen VERIFICATION: Final partySize: ${verifyData['partySize']}');
        print('🎯 GreetingScreen VERIFICATION: Final phoneNumber: ${verifyData['phoneNumber']}');
        print('🎯 GreetingScreen VERIFICATION: Final convertedFromNonApp: ${verifyData['convertedFromNonApp']}');
        print('🎯 GreetingScreen VERIFICATION: Final tempEmail: ${verifyData['tempEmail']}');
        print('🎯 GreetingScreen VERIFICATION: Final partySizeSource: ${verifyData['partySizeSource']}');
        print('🎯 GreetingScreen VERIFICATION: Final greetingName: ${verifyData['greetingName']}');
        print('🎯 GreetingScreen VERIFICATION: All final data keys: ${verifyData.keys.toList()}');
      }

      // Navigate to Site List Screen
      if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (context) => const SiteListScreen(),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error saving profile: ${e.toString()}')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        color: _userBackgroundColor, // User's random color background
        child: SafeArea(
          child: Column(
            children: [
              // Main content area with scrollable content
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
                      
                      // Title - Large, bold text like mockup
                      Text(
                        'WHAT NAME SHOULD WE USE TO GREET YOU?',
                        style: TextStyle(
                          fontSize: 48,
                          fontWeight: FontWeight.w900,
                          color: _userTextColor,
                          height: 1.0,
                          letterSpacing: -1,
                        ),
                      ),

                      const SizedBox(height: 48),

                      // Name input field - Large, bold input like mockup
                      TextField(
                        controller: _nameController,
                        onChanged: _onNameChanged,
                        textInputAction: TextInputAction.done,
                        style: TextStyle(
                          fontSize: 40,
                          fontWeight: FontWeight.w900,
                          color: _userTextColor,
                        ),
                        decoration: InputDecoration(
                          hintText: 'TYPE YOUR NAME HERE',
                          hintStyle: const TextStyle(
                            color: Colors.grey,
                            fontSize: 40,
                            fontWeight: FontWeight.w900,
                          ),
                            border: UnderlineInputBorder(
                              borderSide: BorderSide(color: _userTextColor, width: 4),
                            ),
                            focusedBorder: UnderlineInputBorder(
                              borderSide: BorderSide(color: _userTextColor, width: 4),
                            ),
                            enabledBorder: UnderlineInputBorder(
                              borderSide: BorderSide(color: _userTextColor, width: 4),
                            ),
                        ),
                      ),

                      // Volunteer name field - appears when "volunteer" is detected
                      if (_isVolunteer) ...[
                        const SizedBox(height: 48),
                        Text(
                          'WHAT NAME SHOULD EXPLORERS USE TO GREET YOU?',
                          style: TextStyle(
                            fontSize: 36,
                            fontWeight: FontWeight.w900,
                            color: _userTextColor,
                            height: 1.0,
                            letterSpacing: -1,
                          ),
                        ),
                        const SizedBox(height: 24),
                        TextField(
                          controller: _volunteerNameController,
                          textInputAction: TextInputAction.done,
                          style: TextStyle(
                            fontSize: 40,
                            fontWeight: FontWeight.w900,
                            color: _userTextColor,
                          ),
                          decoration: InputDecoration(
                            hintText: 'TYPE YOUR VOLUNTEER NAME HERE',
                            hintStyle: const TextStyle(
                              color: Colors.grey,
                              fontSize: 40,
                              fontWeight: FontWeight.w900,
                            ),
                            border: UnderlineInputBorder(
                              borderSide: BorderSide(color: _userTextColor, width: 4),
                            ),
                            focusedBorder: UnderlineInputBorder(
                              borderSide: BorderSide(color: _userTextColor, width: 4),
                            ),
                            enabledBorder: UnderlineInputBorder(
                              borderSide: BorderSide(color: _userTextColor, width: 4),
                            ),
                          ),
                        ),
                      ],

                      // Admin password field - appears when "admin" is detected
                      if (_isAdmin) ...[
                        const SizedBox(height: 48),
                        Text(
                          'ENTER ADMIN PASSWORD:',
                          style: TextStyle(
                            fontSize: 36,
                            fontWeight: FontWeight.w900,
                            color: _userTextColor,
                            height: 1.0,
                            letterSpacing: -1,
                          ),
                        ),
                        const SizedBox(height: 24),
                        TextField(
                          controller: _adminPasswordController,
                          onChanged: _onAdminPasswordChanged,
                          obscureText: _obscurePassword,
                          textInputAction: TextInputAction.done,
                          style: TextStyle(
                            fontSize: 40,
                            fontWeight: FontWeight.w900,
                            color: _userTextColor,
                          ),
                          decoration: InputDecoration(
                            hintText: 'TYPE PASSWORD HERE',
                            hintStyle: const TextStyle(
                              color: Colors.grey,
                              fontSize: 40,
                              fontWeight: FontWeight.w900,
                            ),
                            suffixIcon: IconButton(
                              icon: Icon(
                                _obscurePassword ? Icons.visibility_off : Icons.visibility,
                                color: _userTextColor,
                                size: 32,
                              ),
                              onPressed: () {
                                setState(() {
                                  _obscurePassword = !_obscurePassword;
                                });
                              },
                            ),
                            border: UnderlineInputBorder(
                              borderSide: BorderSide(color: _userTextColor, width: 4),
                            ),
                            focusedBorder: UnderlineInputBorder(
                              borderSide: BorderSide(color: _userTextColor, width: 4),
                            ),
                            enabledBorder: UnderlineInputBorder(
                              borderSide: BorderSide(color: _userTextColor, width: 4),
                            ),
                          ),
                        ),
                      ],

                      // Admin confirmation - appears when admin password is verified
                      if (_isAdmin && _adminPasswordVerified) ...[
                        const SizedBox(height: 48),
                        Text(
                          'ADMIN ACCESS GRANTED',
                          style: TextStyle(
                            fontSize: 36,
                            fontWeight: FontWeight.w900,
                            color: Colors.green,
                            height: 1.0,
                            letterSpacing: -1,
                          ),
                        ),
                        const SizedBox(height: 24),
                        Text(
                          'YOU WILL BE LOGGED IN AS "ADMIN"',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w600,
                            color: _userTextColor,
                            height: 1.0,
                          ),
                        ),
                      ],
                      
                      // Add bottom padding to ensure content doesn't get hidden behind button
                      const SizedBox(height: 120),
                    ],
                  ),
                ),
                ),
              ),

              // Bottom section with button
              Padding(
                padding: const EdgeInsets.all(32.0),
                child: SizedBox(
                  width: double.infinity,
                  height: 64,
                  child: ElevatedButton(
                    onPressed: _isLoading ? null : _saveUserProfile,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.black,
                      foregroundColor: const Color(0xFFFFD700), // Yellow text
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.zero,
                      ),
                      side: const BorderSide(
                        color: Colors.black,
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
                        : const Text(
                            'LET\'S GO',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.2,
                            ),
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
    _nameController.dispose();
    _volunteerNameController.dispose();
    _adminPasswordController.dispose();
    super.dispose();
  }
}
