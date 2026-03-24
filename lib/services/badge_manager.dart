import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'badge_service.dart';
import 'checkin_service.dart';
import 'site_service.dart';

/// Global badge manager that maintains badge state across all tabs
/// This ensures badges update consistently regardless of which tab the user is on
class BadgeManager extends ChangeNotifier {
  static final BadgeManager _instance = BadgeManager._internal();
  factory BadgeManager() => _instance;
  BadgeManager._internal();

  final BadgeService _badgeService = BadgeService();
  final CheckInService _checkInService = CheckInService();
  final SiteService _siteService = SiteService();
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  
  // Badge counts
  int _checkInBadgeCount = 0;
  int _starRatingBadgeCount = 0;
  int _chatMessageBadgeCount = 0;
  int _userChatMessageCount = 0;
  bool _hasWaitingExplorers = false;
  
  // Location and check-in data for group chat
  String? _currentHereLocation;
  String? _currentSiteName;
  String? _lastCheckInSiteId;
  String? _lastCheckInSiteName;
  bool _hasUserEverCheckedIn = false;
  bool _isLoadingLocationData = false;
  
  // Stream subscriptions
  StreamSubscription<int>? _checkInSubscription;
  StreamSubscription<int>? _starRatingSubscription;
  StreamSubscription<int>? _chatMessageSubscription;
  StreamSubscription<int>? _userChatMessageSubscription;
  StreamSubscription<bool>? _waitingQueueSubscription;
  
  // Getters
  int get checkInBadgeCount => _checkInBadgeCount;
  int get starRatingBadgeCount => _starRatingBadgeCount;
  int get chatMessageBadgeCount => _chatMessageBadgeCount;
  int get userChatMessageCount => _userChatMessageCount;
  bool get hasWaitingExplorers => _hasWaitingExplorers;
  
  // Location and check-in data getters
  String? get currentHereLocation => _currentHereLocation;
  String? get lastCheckInSiteId => _lastCheckInSiteId;
  String? get lastCheckInSiteName => _lastCheckInSiteName;
  bool get hasUserEverCheckedIn => _hasUserEverCheckedIn;
  
  bool _isInitialized = false;
  bool get isInitialized => _isInitialized;
  
  /// Initialize the badge manager and start listening to badge streams
  Future<void> initialize() async {
    if (_isInitialized) return;
    
    // Clean up any invalid rating documents first
    try {
      await _badgeService.cleanupInvalidRatings();
    } catch (e) {
      print('BadgeManager: Error during rating cleanup: $e');
    }
    
    // Load initial location data
    await _loadLocationData();
    
    // Start listening to star rating count stream
    _starRatingSubscription = _badgeService.getStarRatingCountStream().listen(
      (count) {
        _updateStarRatingCount(count);
      },
      onError: (error) {
        print('BadgeManager: Error in star rating stream: $error');
      },
    );
    
    // Start listening to chat message count stream
    _chatMessageSubscription = _badgeService.getChatMessageCountStream().listen(
      (count) {
        _updateChatMessageCount(count);
      },
      onError: (error) {
        print('BadgeManager: Error in chat message stream: $error');
      },
    );
    
    // Start listening to user-specific chat message count stream
    _userChatMessageSubscription = _badgeService.getUserChatMessageCountStream().listen(
      (count) {
        _updateUserChatMessageCount(count);
      },
      onError: (error) {
        print('BadgeManager: Error in user chat message stream: $error');
      },
    );
    
    _isInitialized = true;
  }
  
