import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import '../../models/chat_message.dart';
import '../../services/group_chat_service.dart';
import '../../services/checkin_service.dart';
import '../../services/user_color_service.dart';
import '../../widgets/bottom_navigation_widget.dart';
import '../../widgets/chat_checkins_icon_widget.dart';
import '../auth/auth_screen.dart';
import '../../main.dart';

class GroupChatScreen extends StatefulWidget {
  const GroupChatScreen({super.key});

  @override
  State<GroupChatScreen> createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends State<GroupChatScreen> {
  final GroupChatService _chatService = GroupChatService();
  final CheckInService _checkInService = CheckInService();
  final UserColorService _userColorService = UserColorService();
  final TextEditingController _messageController = TextEditingController();
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final GoogleSignIn _googleSignIn = GoogleSignIn();
  
  bool _isAdmin = false;
  bool _canPost = false;
  bool _isLoading = true;
  int _delayTime = 2; // Default delay time in seconds
  bool _sosEnabled = false; // SOS toggle state
  Timer? _sosCheckTimer; // Timer to periodically check SOS status
  int _messageCount = 0; // Track number of messages for header display
  
  // User color variables
  Color _userBackgroundColor = const Color(0xFFFFD700); // Default yellow
  Color _userTextColor = Colors.black;

  @override
  void initState() {
    super.initState();
    _initializeScreen();
  }


  Future<void> _initializeScreen() async {
    await _loadUserColors();
    await _loadUserPermissions();
    
    // Ensure check-in data is initialized for chat posting
    // This is critical for users who post before visiting the OPENED tab
    await _checkInService.ensureFirstCheckedInSiteId();
    
    // Only load admin settings if user is volunteer or admin
    if (_isAdmin || await _checkInService.isVolunteer()) {
      await _loadAdminSettings();
    } else {
      // Set default values for explorers
      _delayTime = 2;
      _sosEnabled = false;
    }
    _startSOSStatusCheck();
    
    setState(() {
      _isLoading = false;
    });
  }

  Future<void> _loadUserColors() async {
    final userColors = await _userColorService.getUserColors();
    setState(() {
      _userBackgroundColor = userColors['background']!;
      _userTextColor = userColors['text']!;
    });
  }

  Future<void> _loadUserPermissions() async {
    print('=== Loading user permissions ===');
    final isAdmin = await _checkInService.isAdmin();
    final canPost = await _chatService.canPostMessage();
    print('isAdmin: $isAdmin');
    print('canPost: $canPost');
    setState(() {
      _isAdmin = isAdmin;
      _canPost = canPost;
    });
    print('Permissions set - _isAdmin: $_isAdmin, _canPost: $_canPost');
  }

  Future<void> _loadAdminSettings() async {
    final settings = await _chatService.getAdminSettings();
    setState(() {
      _delayTime = settings['delayTime'] ?? 2;
      _sosEnabled = settings['sosEnabled'] ?? false;
    });
  }

  void _startSOSStatusCheck() {
    // Only check SOS status for users who can post messages (volunteers/admins)
    if (!_canPost) {
      return; // Skip SOS status check for explorers
    }
    
    // Check SOS status every 2 seconds to keep UI in sync
    _sosCheckTimer = Timer.periodic(const Duration(seconds: 2), (timer) async {
      if (mounted) {
        final currentSosStatus = await _chatService.getSOSStatus();
        final currentCanPost = await _chatService.canPostMessage();
        if (_sosEnabled != currentSosStatus || _canPost != currentCanPost) {
          setState(() {
            _sosEnabled = currentSosStatus;
            _canPost = currentCanPost;
          });
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        backgroundColor: _userBackgroundColor,
        body: const Center(
          child: CircularProgressIndicator(),
        ),
      );
    }

    return Scaffold(
      backgroundColor: _userBackgroundColor,
      appBar: AppBar(
        backgroundColor: _userBackgroundColor,
        elevation: 0,
        automaticallyImplyLeading: false,
        title: Text(
          'GROUP CHAT ($_messageCount)',
          style: TextStyle(
            fontSize: 32,
            fontWeight: FontWeight.w900,
            color: _userTextColor,
            letterSpacing: -1,
          ),
        ),
        actions: [
          if (_isAdmin) _buildSOSButton(),
          _buildSettingsButton(),
        ],
      ),
      body: Column(
        children: [
          // Messages list
          Expanded(
            child: _buildMessagesList(),
          ),
          // Message input (only for volunteers/admins, disabled if SOS enabled)
          if (_canPost && !_sosEnabled) _buildMessageInput(),
        ],
      ),
      bottomNavigationBar: const BottomNavigationWidget(activeTab: 'chat'),
    );
  }


  Widget _buildSOSButton() {
    return GestureDetector(
      onTap: _showSOSModal,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Icon(
          Icons.emergency,
          size: 24,
          color: _sosEnabled ? Colors.red : _userTextColor,
        ),
      ),
    );
  }

  Widget _buildSettingsButton() {
    return GestureDetector(
      onTap: _showSettings,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Icon(
          Icons.settings,
          size: 24,
          color: _userTextColor,
        ),
      ),
    );
  }

  Widget _buildMessagesList() {
    return StreamBuilder<List<ChatMessage>>(
      stream: _isAdmin ? _chatService.getAdminMessagesStream() : _chatService.getMessagesStream(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }

        if (snapshot.hasError) {
          return Center(
            child: Text(
              'Error loading messages',
              style: TextStyle(color: _userTextColor),
            ),
          );
        }

        final messages = snapshot.data ?? [];

        // Update message count for header display
        if (messages.length != _messageCount) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              setState(() {
                _messageCount = messages.length;
              });
            }
          });
        }

        if (messages.isEmpty) {
          // Check if SOS is enabled to show appropriate message
          return Center(
            child: Text(
              _sosEnabled 
                ? 'GROUP CHAT HAS BEEN DISABLED'
                : 'WHAT SAY YOU?',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 18,
                fontWeight: _sosEnabled ? FontWeight.w900 : FontWeight.normal,
                color: _userTextColor.withOpacity(0.7),
              ),
            ),
          );
        }

        return ListView.builder(
          reverse: true, // Show newest messages at bottom
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, // Dismiss keyboard on scroll (iOS native pattern)
          padding: const EdgeInsets.all(16),
          itemCount: messages.length,
          itemBuilder: (context, index) {
            final message = messages[index];
            return _buildMessageBubble(message);
          },
        );
      },
    );
  }

  Widget _buildMessageBubble(ChatMessage message) {
    final messageColor = UserColorService.hexToColor(message.userRandomColor);
    final messageTextColor = UserColorService.getContrastTextColor(messageColor);
    final isCurrentUser = message.userId == _auth.currentUser?.uid;
    
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // For current user's messages, add flexible space on the left
          if (isCurrentUser) const Expanded(child: SizedBox()),
          
          // User identity (CHECK-INS icon with badges) and admin controls
          if (!isCurrentUser) ...[
            Column(
              children: [
                _buildUserIdentity(message),
                if (_isAdmin) ...[
                  const SizedBox(height: 8),
                  _buildAdminControls(message),
                  // Timer below toggle
                  if (message.isPendingModeration) ...[
                    const SizedBox(height: 4),
                    _buildPendingModerationIndicator(message),
                  ],
                ],
              ],
            ),
            const SizedBox(width: 12),
          ],
          
          // Message bubble - constrained width for better layout
          Flexible(
            flex: isCurrentUser ? 0 : 1,
            child: Container(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.of(context).size.width * 0.7,
              ),
              child: Column(
                crossAxisAlignment: isCurrentUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  // FROM site information
                  if (message.lastCheckInSiteName != null && message.lastCheckInSiteName!.isNotEmpty)
                    Text(
                      'FROM ${message.lastCheckInSiteName!.toUpperCase()}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _userTextColor.withOpacity(0.7),
                      ),
                    ),
                  const SizedBox(height: 4),
                  // Message content
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: messageColor,
                      borderRadius: BorderRadius.zero,
                      border: Border.all(color: Colors.black, width: 2),
                    ),
                    child: Text(
                      message.content,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: messageTextColor,
                      ),
                    ),
                  ),
                  // Timestamp positioned outside and below the message bubble
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(
                        _formatTimestamp(message.timestamp),
                        style: TextStyle(
                          fontSize: 12,
                          color: _userTextColor.withOpacity(0.6),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          
          // For other users' messages, show admin controls and identity on the right if current user
          if (isCurrentUser) ...[
            const SizedBox(width: 12),
            Column(
              children: [
                _buildUserIdentity(message),
                if (_isAdmin) ...[
                  const SizedBox(height: 8),
                  _buildAdminControls(message),
                  // Timer below toggle
                  if (message.isPendingModeration) ...[
                    const SizedBox(height: 4),
                    _buildPendingModerationIndicator(message),
                  ],
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildUserIdentity(ChatMessage message) {
    // Use the RECEIVER's colors (current user) for nav icon visibility, not the sender's colors
    // This ensures the sender's icon is always visible on the receiver's screen
    final receiverBackgroundColor = _userBackgroundColor;
    final receiverTextColor = _userTextColor;
    
    // Determine role text based on message sender's role
    String roleText;
    if (message.isAdmin) {
      roleText = 'ADMIN';
    } else if (message.isVolunteer) {
      roleText = 'VOLUNTEER';
    } else {
      roleText = 'EXPLORER';
    }
    
    return _buildRoleIconWidget(
      roleText: roleText,
      starRatingCount: message.starRatingCount > 0 ? message.starRatingCount : null,
      checkInCount: message.totalCheckIns > 0 ? message.totalCheckIns : null,
      userBackgroundColor: receiverBackgroundColor,
      userTextColor: receiverTextColor,
    );
  }

  Widget _buildRoleIconWidget({
    required String roleText,
    int? starRatingCount,
    int? checkInCount,
    required Color userBackgroundColor,
    required Color userTextColor,
  }) {
    // Build the number display showing only the first number (starRatingCount)
    String numberDisplay = '';
    if (starRatingCount != null && starRatingCount > 0) {
      numberDisplay = '$starRatingCount';
    } else if (checkInCount != null && checkInCount > 0) {
      numberDisplay = '$checkInCount';
    } else {
      numberDisplay = '0';
    }

    return Transform.rotate(
      angle: 0, // No rotation
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Star and number display - matching the OPENED icon format exactly (half size)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '★',
                style: TextStyle(
                  fontSize: 10, // Half of 20
                  color: userTextColor,
                ),
              ),
              const SizedBox(width: 2), // Half of 4
              Text(
                numberDisplay,
                style: TextStyle(
                  fontSize: 12, // Half of 24
                  fontWeight: FontWeight.w900,
                  color: userTextColor,
                  letterSpacing: -1.0,
                  height: 1.0,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2), // Half of 4
          // Role icon instead of text
          Icon(
            _getRoleIcon(roleText),
            size: 24, // Much bigger for visibility
            color: userTextColor, // Use the same color as text
          ),
        ],
      ),
    );
  }

  /// Get the appropriate icon for the role
  IconData _getRoleIcon(String roleText) {
    switch (roleText) {
      case 'EXPLORER':
        return Icons.explore; // Compass icon
      case 'VOLUNTEER':
      case 'ADMIN':
        return Icons.volunteer_activism; // Hand holding heart icon
      default:
        return Icons.explore; // Default to compass
    }
  }

  Widget _buildAdminControls(ChatMessage message) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // SHOW label above toggle
        Text(
          'SHOW',
          style: TextStyle(
            fontSize: 8,
            fontWeight: FontWeight.w700,
            color: _userTextColor,
          ),
        ),
        const SizedBox(height: 2),
        // Vertical toggle control
        GestureDetector(
          onTap: () => message.isVisible 
            ? _chatService.hideMessage(message.id)
            : _chatService.showMessage(message.id),
          child: Container(
            width: 24,
            height: 40,
            decoration: BoxDecoration(
              color: message.isVisible ? _userTextColor : _userBackgroundColor,
              border: Border.all(color: _userTextColor, width: 2),
            ),
            child: Stack(
              children: [
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeInOut,
                  left: 2,
                  top: message.isVisible ? 2 : 18,
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: message.isVisible ? _userBackgroundColor : _userTextColor,
                      border: Border.all(color: _userTextColor, width: 1),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 2),
        // HIDE label below toggle
        Text(
          'HIDE',
          style: TextStyle(
            fontSize: 8,
            fontWeight: FontWeight.w700,
            color: _userTextColor,
          ),
        ),
      ],
    );
  }

  Widget _buildMessageInput() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _userBackgroundColor,
        border: Border(
          top: BorderSide(color: _userTextColor, width: 2),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _messageController,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) {
                // Unfocus to dismiss keyboard on iOS
                FocusScope.of(context).unfocus();
                _sendMessage();
              },
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Colors.black,
              ),
              decoration: InputDecoration(
                hintText: 'OPEN SPEECH OPENS DOORS...',
                hintStyle: TextStyle(
                  color: Colors.black.withOpacity(0.5),
                ),
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(
                  borderSide: BorderSide(color: _userTextColor, width: 2),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: _userTextColor, width: 2),
                ),
                enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: _userTextColor, width: 2),
                ),
              ),
              maxLines: null,
            ),
          ),
          const SizedBox(width: 12),
          ElevatedButton(
            onPressed: () {
              // Unfocus to dismiss keyboard on iOS
              FocusScope.of(context).unfocus();
              _sendMessage();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: _userTextColor,
              foregroundColor: _userBackgroundColor,
              shape: const CircleBorder(),
              padding: const EdgeInsets.all(16),
            ),
            child: const Icon(Icons.send),
          ),
        ],
      ),
    );
  }

  Future<void> _sendMessage() async {
    print('=== UI _sendMessage() called ===');
    
    // Check if user was deleted by admin (NO NAME SET state)
    final isValidUser = await AuthWrapper.checkForDeletedAccount(context);
    if (!isValidUser) {
      print('User account was deleted by admin, signed out automatically');
      return; // User will be signed out automatically
    }
    
    final content = _messageController.text.trim();
    print('Message content: "$content"');
    
    if (content.isEmpty) {
      print('Message is empty, returning');
      return;
    }

    print('Clearing message controller and calling chatService.sendMessage()');
    _messageController.clear();
    
    try {
      final result = await _chatService.sendMessage(content);
      print('sendMessage result: $result');
    } catch (e) {
      print('Error in _sendMessage: $e');
    }
  }


  Widget _buildPendingModerationIndicator(ChatMessage message) {
    if (message.moderationDeadline == null) {
      return const SizedBox.shrink();
    }
    
    return _ModerationTimerWidget(
      message: message,
      userTextColor: _userTextColor,
      userBackgroundColor: _userBackgroundColor,
      delayTimeSeconds: _delayTime,
    );
  }

  String _formatTimestamp(DateTime timestamp) {
    final now = DateTime.now();
    final diff = now.difference(timestamp);
    
    if (diff.inMinutes < 1) {
      return 'JUST NOW';
    } else if (diff.inHours < 1) {
      return '${diff.inMinutes}m AGO';
    } else if (diff.inDays < 1) {
      return '${diff.inHours}h AGO';
    } else {
      return '${diff.inDays}d AGO';
    }
  }

  void _showSettings() async {
    // Check user types
    final isVolunteer = await _checkInService.isVolunteer();
    final isAdmin = await _checkInService.isAdmin();
    final showGreetingNameSection = isVolunteer || !isAdmin; // Show for volunteers and explorers (non-admin-only users)
    
    // Get current greeting name if applicable
    String? currentGreetingName;
    if (showGreetingNameSection) {
      try {
        final user = _auth.currentUser;
        if (user != null) {
          final userDoc = await FirebaseFirestore.instance
              .collection('users')
              .doc(user.uid)
              .get();
          if (userDoc.exists) {
            final userData = userDoc.data() as Map<String, dynamic>;
            currentGreetingName = userData['greetingName'] as String?;
          }
        }
      } catch (e) {
        print('Error loading greeting name: $e');
      }
    }

    // Get current user role
    final currentRole = await _checkInService.getCurrentUserRole();

    showDialog(
      context: context,
      builder: (context) => _ChatSettingsDialog(
        userBackgroundColor: _userBackgroundColor,
        userTextColor: _userTextColor,
        showGreetingNameSection: showGreetingNameSection,
        currentGreetingName: currentGreetingName,
        isAdmin: isAdmin,
        currentDelayTime: _delayTime,
        currentRole: currentRole,
        onSignOut: () {
          Navigator.pop(context);
          _signOut();
        },
        onUpdateGreetingName: (newName) async {
          await _updateGreetingName(newName);
        },
        onUpdateDelayTime: (newDelayTime) async {
          setState(() {
            _delayTime = newDelayTime;
          });
          await _chatService.updateAdminSettings({'delayTime': newDelayTime});
        },
        onUpdateRole: (newRole) async {
          await _updateUserRole(newRole);
        },
        onDeleteAccount: () {
          Navigator.pop(context);
          _showDeleteAccountConfirmation();
        },
        onRefresh: () {
          _initializeScreen();
        },
      ),
    );
  }

  Future<void> _showDeleteAccountConfirmation() async {
    // Get current greeting name
    String? currentGreetingName;
    try {
      final user = _auth.currentUser;
      if (user != null) {
        final userDoc = await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .get();
        if (userDoc.exists) {
          final userData = userDoc.data() as Map<String, dynamic>;
          currentGreetingName = userData['greetingName'] as String?;
        }
      }
    } catch (e) {
      print('Error loading greeting name: $e');
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => _DeleteAccountConfirmationDialog(
        userBackgroundColor: _userBackgroundColor,
        userTextColor: _userTextColor,
        greetingName: currentGreetingName ?? '',
        onDeleteConfirmed: () {
          Navigator.pop(context);
          _deleteAccountAndExit();
        },
      ),
    );
  }

  Future<void> _deleteAccountAndExit() async {
    try {
      print('Starting account deletion process...');
      
      // Show loading indicator
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Deleting account...'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 5),
          ),
        );
      }

      // Clear all app storage
      await _clearAllAppStorage();
      
      // Delete user document from Firestore
      final user = _auth.currentUser;
      if (user != null) {
        await FirebaseFirestore.instance.collection('users').doc(user.uid).delete();
        print('User document deleted from Firestore');
      }
      
      // Delete the Firebase Auth account
      if (user != null) {
        await user.delete();
        print('Firebase Auth account deleted');
      }
      
      // Sign out to ensure clean state
      await _auth.signOut();
      
      print('Account deletion completed successfully');
      
      // Show success message and navigate to auth screen
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Account deleted successfully'),
            backgroundColor: Colors.green,
            duration: Duration(seconds: 2),
          ),
        );
        
        // Navigate to auth screen
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (context) => const AuthScreen()),
          (route) => false,
        );
      }
    } catch (e) {
      print('Error deleting account: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error deleting account: ${e.toString()}'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 5),
          ),
        );
      }
    }
  }

  Future<void> _clearAllAppStorage() async {
    try {
      print('Starting comprehensive app storage clearing...');
      
      // 1. Clear SharedPreferences
      await _clearSharedPreferences();
      
      // 2. Clear app cache directory
      await _clearCacheDirectory();
      
      // 3. Clear app documents directory
      await _clearDocumentsDirectory();
      
      // 4. Clear Firestore offline cache
      await _clearFirestoreCache();
      
      print('All app storage cleared successfully');
    } catch (e) {
      print('Error clearing app storage: $e');
      // Don't throw - we want account deletion to continue even if storage clearing fails
    }
  }

  Future<void> _clearSharedPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
      print('SharedPreferences cleared');
    } catch (e) {
      print('Error clearing SharedPreferences: $e');
    }
  }

  Future<void> _clearCacheDirectory() async {
    try {
      final cacheDir = await getTemporaryDirectory();
      if (cacheDir.existsSync()) {
        await cacheDir.delete(recursive: true);
        print('Cache directory cleared: ${cacheDir.path}');
      }
    } catch (e) {
      print('Error clearing cache directory: $e');
    }
  }

  Future<void> _clearDocumentsDirectory() async {
    try {
      final appDir = await getApplicationSupportDirectory();
      if (appDir.existsSync()) {
        await appDir.delete(recursive: true);
        print('Documents directory cleared: ${appDir.path}');
      }
    } catch (e) {
      print('Error clearing documents directory: $e');
    }
  }

  Future<void> _clearFirestoreCache() async {
    try {
      await FirebaseFirestore.instance.clearPersistence();
      print('Firestore cache cleared');
    } catch (e) {
      print('Error clearing Firestore cache: $e');
    }
  }

  Future<void> _updateGreetingName(String newName) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return;

      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .update({'greetingName': newName});

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('GREETING NAME UPDATED TO: ${newName.toUpperCase()}'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      print('Error updating greeting name: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('ERROR UPDATING GREETING NAME'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<void> _updateUserRole(String newRole) async {
    try {
      final success = await _checkInService.updateUserRole(newRole);
      if (success && mounted) {
        // Show success message
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('ROLE UPDATED TO: ${newRole.toUpperCase()}'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 2),
          ),
        );
        
        // Refresh the UI to reflect role change
        // This will reload user data and update the UI sections
        await _initializeScreen();
        
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('ERROR UPDATING ROLE'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      print('Error updating user role: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('ERROR UPDATING ROLE'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<void> _signOut() async {
    try {
      print('Starting sign out process...');
      
      // Show loading indicator
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Signing out...'),
            backgroundColor: Colors.blue,
            duration: Duration(seconds: 1),
          ),
        );
      }
      
      // Sign out from Firebase Auth (works even for deleted users)
      try {
        await _auth.signOut();
        print('Firebase Auth sign out completed');
      } catch (authError) {
        print('Firebase Auth sign out error (continuing): $authError');
        // Continue with sign-out process even if Firebase Auth fails
      }
      
      // Sign out from Google Sign-In (works locally)
      try {
        await _googleSignIn.signOut();
        print('Google Sign-In sign out completed');
      } catch (googleError) {
        print('Google Sign-In sign out error (continuing): $googleError');
        // Continue with sign-out process even if Google sign-out fails
      }
      
      // Clear local app storage for deleted users
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.clear();
        print('SharedPreferences cleared during sign-out');
      } catch (prefsError) {
        print('SharedPreferences clear error (continuing): $prefsError');
        // Continue even if prefs clearing fails
      }
      
      print('Signed out successfully - forcing navigation to AuthScreen');
      
      // Force navigation back to AuthScreen by popping all routes and pushing AuthScreen
      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(
            builder: (context) => const AuthScreen(),
          ),
          (route) => false, // Remove all previous routes
        );
      }
      
    } catch (e) {
      print('Sign out error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('SIGN OUT ERROR: ${e.toString()}'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    }
  }

  void _showSOSModal() {
    showDialog(
      context: context,
      builder: (context) => _SOSModal(
        userBackgroundColor: _userBackgroundColor,
        userTextColor: _userTextColor,
        sosEnabled: _sosEnabled,
        onToggleSOS: (enabled) async {
          final success = await _chatService.toggleSOS(enabled);
          if (success && mounted) {
            setState(() {
              _sosEnabled = enabled;
            });
            // Reload permissions (but not admin settings to avoid race condition)
            await _loadUserPermissions();
          }
        },
      ),
    );
  }

  @override
  void dispose() {
    _messageController.dispose();
    _sosCheckTimer?.cancel();
    super.dispose();
  }
}

