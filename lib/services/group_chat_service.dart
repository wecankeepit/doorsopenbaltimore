import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../models/chat_message.dart';
import 'checkin_service.dart';
import 'badge_service.dart';
import 'badge_manager.dart';

class GroupChatService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final CheckInService _checkInService = CheckInService();
  final BadgeService _badgeService = BadgeService();
  final BadgeManager _badgeManager = BadgeManager();
  
  // Admin settings caching and retry logic
  Map<String, dynamic>? _cachedAdminSettings;
  DateTime? _lastAdminSettingsFetch;
  int _adminSettingsRetryCount = 0;
  DateTime? _lastAdminSettingsError;
  static const Duration _adminSettingsCacheDuration = Duration(minutes: 5);
  static const int _maxAdminSettingsRetries = 3;
  static const Duration _adminSettingsRetryDelay = Duration(seconds: 30);

  /// Get messages stream for regular users (only visible and not pending moderation, hidden if SOS enabled)
  Stream<List<ChatMessage>> getMessagesStream() {
    return _firestore
        .collection('groupChat')
        .where('isVisible', isEqualTo: true)
        .where('isPendingModeration', isEqualTo: false)
        .orderBy('timestamp', descending: true)
        .limit(100)
        .snapshots()
        .asyncMap((snapshot) async {
          // Check if SOS is enabled
          final adminSettings = await getAdminSettings();
          final sosEnabled = adminSettings['sosEnabled'] ?? false;
          
          if (sosEnabled) {
            // If SOS is enabled, return empty list (hide all messages)
            return <ChatMessage>[];
          }
          
          // Otherwise return normal filtered messages
          return snapshot.docs
              .map((doc) => ChatMessage.fromFirestore(doc))
              .toList();
        });
  }

  /// Get messages stream for admin users (all messages including hidden)
  Stream<List<ChatMessage>> getAdminMessagesStream() {
    return _firestore
        .collection('groupChat')
        .orderBy('timestamp', descending: true)
        .limit(100)
        .snapshots()
        .map((snapshot) => snapshot.docs
            .map((doc) => ChatMessage.fromFirestore(doc))
            .toList());
  }

  /// Send a message to the group chat
  Future<String?> sendMessage(String content) async {
    try {
      final user = _auth.currentUser;
      if (user == null) {
        return null;
      }

      // Force token refresh to ensure we have the latest role information
      try {
        await user.getIdToken(true);
      } catch (tokenError) {
        print('GroupChat: Token refresh failed: $tokenError');
        return null;
      }

      // Get user data
      final userDoc = await _firestore.collection('users').doc(user.uid).get();
      if (!userDoc.exists) {
        return null;
      }

      final userData = userDoc.data()!;
      print('GroupChat: User UID: ${user.uid}');
      final isVolunteerUser = await _checkInService.isVolunteer();
      final isAdminUser = await _checkInService.isAdmin();

      // Initialize BadgeManager first to ensure we have accurate badge counts and location data
      print('GroupChat: Ensuring BadgeManager is initialized...');
      if (!_badgeManager.isInitialized) {
        print('GroupChat: BadgeManager not initialized, initializing now...');
        await _badgeManager.initialize();
      }
      
      // Force refresh of location data to ensure we have the latest check-in information
      print('GroupChat: Refreshing BadgeManager location data to ensure latest check-ins...');
      await _badgeManager.refreshLocationData();

      // Get badge counts from BadgeManager to match navbar exactly
      // This ensures the group chat mini-icon matches the OPENED navbar count
      int totalCheckIns = 0;
      int starRatingCount = 0;
      
      try {
        // Get the actual badge counts that match the navbar
        totalCheckIns = _badgeManager.checkInBadgeCount;
        starRatingCount = _badgeManager.starRatingBadgeCount;
        
        print('GroupChat: Got badge counts from BadgeManager - totalCheckIns: $totalCheckIns, starRatingCount: $starRatingCount');
      } catch (e) {
        print('GroupChat: Error getting badge counts from BadgeManager: $e');
        print('GroupChat: Falling back to direct badge service calls...');
        
        // Fallback: Get counts directly from BadgeService
        try {
          if (isVolunteerUser || isAdminUser) {
            totalCheckIns = await _badgeService.getVolunteerCheckInCount();
          } else {
            totalCheckIns = await _badgeService.getExplorerCheckInCount();
          }
          starRatingCount = await _badgeService.getStarRatingCount();
          print('GroupChat: Fallback badge counts - totalCheckIns: $totalCheckIns, starRatingCount: $starRatingCount');
        } catch (fallbackError) {
          print('GroupChat: Fallback badge count failed: $fallbackError');
          // Keep defaults of 0
        }
      }

      // Get admin settings for delay time
      print('Getting admin settings...');
      final adminSettings = await getAdminSettings();
      final delayTime = adminSettings['delayTime'] ?? 2;
      print('Admin settings: $adminSettings');
      print('Delay time: ${delayTime}s');

      // Get location data from BadgeManager (single source of truth)
      print('GroupChat: Getting location data from BadgeManager...');
      
      // Use the async method with fallback logic for better reliability
      final fromSiteName = await _badgeManager.getGroupChatLocationAsync();
      final fromSiteId = _badgeManager.getGroupChatSiteId();
      print('GroupChat: Location from BadgeManager - Site ID: $fromSiteId, Site Name: $fromSiteName');

      // Create message with server timestamp for consistency
      final messageData = {
        'userId': user.uid,
        'content': content,
        'timestamp': FieldValue.serverTimestamp(), // Let server set the timestamp
        'userRandomColor': userData['randomColor'] ?? '#FFFF00',
        'greetingName': userData['greetingName'] ?? 'Anonymous',
        'lastCheckInSiteId': fromSiteId,
        'lastCheckInSiteName': fromSiteName,
        'totalCheckIns': totalCheckIns,
        'starRatingCount': starRatingCount,
        'isVolunteer': isVolunteerUser,
        'isAdmin': isAdminUser,
        'isVisible': true, // Toggle shows SHOW position by default
        'isPendingModeration': delayTime > 0,
        'moderationDeadline': null, // Will be set after we get the server timestamp
        'moderatedAt': null,
        'moderatedBy': null,
      };
      
      print('GroupChat: Final message data - totalCheckIns: ${messageData['totalCheckIns']}, starRatingCount: ${messageData['starRatingCount']}');
      print('GroupChat: This should match your OPENED navbar count!');
      
      // Validate message data before sending
      print('GroupChat: Validating message data...');
      print('GroupChat: userId type: ${messageData['userId'].runtimeType}');
      print('GroupChat: content type: ${messageData['content'].runtimeType}');
      print('GroupChat: isVisible type: ${messageData['isVisible'].runtimeType}');
      print('GroupChat: isPendingModeration type: ${messageData['isPendingModeration'].runtimeType}');

      print('Creating message with data: $messageData');
      print('GroupChat: About to create message in groupChat collection');
      print('GroupChat: User UID in message: ${messageData['userId']}');
      print('GroupChat: Auth UID: ${user.uid}');
      print('GroupChat: UIDs match: ${messageData['userId'] == user.uid}');
      print('GroupChat: User authenticated: ${user != null}');
      print('GroupChat: User email: ${user.email}');
      print('GroupChat: User email verified: ${user.emailVerified}');
      print('GroupChat: User display name: ${user.displayName}');
      print('GroupChat: User phone number: ${user.phoneNumber}');
      
      // Check if user document exists in users collection
      try {
        final userDoc = await _firestore.collection('users').doc(user.uid).get();
        print('GroupChat: User document exists: ${userDoc.exists}');
        if (userDoc.exists) {
          final userData = userDoc.data();
          print('GroupChat: User document data keys: ${userData?.keys.toList()}');
          print('GroupChat: User document roles: ${userData?['roles']}');
          print('GroupChat: User document noAppUser: ${userData?['noAppUser']}');
        } else {
          print('GroupChat: WARNING - User document does not exist in users collection!');
        }
      } catch (e) {
        print('GroupChat: Error checking user document: $e');
      }
      
      print('GroupChat: Attempting to add message to Firestore...');
      final docRef = await _firestore.collection('groupChat').add(messageData);
      print('GroupChat: Message created successfully with ID: ${docRef.id}');
      
      // If there's a delay time, set the moderation deadline based on server timestamp
      if (delayTime > 0) {
        // Get the message back to get the server timestamp
        final messageDoc = await docRef.get();
        if (messageDoc.exists) {
          final data = messageDoc.data() as Map<String, dynamic>;
          final serverTimestamp = (data['timestamp'] as Timestamp).toDate();
          final deadline = serverTimestamp.add(Duration(seconds: delayTime));
          
          print('Setting deadline based on server timestamp:');
          print('  Server timestamp: $serverTimestamp');
          print('  Deadline: $deadline');
          print('  Delay: ${delayTime}s');
          
          // Update the message with the correct deadline
          await docRef.update({
            'moderationDeadline': Timestamp.fromDate(deadline),
          });
          
          print('About to schedule visibility for ${docRef.id} with delay ${delayTime}s');
          _scheduleMessageVisibility(docRef.id, delayTime);
        }
      } else {
        print('No delay configured, message visible immediately');
      }
      
      return docRef.id;
    } catch (e, stackTrace) {
      print('Error sending message: $e');
      print('Stack trace: $stackTrace');
      return null;
    }
  }

  /// Complete the moderation period - make message visible to everyone
  void _scheduleMessageVisibility(String messageId, int delaySeconds) {
    print('Scheduling message visibility for $messageId in ${delaySeconds}s');
    
    // Use a more reliable timer with immediate fallback
    Timer(Duration(seconds: delaySeconds), () async {
      try {
        print('Auto-completion timer fired for message $messageId');
        await _completeModerationPeriod(messageId);
      } catch (e) {
        print('Error in timer callback: $e');
        // Fallback: try again after a short delay
        Timer(Duration(seconds: 1), () async {
          try {
            await _completeModerationPeriod(messageId);
          } catch (e) {
            print('Error in fallback timer: $e');
          }
        });
      }
    });
  }

  /// Complete the moderation period for a message
  Future<void> _completeModerationPeriod(String messageId) async {
    try {
      // Check if message still exists and is pending moderation
      final messageDoc = await _firestore.collection('groupChat').doc(messageId).get();
      if (messageDoc.exists) {
        final data = messageDoc.data()!;
        print('Message data: isPendingModeration=${data['isPendingModeration']}, isVisible=${data['isVisible']}');
        
        // Double-check that enough time has actually passed
        final deadline = (data['moderationDeadline'] as Timestamp?)?.toDate();
        if (deadline != null) {
          final now = DateTime.now();
          final timeLeft = deadline.difference(now);
          print('Time check: deadline=$deadline, now=$now, timeLeft=${timeLeft.inSeconds}s');
          
          // Only complete if deadline has actually passed
          if (timeLeft.isNegative || timeLeft == Duration.zero) {
            // If still pending moderation and still visible (not manually hidden)
            if (data['isPendingModeration'] == true && data['isVisible'] == true) {
              print('Completing moderation period for message $messageId');
              await _firestore.collection('groupChat').doc(messageId).update({
                'isPendingModeration': false, // Moderation period completed - now visible to everyone
              });
              print('Message $messageId is now visible to everyone');
            } else {
              print('Message no longer pending or was manually hidden');
            }
          } else {
            print('Deadline not yet reached, rescheduling...');
            // Reschedule for the remaining time
            _scheduleMessageVisibility(messageId, timeLeft.inSeconds + 1);
          }
        } else {
          print('No deadline found, completing moderation immediately');
          // If no deadline, complete immediately
          if (data['isPendingModeration'] == true && data['isVisible'] == true) {
            await _firestore.collection('groupChat').doc(messageId).update({
              'isPendingModeration': false,
            });
            print('Message $messageId completed without deadline');
          }
        }
      } else {
        print('Message $messageId no longer exists');
      }
    } catch (e) {
      print('Error completing moderation period: $e');
    }
  }

  /// Hide a message (admin only)
  Future<bool> hideMessage(String messageId) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      final isAdminUser = await _checkInService.isAdmin();
      if (!isAdminUser) return false;

      await _firestore.collection('groupChat').doc(messageId).update({
        'isVisible': false,
        'isPendingModeration': false, // Mark as manually moderated
        'moderatedAt': FieldValue.serverTimestamp(),
        'moderatedBy': user.uid,
      });

      return true;
    } catch (e) {
      print('Error hiding message: $e');
      return false;
    }
  }

  /// Show a hidden message (admin only)
  Future<bool> showMessage(String messageId) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      final isAdminUser = await _checkInService.isAdmin();
      if (!isAdminUser) return false;

      await _firestore.collection('groupChat').doc(messageId).update({
        'isVisible': true,
        'isPendingModeration': false, // Mark as manually moderated
        'moderatedAt': FieldValue.serverTimestamp(),
        'moderatedBy': user.uid,
      });

      return true;
    } catch (e) {
      print('Error showing message: $e');
      return false;
    }
  }

  /// Get admin settings with caching, exponential backoff, and logging throttling
  Future<Map<String, dynamic>> getAdminSettings() async {
    final now = DateTime.now();
    
    // Check if we have valid cached settings
    if (_cachedAdminSettings != null && 
        _lastAdminSettingsFetch != null && 
        now.difference(_lastAdminSettingsFetch!) < _adminSettingsCacheDuration) {
      return _cachedAdminSettings!;
    }
    
    // Check if we should retry based on previous errors
    if (_lastAdminSettingsError != null && 
        now.difference(_lastAdminSettingsError!) < _adminSettingsRetryDelay) {
      // Still in retry delay period, return cached settings or defaults
      return _cachedAdminSettings ?? {'delayTime': 2, 'sosEnabled': false};
    }
    
    // Check if we've exceeded max retries
    if (_adminSettingsRetryCount >= _maxAdminSettingsRetries) {
      // Only log error every 5 minutes when max retries exceeded
      if (_lastAdminSettingsError == null || 
          now.difference(_lastAdminSettingsError!) > const Duration(minutes: 5)) {
        print('GroupChat: Admin settings unavailable after $_maxAdminSettingsRetries retries, using defaults');
        _lastAdminSettingsError = now;
      }
      return _cachedAdminSettings ?? {'delayTime': 2, 'sosEnabled': false};
    }
    
    try {
      final doc = await _firestore.collection('adminSettings').doc('groupChat').get();
      
      // Success - reset retry count and cache the result
      _adminSettingsRetryCount = 0;
      _lastAdminSettingsError = null;
      
      if (doc.exists) {
        final settings = doc.data() ?? {};
        _cachedAdminSettings = settings;
        _lastAdminSettingsFetch = now;
        return settings;
      }
      
      // Document doesn't exist, use defaults
      final defaultSettings = {'delayTime': 2, 'sosEnabled': false};
      _cachedAdminSettings = defaultSettings;
      _lastAdminSettingsFetch = now;
      return defaultSettings;
      
    } catch (e) {
      _adminSettingsRetryCount++;
      _lastAdminSettingsError = now;
      
      // Only log errors for the first few attempts or every 2 minutes
      final shouldLog = _adminSettingsRetryCount <= 2 || 
          (_lastAdminSettingsError != null && 
           now.difference(_lastAdminSettingsError!) > const Duration(minutes: 2));
      
      if (shouldLog) {
        final errorType = _getErrorType(e);
        print('GroupChat: Error getting admin settings (attempt $_adminSettingsRetryCount/$_maxAdminSettingsRetries): $errorType');
      }
      
      // Return cached settings or defaults
      return _cachedAdminSettings ?? {'delayTime': 2, 'sosEnabled': false};
    }
  }
  
  /// Determine error type for better logging context
  String _getErrorType(dynamic error) {
    final errorString = error.toString().toLowerCase();
    if (errorString.contains('unavailable')) {
      return 'Service temporarily unavailable';
    } else if (errorString.contains('permission')) {
      return 'Permission denied';
    } else if (errorString.contains('network')) {
      return 'Network error';
    } else if (errorString.contains('timeout')) {
      return 'Request timeout';
    } else {
      return 'Unknown error';
    }
  }

  /// Update admin settings (admin only)
  Future<bool> updateAdminSettings(Map<String, dynamic> settings) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      final isAdminUser = await _checkInService.isAdmin();
      if (!isAdminUser) return false;

      await _firestore.collection('adminSettings').doc('groupChat').set(settings, SetOptions(merge: true));
      
      // Clear cache so new settings are fetched immediately
      _clearAdminSettingsCache();
      
      return true;
    } catch (e) {
      print('Error updating admin settings: $e');
      return false;
    }
  }
  
  /// Clear admin settings cache to force fresh fetch
  void _clearAdminSettingsCache() {
    _cachedAdminSettings = null;
    _lastAdminSettingsFetch = null;
    _adminSettingsRetryCount = 0;
    _lastAdminSettingsError = null;
  }

  /// Check if user can post messages (all authenticated users, unless SOS is enabled)
  Future<bool> canPostMessage() async {
    try {
      if (_auth.currentUser == null) return false;
      
      // Check if SOS is enabled
      final adminSettings = await getAdminSettings();
      final sosEnabled = adminSettings['sosEnabled'] ?? false;
      
      if (sosEnabled) {
        // If SOS is enabled, disable posting for everyone
        return false;
      }
      
      // All authenticated users can post messages when SOS is not enabled
      return true;
    } catch (e) {
      print('Error checking post permission: $e');
      return false;
    }
  }

  /// Toggle SOS mode (admin only)
  Future<bool> toggleSOS(bool enabled) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      final isAdminUser = await _checkInService.isAdmin();
      if (!isAdminUser) return false;

      await _firestore.collection('adminSettings').doc('groupChat').set({
        'sosEnabled': enabled
      }, SetOptions(merge: true));
      
      // Clear cache immediately after successful update to ensure fresh data
      _clearAdminSettingsCache();
      
      return true;
    } catch (e) {
      print('Error toggling SOS: $e');
      return false;
    }
  }

  /// Get SOS status
  Future<bool> getSOSStatus() async {
    try {
      final adminSettings = await getAdminSettings();
      return adminSettings['sosEnabled'] ?? false;
    } catch (e) {
      print('Error getting SOS status: $e');
      return false;
    }
  }
}