  /// Initialize check-in badge based on user type
  Future<void> initializeCheckInBadge(bool isVolunteerOrAdmin) async {
    
    // Cancel existing subscription if any
    await _checkInSubscription?.cancel();
    await _waitingQueueSubscription?.cancel();
    
    // Reset waiting queue status to false initially
    _hasWaitingExplorers = false;
    
    if (isVolunteerOrAdmin) {
      
      // For volunteers/admins: count of explorers they've checked in
      _checkInSubscription = _badgeService.getVolunteerCheckInCountStream().listen(
        (count) {
          _updateCheckInCount(count);
        },
        onError: (error) {
          // Handle error silently
        },
      );
      
      // Also listen to waiting queue status for volunteers
      _waitingQueueSubscription = _badgeService.getWaitingQueueStatusStream().listen(
        (hasWaiting) {
          _updateWaitingQueueStatus(hasWaiting);
        },
        onError: (error) {
          // Handle error silently
        },
      );
    } else {
      
      // For explorers: count of sites they've been checked in to
      _checkInSubscription = _badgeService.getExplorerCheckInCountStream().listen(
        (count) {
          _updateCheckInCount(count);
        },
        onError: (error) {
          // Handle error silently
        },
      );
    }
  }
  
  void _updateCheckInCount(int count) {
    if (_checkInBadgeCount != count) {
      _checkInBadgeCount = count;
      notifyListeners();
    }
  }
  
  void _updateStarRatingCount(int count) {
    if (_starRatingBadgeCount != count) {
      _starRatingBadgeCount = count;
      notifyListeners();
    }
  }
  
  void _updateChatMessageCount(int count) {
    if (_chatMessageBadgeCount != count) {
      _chatMessageBadgeCount = count;
      notifyListeners();
    }
  }
  
  void _updateUserChatMessageCount(int count) {
    if (_userChatMessageCount != count) {
      _userChatMessageCount = count;
      notifyListeners();
    }
  }
  
  void _updateWaitingQueueStatus(bool hasWaiting) {
    if (_hasWaitingExplorers != hasWaiting) {
      _hasWaitingExplorers = hasWaiting;
      notifyListeners();
    }
  }
  
  /// Load location data for group chat
  Future<void> _loadLocationData() async {
    // Prevent concurrent loads
    if (_isLoadingLocationData) {
      return;
    }
    
    _isLoadingLocationData = true;
    try {
      // Load current "I'M HERE" location
      _currentHereLocation = await _checkInService.getCurrentHereLocation();
      
      // Load last checked-in site data from actual check-in history
      await _loadLastCheckInFromHistory();
      
      // If we have a current "I'M HERE" location, load its site name
      if (_currentHereLocation != null) {
        try {
          final siteDoc = await _firestore.collection('sites').doc(_currentHereLocation!).get();
          if (siteDoc.exists) {
            final siteData = siteDoc.data();
            final siteName = siteData?['siteName'] as String?;
            if (siteName != null) {
              // Store the current site name for use in _getSiteName
              _currentSiteName = siteName;
            }
          }
        } catch (e) {
          print('BadgeManager: Error loading current site name: $e');
        }
      }
      
      // Check if user has ever checked in
      _hasUserEverCheckedIn = await _checkInService.hasUserEverCheckedIn();
      
    } catch (e) {
      print('BadgeManager: Error loading location data: $e');
    } finally {
      _isLoadingLocationData = false;
    }
  }
  
  /// Load last check-in site using actual timestamps instead of sequence numbers
  Future<void> _loadLastCheckInFromHistory() async {
    try {
      // Get the most recent check-in by timestamp instead of sequence number
      final lastCheckIn = await _getMostRecentCheckInByTimestamp();
      
      if (lastCheckIn != null) {
        _lastCheckInSiteId = lastCheckIn['siteId'] as String;
        _lastCheckInSiteName = await _getLastCheckInSiteName();
      } else {
        _lastCheckInSiteId = null;
        _lastCheckInSiteName = null;
      }
    } catch (e) {
      print('BadgeManager: Error loading last check-in from history: $e');
      _lastCheckInSiteId = null;
      _lastCheckInSiteName = null;
    }
  }

  /// Get the most recent check-in by timestamp across all check-in types
  Future<Map<String, dynamic>?> _getMostRecentCheckInByTimestamp() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return null;
      
      Map<String, dynamic>? mostRecentCheckIn;
      DateTime? mostRecentTimestamp;
      