class _ModerationTimerWidget extends StatefulWidget {
  final ChatMessage message;
  final Color userTextColor;
  final Color userBackgroundColor;
  final int delayTimeSeconds;

  const _ModerationTimerWidget({
    required this.message,
    required this.userTextColor,
    required this.userBackgroundColor,
    required this.delayTimeSeconds,
  });

  @override
  State<_ModerationTimerWidget> createState() => _ModerationTimerWidgetState();
}

class _ModerationTimerWidgetState extends State<_ModerationTimerWidget> {
  Timer? _timer;
  late DateTime _startTime; // Track when the timer widget was created

  @override
  void initState() {
    super.initState();
    _startTime = DateTime.now(); // Record the start time
    _startTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 100), (timer) {
      if (mounted) {
        setState(() {
          // Trigger rebuild for timer updates
        });
      } else {
        timer.cancel();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    try {
      final now = DateTime.now();
      final deadline = widget.message.moderationDeadline!;
      final timeLeft = deadline.difference(now);
      final totalDelay = deadline.difference(widget.message.timestamp);
      final elapsed = now.difference(widget.message.timestamp);
      
      // If timer has expired, don't show the timer
      if (timeLeft.isNegative || timeLeft == Duration.zero) {
        return const SizedBox.shrink();
      }
      
      // Handle edge cases more gracefully
      if (totalDelay.inMilliseconds <= 0) {
        return const SizedBox.shrink();
      }
      
      // Calculate progress using elapsed time since timer widget was created
      final delaySeconds = widget.delayTimeSeconds;
      final timeSinceWidgetStart = now.difference(_startTime);
      
      // Progress should fill up as time progresses (0% to 100% over delaySeconds)
      final progress = timeSinceWidgetStart.inMilliseconds / (delaySeconds * 1000);
      final clampedProgress = progress.clamp(0.0, 1.0);
      
      // Show elapsed time like a stopwatch - calculate from totalDelay - timeLeft
      final maxSeconds = totalDelay.inSeconds > 0 ? totalDelay.inSeconds : 2;
      final elapsedSeconds = (totalDelay.inSeconds - timeLeft.inSeconds).clamp(0, maxSeconds);
      
      return Container(
        margin: const EdgeInsets.only(top: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Circular progress timer - make it bigger and more visible
            SizedBox(
              width: 24, // Increased from 20
              height: 24, // Increased from 20
              child: CustomPaint(
                size: Size(24, 24),
                painter: RadialProgressPainter(
                  progress: clampedProgress,
                  backgroundColor: widget.userBackgroundColor,
                  progressColor: widget.userTextColor,
                  borderColor: widget.userTextColor,
                ),
              ),
            ),
            const SizedBox(width: 8), // More spacing
            // Timer text - show elapsed time like a stopwatch
            Text(
              '${timeSinceWidgetStart.inSeconds}s',
              style: TextStyle(
                fontSize: 12, // Larger text
                fontWeight: FontWeight.w900, // Bolder text
                color: widget.userTextColor,
              ),
            ),
          ],
        ),
      );
    } catch (e) {
      print('Error in timer widget: $e');
      return const SizedBox.shrink();
    }
  }
}

class RadialProgressPainter extends CustomPainter {
  final double progress;
  final Color backgroundColor;
  final Color progressColor;
  final Color borderColor;

  RadialProgressPainter({
    required this.progress,
    required this.backgroundColor,
    required this.progressColor,
    required this.borderColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    // Draw background circle
    final backgroundPaint = Paint()
      ..color = backgroundColor
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, radius, backgroundPaint);

    // Draw progress pie slice
    if (progress > 0) {
      final progressPaint = Paint()
        ..color = progressColor
        ..style = PaintingStyle.fill;

      // Calculate sweep angle (progress from 0% to 100% = 0 to 2π radians)
      final sweepAngle = progress * 2 * math.pi;
      
      // Start from top (12 o'clock position) = -π/2 radians
      const startAngle = -math.pi / 2;

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle,
        sweepAngle,
        true, // useCenter = true for pie slice
        progressPaint,
      );
    }

    // Draw border circle
    final borderPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawCircle(center, radius, borderPaint);
  }

  @override
  bool shouldRepaint(RadialProgressPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}

class _ChatSettingsDialog extends StatefulWidget {
  final Color userBackgroundColor;
  final Color userTextColor;
  final bool showGreetingNameSection;
  final String? currentGreetingName;
  final bool isAdmin;
  final int currentDelayTime;
  final VoidCallback onSignOut;
  final Function(String) onUpdateGreetingName;
  final Function(int) onUpdateDelayTime;
  final VoidCallback onDeleteAccount;
  final Function(String) onUpdateRole;
  final String currentRole;
  final VoidCallback onRefresh;