      // 1. Check volunteer check-ins
      try {
        final volunteerQuerySnapshot = await _firestore
            .collection('volunteerCheckIn')
            .where('volunteerId', isEqualTo: user.uid)
            .orderBy('timestamp', descending: true)
            .limit(1)
            .get();
            
        if (volunteerQuerySnapshot.docs.isNotEmpty) {
          final data = volunteerQuerySnapshot.docs.first.data();
          final timestamp = (data['timestamp'] as Timestamp).toDate();
          
          if (mostRecentTimestamp == null || timestamp.isAfter(mostRecentTimestamp)) {
            mostRecentTimestamp = timestamp;
            mostRecentCheckIn = {
              'siteId': data['siteId'],
              'timestamp': timestamp,
              'type': 'volunteer'
            };
          }
        }
      } catch (e) {
        print('BadgeManager: Error querying volunteer check-ins: $e');
      }
      
      // 2. Check explorer check-ins
      try {
        final explorerQuerySnapshot = await _firestore
            .collection('checkIns')
            .where('explorerId', isEqualTo: user.uid)
            .where('isAppUser', isEqualTo: true)
            .orderBy('timestamp', descending: true)
            .limit(1)
            .get();
            
        if (explorerQuerySnapshot.docs.isNotEmpty) {
          final data = explorerQuerySnapshot.docs.first.data();
          final timestamp = (data['timestamp'] as Timestamp).toDate();
          
          if (mostRecentTimestamp == null || timestamp.isAfter(mostRecentTimestamp)) {
            mostRecentTimestamp = timestamp;
            mostRecentCheckIn = {
              'siteId': data['siteId'],
              'timestamp': timestamp,
              'type': 'explorer'
            };
          }
        }
      } catch (e) {
        print('BadgeManager: Error querying explorer check-ins: $e');
      }
      
      // 3. Check phone-based check-ins (for converted users)
      try {
        final userDoc = await _firestore.collection('users').doc(user.uid).get();
        if (userDoc.exists) {
          final userData = userDoc.data() as Map<String, dynamic>;
          final convertedFromNonApp = userData['convertedFromNonApp'] as bool?;
          final phoneNumber = userData['phoneNumber'] as String?;
          
          if (convertedFromNonApp == true && phoneNumber != null) {
            // Generate multiple phone number formats to search
            final phoneFormats = <String>[];
            phoneFormats.add(phoneNumber); // Original format (e.g., +17539512580)
            
            // Add 10-digit format (e.g., 7539512580)
            final digitsOnly = phoneNumber.replaceAll(RegExp(r'[^\d]'), '');
            
            if (digitsOnly.length >= 10) {
              final last10 = digitsOnly.substring(digitsOnly.length - 10);
              phoneFormats.add(last10);
            }
            
            // Add 11-digit format with leading 1 (e.g., 17539512580)
            if (digitsOnly.length == 10) {
              final with1 = '1$digitsOnly';
              phoneFormats.add(with1);
            } else if (digitsOnly.length == 11 && digitsOnly.startsWith('1')) {
              // If it's already 11 digits with leading 1, also try without the 1
              final without1 = digitsOnly.substring(1);
              phoneFormats.add(without1);
            }
            
            for (final phoneFormat in phoneFormats) {
              try {
                final phoneQuerySnapshot = await _firestore
                    .collection('checkIns')
                    .where('phoneNumber', isEqualTo: phoneFormat)
                    .where('noAppUser', isEqualTo: true)
                    .where('eventYear', isEqualTo: 2025)
                    .orderBy('timestamp', descending: true)
                    .limit(1)
                    .get();
                
                if (phoneQuerySnapshot.docs.isNotEmpty) {
                  final data = phoneQuerySnapshot.docs.first.data();
                  final timestamp = (data['timestamp'] as Timestamp).toDate();
                  
                  if (mostRecentTimestamp == null || timestamp.isAfter(mostRecentTimestamp)) {
                    mostRecentTimestamp = timestamp;
                    mostRecentCheckIn = {
                      'siteId': data['siteId'],
                      'timestamp': timestamp,
                      'type': 'phone'
                    };
                  }
                }
              } catch (e) {
                print('BadgeManager: Error querying phone format "$phoneFormat": $e');
              }
            }
          }
        }
      } catch (e) {
        print('BadgeManager: Error checking phone-based check-ins: $e');
      }
      