  const _ChatSettingsDialog({
    required this.userBackgroundColor,
    required this.userTextColor,
    required this.showGreetingNameSection,
    this.currentGreetingName,
    required this.isAdmin,
    required this.currentDelayTime,
    required this.onSignOut,
    required this.onUpdateGreetingName,
    required this.onUpdateDelayTime,
    required this.onDeleteAccount,
    required this.onUpdateRole,
    required this.currentRole,
    required this.onRefresh,
  });

  @override
  State<_ChatSettingsDialog> createState() => _ChatSettingsDialogState();
}

class _ChatSettingsDialogState extends State<_ChatSettingsDialog> {
  bool _isEditingGreetingName = false;
  late TextEditingController _greetingNameController;
  late String? _currentDisplayedName;
  late int _currentDelayTime;
  bool _isEditingRole = false;
  late TextEditingController _roleController;
  late String _currentDisplayedRole;

  @override
  void initState() {
    super.initState();
    _currentDisplayedName = widget.currentGreetingName;
    _greetingNameController = TextEditingController(
      text: _currentDisplayedName ?? '',
    );
    _currentDelayTime = widget.currentDelayTime;
    _currentDisplayedRole = widget.currentRole;
    _roleController = TextEditingController();
  }

  @override
  void dispose() {
    _greetingNameController.dispose();
    _roleController.dispose();
    super.dispose();
  }