      return mostRecentCheckIn;
    } catch (e) {
      print('BadgeManager: Error getting most recent check-in by timestamp: $e');
      return null;
    }
  }

  /// Get the last checked-in site name using SiteService
  Future<String?> _getLastCheckInSiteName() async {
    try {
      if (_lastCheckInSiteId == null) {
        return null;
      }
      
      final site = await _siteService.getSiteById(_lastCheckInSiteId!);
      if (site != null) {
        return site.siteName;
      } else {
        return null;
      }
    } catch (e) {
      print('BadgeManager: Error getting last check-in site name: $e');
      return null;
    }
  }
  
  /// Refresh location data (call when check-ins change)
  Future<void> refreshLocationData() async {
    await _loadLocationData();
    notifyListeners();
  }
  
  /// Get the appropriate location for group chat messages
  /// This is the single source of truth for group chat location determination
  Future<String> getGroupChatLocationAsync() async {
    // 1. If user has current "I'M HERE" location, use that
    if (_currentHereLocation != null) {
      final siteName = _getSiteName(_currentHereLocation!);
      return siteName;
    }
    
    // 2. If user has check-in history, use last check-in (FIXED: now uses actual most recent by timestamp)
    if (_lastCheckInSiteName != null && _lastCheckInSiteName!.isNotEmpty) {
      return _lastCheckInSiteName!;
    }
    
    // 3. Fallback: Try to get last checked-in site directly from CheckInService
    try {
      final lastSiteId = await _checkInService.getLastCheckedInSiteId();
      if (lastSiteId != null && lastSiteId.isNotEmpty) {
        final site = await _siteService.getSiteById(lastSiteId);
        if (site != null) {
          return site.siteName;
        }
      }
    } catch (e) {
      print('BadgeManager: Fallback method failed: $e');
    }
    
    // 4. If no check-ins and no "I'M HERE", show "GETTING STARTED"
    return 'GETTING STARTED';
  }
  
  /// Get the appropriate location for group chat messages (synchronous version for backward compatibility)
  /// This is the single source of truth for group chat location determination
  String getGroupChatLocation() {
    // 1. If user has current "I'M HERE" location, use that
    if (_currentHereLocation != null) {
      final siteName = _getSiteName(_currentHereLocation!);
      return siteName;
    }
    
    // 2. If user has check-in history, use last check-in (FIXED: now uses actual most recent by timestamp)
    if (_lastCheckInSiteName != null && _lastCheckInSiteName!.isNotEmpty) {
      return _lastCheckInSiteName!;
    }
    
    // 3. If no check-ins and no "I'M HERE", show "GETTING STARTED"
    return 'GETTING STARTED';
  }
  
  /// Get site name from site ID
  String _getSiteName(String siteId) {
    // Try to get the actual site name from the cached data
    if (_currentHereLocation == siteId && _currentSiteName != null) {
      return _currentSiteName!;
    }
    if (_lastCheckInSiteId == siteId && _lastCheckInSiteName != null) {
      return _lastCheckInSiteName!;
    }
    
    // Fallback: format the site ID as a name
    return siteId.replaceAll('-', ' ').split(' ').map((word) => 
      word.isNotEmpty ? word[0].toUpperCase() + word.substring(1) : word
    ).join(' ');
  }
  
  /// Get the site ID for group chat messages
  String? getGroupChatSiteId() {
    // Return current here location if available, otherwise last check-in site ID
    return _currentHereLocation ?? _lastCheckInSiteId;
  }

  /// Dispose of all subscriptions
  @override
  void dispose() {
    _checkInSubscription?.cancel();
    _starRatingSubscription?.cancel();
    _chatMessageSubscription?.cancel();
    _userChatMessageSubscription?.cancel();
    _waitingQueueSubscription?.cancel();
    super.dispose();
  }
}