  void _handleRoleChange(String newRole) {
    if (newRole == 'volunteer' || newRole == 'explorer') {
      if (newRole != _currentDisplayedRole) {
        // Role is different, update it
        widget.onUpdateRole(newRole);
        setState(() {
          _currentDisplayedRole = newRole;
          _isEditingRole = false;
        });
      } else {
        // Same role, just close the editor
        setState(() {
          _isEditingRole = false;
        });
      }
    } else {
      // Invalid role, just close the editor without changes
      setState(() {
        _isEditingRole = false;
      });
    }
    _roleController.clear();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: widget.userBackgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Salutation section - bigger text, left justified
              Container(
                width: double.infinity,
                child: Text(
                  'DO YOU WANT TO...',
                  textAlign: TextAlign.left,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: widget.userTextColor,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
              const SizedBox(height: 30),
              
              // Greeting name section (only for volunteers and explorers)
              if (widget.showGreetingNameSection) ...[
                Text(
                  'CHANGE YOUR GREETING NAME?',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: widget.userTextColor,
                    letterSpacing: 0.3,
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.zero,
                    border: Border.all(color: widget.userTextColor, width: 2),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: _isEditingGreetingName
                                ? TextField(
                                    controller: _greetingNameController,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.black,
                                    ),
                                    decoration: InputDecoration(
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.zero,
                                        borderSide: BorderSide(color: widget.userTextColor, width: 2),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.zero,
                                        borderSide: BorderSide(color: widget.userTextColor, width: 2),
                                      ),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    ),
                                    onSubmitted: (value) {
                                      if (value.trim().isNotEmpty) {
                                        widget.onUpdateGreetingName(value.trim());
                                        setState(() {
                                          _currentDisplayedName = value.trim();
                                          _isEditingGreetingName = false;
                                        });
                                      }
                                    },
                                  )
                                : ElevatedButton(
                                    onPressed: () {
                                      setState(() {
                                        _isEditingGreetingName = true;
                                      });
                                    },
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.grey,
                                      foregroundColor: Colors.black,
                                      shape: const RoundedRectangleBorder(
                                        borderRadius: BorderRadius.zero,
                                      ),
                                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                                    ),
                                    child: Text(
                                      _currentDisplayedName?.toUpperCase() ?? 'NO NAME SET',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 16,
                                      ),
                                    ),
                                  ),
                          ),
                          if (!_isEditingGreetingName) ...[
                            const SizedBox(width: 8),
                            GestureDetector(
                              onTap: () {
                                setState(() {
                                  _isEditingGreetingName = true;
                                });
                              },
                              child: Icon(
                                Icons.edit,
                                color: Colors.grey[600],
                                size: 24,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (_isEditingGreetingName) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton(
                                onPressed: () {
                                  if (_greetingNameController.text.trim().isNotEmpty) {
                                    widget.onUpdateGreetingName(_greetingNameController.text.trim());
                                    setState(() {
                                      _currentDisplayedName = _greetingNameController.text.trim();
                                      _isEditingGreetingName = false;
                                    });
                                  }
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.green,
                                  foregroundColor: Colors.white,
                                  shape: const RoundedRectangleBorder(
                                    borderRadius: BorderRadius.zero,
                                  ),
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                ),
                                child: const Text(
                                  'SAVE',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 16,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ElevatedButton(
                                onPressed: () {
                                  _greetingNameController.text = _currentDisplayedName ?? '';
                                  setState(() {
                                    _isEditingGreetingName = false;
                                  });
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.grey[300],
                                  foregroundColor: Colors.black,
                                  shape: const RoundedRectangleBorder(
                                    borderRadius: BorderRadius.zero,
                                  ),
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                ),
                                child: const Text(
                                  'CANCEL',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 16,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 30),
              ],

              // Role change section (only for volunteers and explorers, not admins)
              if (widget.showGreetingNameSection && !widget.isAdmin) ...[
                Text(
                  'CHANGE YOUR ROLE?',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: widget.userTextColor,
                    letterSpacing: 0.3,
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.zero,
                    border: Border.all(color: widget.userTextColor, width: 2),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: _isEditingRole
                                ? TextField(
                                    controller: _roleController,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.black,
                                    ),
                                    decoration: InputDecoration(
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.zero,
                                        borderSide: BorderSide(color: widget.userTextColor, width: 2),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.zero,
                                        borderSide: BorderSide(color: widget.userTextColor, width: 2),
                                      ),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    ),
                                    onSubmitted: (value) {
                                      _handleRoleChange(value.trim().toLowerCase());
                                    },
                                  )
                                : ElevatedButton(
                                    onPressed: () {
                                      setState(() {
                                        _isEditingRole = true;
                                        _roleController.clear();
                                      });
                                    },
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.grey,
                                      foregroundColor: Colors.black,
                                      shape: const RoundedRectangleBorder(
                                        borderRadius: BorderRadius.zero,
                                      ),
                                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                                    ),
                                    child: Text(
                                      'CHANGE FROM ${_currentDisplayedRole.toUpperCase()}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 16,
                                      ),
                                    ),
                                  ),
                          ),
                          if (!_isEditingRole) ...[
                            const SizedBox(width: 8),
                            GestureDetector(
                              onTap: () {
                                setState(() {
                                  _isEditingRole = true;
                                  _roleController.clear();
                                });
                              },
                              child: Icon(
                                Icons.edit,
                                color: Colors.grey[600],
                                size: 24,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (_isEditingRole) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton(
                                onPressed: () {
                                  _handleRoleChange(_roleController.text.trim().toLowerCase());
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.green,
                                  foregroundColor: Colors.white,
                                  shape: const RoundedRectangleBorder(
                                    borderRadius: BorderRadius.zero,
                                  ),
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                ),
                                child: const Text(
                                  'SAVE',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 16,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ElevatedButton(
                                onPressed: () {
                                  setState(() {
                                    _isEditingRole = false;
                                    _roleController.clear();
                                  });
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.grey[300],
                                  foregroundColor: Colors.black,
                                  shape: const RoundedRectangleBorder(
                                    borderRadius: BorderRadius.zero,
                                  ),
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                ),
                                child: const Text(
                                  'CANCEL',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 16,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 30),
              ],

              // Admin delay time section (only for admins)
              if (widget.isAdmin) ...[
                Text(
                  'CHANGE THE DELAY TIME FOR CHAT PRE-MODERATION?',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: widget.userTextColor,
                    letterSpacing: 0.3,
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.zero,
                    border: Border.all(color: widget.userTextColor, width: 2),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // Minus button
                          GestureDetector(
                            onTap: () {
                              if (_currentDelayTime > 0) {
                                setState(() {
                                  _currentDelayTime--;
                                });
                                widget.onUpdateDelayTime(_currentDelayTime);
                              }
                            },
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: _currentDelayTime > 0 ? widget.userTextColor : widget.userTextColor.withOpacity(0.3),
                                borderRadius: BorderRadius.zero,
                              ),
                              child: Icon(
                                Icons.remove,
                                color: _currentDelayTime > 0 ? widget.userBackgroundColor : widget.userTextColor.withOpacity(0.5),
                                size: 24,
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          // Number display
                          Container(
                            width: 60,
                            height: 40,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              border: Border.all(color: widget.userTextColor, width: 2),
                              borderRadius: BorderRadius.zero,
                            ),
                            child: Center(
                              child: Text(
                                '$_currentDelayTime',
                                style: TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.black,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          // Plus button
                          GestureDetector(
                            onTap: () {
                              if (_currentDelayTime < 10) {
                                setState(() {
                                  _currentDelayTime++;
                                });
                                widget.onUpdateDelayTime(_currentDelayTime);
                              }
                            },
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: _currentDelayTime < 10 ? widget.userTextColor : widget.userTextColor.withOpacity(0.3),
                                borderRadius: BorderRadius.zero,
                              ),
                              child: Icon(
                                Icons.add,
                                color: _currentDelayTime < 10 ? widget.userBackgroundColor : widget.userTextColor.withOpacity(0.5),
                                size: 24,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'SECONDS',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: widget.userTextColor.withOpacity(0.7),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 30),
              ],
              
              // Sign out section
              Text(
                'SIGN OUT OF YOUR ACCOUNT?',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: widget.userTextColor,
                  letterSpacing: 0.3,
                ),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.zero,
                  border: Border.all(color: widget.userTextColor, width: 2),
                ),
                child: Column(
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: widget.onSignOut,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.grey,
                          foregroundColor: Colors.black,
                          shape: const RoundedRectangleBorder(
                            borderRadius: BorderRadius.zero,
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: const Text(
                          'SIGN OUT',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.zero,
                  border: Border.all(color: widget.userTextColor, width: 2),
                ),
                child: Column(
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: widget.onDeleteAccount,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.grey,
                          foregroundColor: Colors.black,
                          shape: const RoundedRectangleBorder(
                            borderRadius: BorderRadius.zero,
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: const Text(
                          'DELETE FOREVER',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.pop(context);
            widget.onRefresh();
          },
          style: TextButton.styleFrom(
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.zero,
            ),
          ),
          child: Text(
            'EXIT SETTINGS',
            style: TextStyle(
              color: widget.userTextColor,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

class _SOSModal extends StatelessWidget {
  final Color userBackgroundColor;
  final Color userTextColor;
  final bool sosEnabled;
  final Function(bool) onToggleSOS;

  const _SOSModal({
    required this.userBackgroundColor,
    required this.userTextColor,
    required this.sosEnabled,
    required this.onToggleSOS,
  });

  @override
  Widget build(BuildContext context) {
    final instructionText = sosEnabled
        ? 'ARE YOU SURE YOU WANT TO SHOW ALL CHAT MESSAGES SET TO MESSAGE-LEVEL SHOW ON AGAIN?'
        : 'ARE YOU SURE YOU WANT TO HIDE ALL CHAT MESSAGES?';

    return AlertDialog(
      backgroundColor: userBackgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.5,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Instruction text
            Text(
              instructionText,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: userTextColor,
                letterSpacing: 0.3,
              ),
            ),
            const SizedBox(height: 30),
            
            // White card with buttons
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.zero,
                border: Border.all(color: userTextColor, width: 2),
              ),
              child: Column(
                children: [
                  // YES button
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.pop(context);
                        onToggleSOS(!sosEnabled);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.grey,
                        foregroundColor: Colors.black,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.zero,
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: const Text(
                        'YES',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  
                  // NO, CANCEL button
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(context),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.grey,
                        foregroundColor: Colors.black,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.zero,
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: const Text(
                        'NO, CANCEL',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DeleteAccountConfirmationDialog extends StatefulWidget {
  final Color userBackgroundColor;
  final Color userTextColor;
  final String greetingName;
  final VoidCallback onDeleteConfirmed;

  const _DeleteAccountConfirmationDialog({
    required this.userBackgroundColor,
    required this.userTextColor,
    required this.greetingName,
    required this.onDeleteConfirmed,
  });

  @override
  State<_DeleteAccountConfirmationDialog> createState() => _DeleteAccountConfirmationDialogState();
}

class _DeleteAccountConfirmationDialogState extends State<_DeleteAccountConfirmationDialog> {
  final TextEditingController _confirmationController = TextEditingController();
  bool _canDelete = false;

  @override
  void dispose() {
    _confirmationController.dispose();
    super.dispose();
  }

  void _onConfirmationChanged(String value) {
    setState(() {
      _canDelete = value.trim().toLowerCase() == widget.greetingName.toLowerCase();
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: widget.userBackgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
      ),
      title: Text(
        'CONFIRM ACCOUNT DELETION',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w900,
          color: widget.userTextColor,
          letterSpacing: 0.5,
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'TO CONFIRM DELETION, PLEASE TYPE YOUR CURRENT GREETING NAME EXACTLY AS IT APPEARS:',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: widget.userTextColor,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _confirmationController,
            onChanged: _onConfirmationChanged,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Colors.black,
            ),
            decoration: InputDecoration(
              hintText: 'TYPE YOUR GREETING NAME HERE...',
              hintStyle: const TextStyle(
                color: Colors.black54,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderSide: BorderSide(color: widget.userTextColor, width: 2),
                borderRadius: BorderRadius.zero,
              ),
              enabledBorder: OutlineInputBorder(
                borderSide: BorderSide(color: widget.userTextColor, width: 2),
                borderRadius: BorderRadius.zero,
              ),
              focusedBorder: OutlineInputBorder(
                borderSide: BorderSide(color: widget.userTextColor, width: 2),
                borderRadius: BorderRadius.zero,
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          style: TextButton.styleFrom(
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.zero,
            ),
          ),
          child: Text(
            'CANCEL',
            style: TextStyle(
              color: widget.userTextColor,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        ElevatedButton(
          onPressed: _canDelete ? widget.onDeleteConfirmed : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: _canDelete ? Colors.red : Colors.grey,
            foregroundColor: Colors.white,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.zero,
            ),
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
          ),
          child: const Text(
            'DELETE FOREVER',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 16,
            ),
          ),
        ),
      ],
    );
  }
}
