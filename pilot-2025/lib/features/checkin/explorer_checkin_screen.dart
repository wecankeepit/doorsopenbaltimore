import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';

import '../../models/site.dart';
import '../../services/checkin_service.dart';
import '../../services/user_color_service.dart';
import '../../services/site_service.dart';
import '../../services/firestore_optimization_service.dart';
import '../../services/firebase_cache_service.dart';
import '../../services/location_service.dart';
import '../../services/badge_manager.dart';
import '../../widgets/bottom_navigation_widget.dart';
import '../../widgets/swipe_to_left_animation.dart';
import '../../widgets/swipe_in_from_right_animation.dart';
import '../../widgets/swipe_in_from_left_animation.dart';
import '../../widgets/swipe_down_animation.dart';
import '../../widgets/star_rating_widget.dart';
import '../sites/site_list_screen.dart';
import '../auth/auth_screen.dart';
import '../../services/button_logging_service.dart';
import '../../services/site_service.dart';


class ExplorerCheckInScreen extends StatefulWidget {
  final Site site;
  final String assignedColor;

  const ExplorerCheckInScreen({
    super.key,
    required this.site,
    required this.assignedColor,
  });

  @override
  State<ExplorerCheckInScreen> createState() => _ExplorerCheckInScreenState();
}

class _ExplorerCheckInScreenState extends State<ExplorerCheckInScreen> {
  final CheckInService _checkInService = CheckInService();
  final UserColorService _userColorService = UserColorService();
  final FirestoreOptimizationService _firestoreOptimizer = FirestoreOptimizationService();
  final FirebaseCacheService _cacheService = FirebaseCacheService();
  final LocationService _locationService = LocationService();
  final ButtonLoggingService _buttonLoggingService = ButtonLoggingService();
  final BadgeManager _badgeManager = BadgeManager();
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final GoogleSignIn _googleSignIn = GoogleSignIn();

  /// Get platform-specific font size for site titles
  /// iOS renders text larger than Android, so we use smaller sizes on iOS
  double get _siteTitleFontSize {
    if (Platform.isIOS) {
      return 18.0; // Much smaller font for iOS to fit long titles on 2 lines
    } else {
      return 28.0; // Original font size for Android
    }
  }

  /// Get platform-specific font weight for site titles
  /// iOS renders text bolder than Android, so we use lighter weight on iOS
  FontWeight get _siteTitleFontWeight {
    if (Platform.isIOS) {
      return FontWeight.w700; // Lighter weight for iOS
    } else {
      return FontWeight.w900; // Original weight for Android
    }
  }

  int? _partySize; // Changed to nullable to track if partySize is set
  bool _isLoading = true;
  String? _explorerGreetingName;
  Color _userBackgroundColor = const Color(0xFFFFD700); // Default yellow
  Color _userTextColor = Colors.black;
  List<Map<String, dynamic>> _volunteers = [];
  Timer? _timer;
  Timer? _checkInRefreshTimer; // Timer for periodic check-in refresh
  dynamic _explorerTimestamp;
  
  // Explorer check-in history
  List<Site> _checkedInSites = [];
  Map<String, int> _userCheckIns = {};
  Map<String, DateTime> _checkInTimestamps = {}; // Store check-in timestamps
  Map<String, Map<String, dynamic>> _checkInDetails = {}; // Store detailed check-in info including volunteer data
  
  // Location tracking
  Position? _userPosition;
  String? _currentHereLocation; // Track current "I'm here" location
  bool _isInQueue = false; // Track if user is actually in the queue at this site
  String? _currentHereSiteName; // Track the name of the site where user is currently "I'M HERE"
  
  
  // Animation state
  bool _isAnimating = false;
  bool _isSwipeDownAnimating = false;
  bool _hasShownCheckInAnimation = false; // Track if animation has been shown for current check-in
  bool _hasShownCheckInMessage = false; // Track if success message has been shown for current check-in
  bool _wasInQueuePreviously = false; // Track previous queue state to detect transitions
  
  // Check-in completion state
  bool _isCheckedInToImHereSiteId = false;
  String? _lastCheckedInSiteId;
  String? _firstCheckedInSiteId;
  bool _shouldShowHistoryView = false; // Track if we should show history view after check-in // Now loaded from SharedPreferences

  /// Get check-in timestamps for all sites
  Future<Map<String, DateTime>> _getCheckInTimestamps() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return {};

      final timestamps = <String, DateTime>{};
      
      // 1. Get app user check-ins (current user's direct check-ins)
      final appUserQuery = await FirebaseFirestore.instance
          .collection('checkIns')
          .where('explorerId', isEqualTo: user.uid)
          .where('isAppUser', isEqualTo: true)
          .get();

      for (var doc in appUserQuery.docs) {
        final data = doc.data();
        final siteId = data['siteId'] as String;
        final timestamp = data['timestamp'];
        if (timestamp != null) {
          timestamps[siteId] = timestamp.toDate();
        }
      }

      // 2. Check if user was converted from no-app user and get phone-based check-ins
      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      
      if (userDoc.exists) {
        final userData = userDoc.data() as Map<String, dynamic>;
        final convertedFromNonApp = userData['convertedFromNonApp'] as bool?;
        final phoneNumber = userData['phoneNumber'] as String?;
        
        if (convertedFromNonApp == true && phoneNumber != null) {
          print('Getting check-in timestamps for converted user with phone: $phoneNumber');
          
          // Generate multiple phone number formats to search
          final phoneFormats = <String>[];
          phoneFormats.add(phoneNumber); // Original format
          
          // Add 10-digit format
          final digitsOnly = phoneNumber.replaceAll(RegExp(r'[^\d]'), '');
          if (digitsOnly.length >= 10) {
            phoneFormats.add(digitsOnly.substring(digitsOnly.length - 10));
          }
          
          // Add 11-digit format
          if (digitsOnly.length == 11) {
            phoneFormats.add(digitsOnly);
          }
          
          // Search for phone-based check-ins
          for (final phoneFormat in phoneFormats) {
            final phoneQuery = await FirebaseFirestore.instance
                .collection('checkIns')
                .where('explorerId', isEqualTo: phoneFormat)
                .where('isAppUser', isEqualTo: false)
                .get();
            
            for (var doc in phoneQuery.docs) {
              final data = doc.data();
              final siteId = data['siteId'] as String;
              final timestamp = data['timestamp'];
              if (timestamp != null) {
                // Only add if we don't already have a timestamp for this site
                // (app user check-ins take precedence)
                if (!timestamps.containsKey(siteId)) {
                  timestamps[siteId] = timestamp.toDate();
                }
              }
            }
          }
        }
      }

      return timestamps;
    } catch (e) {
      print('Error getting check-in timestamps: $e');
      return {};
    }
  }

  /// Load user's check-in history and convert to Site objects
  Future<void> _loadUserCheckIns() async {
    try {
      // Wait for authentication to be ready
      await _waitForAuthReady();
      
      final userId = _auth.currentUser!.uid;
      
      // Try to load from cache first for instant display
      final cachedData = await _loadCheckInDataFromCache(userId);
      if (cachedData != null && mounted) {
        setState(() {
          _userCheckIns = cachedData['userCheckIns'] as Map<String, int>;
          _checkedInSites = cachedData['checkedInSites'] as List<Site>;
          _checkInTimestamps = cachedData['checkInTimestamps'] as Map<String, DateTime>;
          _checkInDetails = cachedData['checkInDetails'] as Map<String, Map<String, dynamic>>;
          // CRITICAL: Set _shouldShowHistoryView immediately to prevent KNOCK KNOCK flicker
          _shouldShowHistoryView = _checkedInSites.isNotEmpty;
          _isSwipeDownAnimating = false; // Never animate on cached load
          _lastCheckedInSiteId = null; // Clear to prevent animation on cached load
          _hasShownCheckInAnimation = false; // Reset animation flag
          _hasShownCheckInMessage = false; // Reset message flag
        });
        print('ExplorerCheckIn: Loaded check-in data from cache instantly, _shouldShowHistoryView=${_checkedInSites.isNotEmpty}');
      }
      
      // PARALLEL LOAD: Run ALL queries in parallel for maximum speed (background refresh)
      final results = await Future.wait([
        _checkInService.getUserCheckIns(), // 0
        SiteService().getSites(), // 1
        _getCheckInTimestamps(), // 2
        _firestore.collection('volunteerCheckIn').where('volunteerId', isEqualTo: userId).get(), // 3
        _firestore.collection('checkIns').where('explorerId', isEqualTo: userId).where('isAppUser', isEqualTo: true).get(), // 4
        _firestore.collection('users').doc(userId).get(), // 5
      ]);
      
      final userCheckIns = results[0] as Map<String, int>;
      final allSites = results[1] as List<Site>;
      final checkInTimestamps = results[2] as Map<String, DateTime>;
      final volunteerQuerySnapshot = results[3] as QuerySnapshot;
      final explorerQuerySnapshot = results[4] as QuerySnapshot;
      final userDocSnapshot = results[5] as DocumentSnapshot;
      
      if (userCheckIns.isEmpty) {
        setState(() {
          _checkedInSites = [];
          _userCheckIns = {};
          _checkInTimestamps = {};
        });
        return;
      }
      
      // Convert site IDs to Site objects
      final checkedInSites = <Site>[];
      for (final siteId in userCheckIns.keys) {
        try {
          final site = allSites.firstWhere((s) => s.id == siteId);
          checkedInSites.add(site);
        } catch (e) {
          print('ExplorerCheckInScreen: Site not found for ID: $siteId');
        }
      }
      
      // Sort sites by check-in timestamp (most recent first, oldest last)
      checkedInSites.sort((a, b) {
        final timestampA = checkInTimestamps[a.id];
        final timestampB = checkInTimestamps[b.id];
        
        if (timestampA != null && timestampB != null) {
          return timestampB.compareTo(timestampA); // Most recent first
        }
        
        if (timestampA != null && timestampB == null) return -1;
        if (timestampA == null && timestampB != null) return 1;
        
        final sequenceA = userCheckIns[a.id] ?? 0;
        final sequenceB = userCheckIns[b.id] ?? 0;
        return sequenceB.compareTo(sequenceA);
      });
      
      // Process check-in details from multiple sources
      final checkInDetails = <String, Map<String, dynamic>>{};
      
      // 1. Process volunteer check-in details (already loaded in parallel)
      for (var doc in volunteerQuerySnapshot.docs) {
        final data = doc.data() as Map<String, dynamic>;
        final siteId = data['siteId'] as String;
        
        checkInDetails[siteId] = {
          'volunteerId': data['volunteerId'],
          'volunteerGreetingName': data['volunteerGreetingName'],
          'volunteerRandomColor': data['volunteerRandomColor'],
          'timestamp': data['timestamp'],
          'sequence': userCheckIns[siteId] ?? 0,
          'source': 'volunteerCheckIn',
        };
      }
      
      // 2. Process explorer check-in details (already loaded in parallel)
      for (var doc in explorerQuerySnapshot.docs) {
        final data = doc.data() as Map<String, dynamic>;
        final siteId = data['siteId'] as String;
        
        if (!checkInDetails.containsKey(siteId)) {
          checkInDetails[siteId] = {
            'volunteerId': data['volunteerId'],
            'volunteerGreetingName': data['volunteerGreetingName'],
            'volunteerRandomColor': data['volunteerRandomColor'],
            'timestamp': data['timestamp'],
            'sequence': userCheckIns[siteId] ?? 0,
            'source': 'checkIns',
          };
        }
      }
      
      // 3. For converted users, load phone-based check-in details in parallel
      if (userDocSnapshot.exists) {
        final userData = userDocSnapshot.data() as Map<String, dynamic>;
        final convertedFromNonApp = userData['convertedFromNonApp'] as bool? ?? false;
        final phoneNumber = userData['phoneNumber'] as String?;
        
        if (convertedFromNonApp && phoneNumber != null) {
          print('ExplorerCheckInScreen: Converted user detected, forcing fresh party size load');
          
          // Generate phone number formats
          final phoneFormats = <String>[phoneNumber];
          final digitsOnly = phoneNumber.replaceAll(RegExp(r'[^\d]'), '');
          if (digitsOnly.length >= 10) {
            phoneFormats.add(digitsOnly.substring(digitsOnly.length - 10));
          }
          if (digitsOnly.length == 11) {
            phoneFormats.add(digitsOnly);
          }
          
          // Query all phone formats in parallel
          final phoneQueryFutures = phoneFormats.map((phoneFormat) =>
            _firestore.collection('checkIns')
                .where('phoneNumber', isEqualTo: phoneFormat)
                .where('noAppUser', isEqualTo: true)
                .where('eventYear', isEqualTo: DateTime.now().year)
                .get()
          ).toList();
          
          final phoneQuerySnapshots = await Future.wait(phoneQueryFutures);
          
          // Collect all volunteer IDs that need color lookups
          final volunteerColorLookups = <String, String>{};
          
          for (var phoneQuerySnapshot in phoneQuerySnapshots) {
            for (var doc in phoneQuerySnapshot.docs) {
              final data = doc.data();
              final siteId = data['siteId'] as String;
              
              if (!checkInDetails.containsKey(siteId) && userCheckIns.containsKey(siteId)) {
                String? volunteerColor = data['volunteerRandomColor'] as String?;
                final volunteerId = data['volunteerId'] as String?;
                
                if (volunteerColor == null && volunteerId != null) {
                  volunteerColorLookups[siteId] = volunteerId;
                } else {
                  checkInDetails[siteId] = {
                    'volunteerId': volunteerId,
                    'volunteerGreetingName': data['volunteerGreetingName'],
                    'volunteerRandomColor': volunteerColor,
                    'timestamp': data['timestamp'],
                    'sequence': userCheckIns[siteId] ?? 0,
                    'source': 'phoneCheckIns',
                  };
                }
              }
            }
          }
          
          // Batch load missing volunteer colors in parallel
          if (volunteerColorLookups.isNotEmpty) {
            final colorLookupFutures = volunteerColorLookups.entries.map((entry) async {
              try {
                final volunteerDoc = await _firestore.collection('users').doc(entry.value).get();
                if (volunteerDoc.exists) {
                  final volunteerData = volunteerDoc.data() as Map<String, dynamic>;
                  return MapEntry(entry.key, volunteerData['randomColor'] as String?);
                }
              } catch (e) {
                print('ExplorerCheckInScreen: Could not fetch volunteer color: $e');
              }
              return MapEntry(entry.key, null);
            }).toList();
            
            final colorLookupResults = await Future.wait(colorLookupFutures);
            
            // Add the check-in details with retrieved colors
            for (var colorEntry in colorLookupResults) {
              final siteId = colorEntry.key;
              final volunteerColor = colorEntry.value;
              
              // Find the original data
              for (var phoneQuerySnapshot in phoneQuerySnapshots) {
                for (var doc in phoneQuerySnapshot.docs) {
                  final data = doc.data();
                  if (data['siteId'] == siteId && !checkInDetails.containsKey(siteId)) {
                    checkInDetails[siteId] = {
                      'volunteerId': data['volunteerId'],
                      'volunteerGreetingName': data['volunteerGreetingName'],
                      'volunteerRandomColor': volunteerColor,
                      'timestamp': data['timestamp'],
                      'sequence': userCheckIns[siteId] ?? 0,
                      'source': 'phoneCheckIns',
                    };
                    print('ExplorerCheckInScreen: Added phone-based check-in details for site $siteId with color $volunteerColor');
                    break;
                  }
                }
              }
            }
          }
        }
      }

      // Update state with loaded data
      if (mounted) {
        setState(() {
          _userCheckIns = userCheckIns;
          _checkedInSites = checkedInSites;
          _checkInTimestamps = checkInTimestamps;
          _checkInDetails = checkInDetails;
        });
      }
      
      // Save to cache for next time
      await _saveCheckInDataToCache(userId, userCheckIns, checkedInSites, checkInTimestamps, checkInDetails);
    } catch (e) {
      print('ExplorerCheckInScreen: Error loading user check-ins: $e');
    }
  }

  /// Load check-in data from cache for instant display
  Future<Map<String, dynamic>?> _loadCheckInDataFromCache(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cacheKey = 'checkin_data_cache_$userId';
      final cachedJson = prefs.getString(cacheKey);
      
      if (cachedJson == null) return null;
      
      final cached = Map<String, dynamic>.from(jsonDecode(cachedJson) as Map);
      
      // Check cache age (invalidate after 5 minutes)
      final cacheTime = DateTime.parse(cached['cacheTime'] as String);
      if (DateTime.now().difference(cacheTime).inMinutes > 5) {
        print('ExplorerCheckIn: Cache expired, will refresh');
        return null;
      }
      
      // Reconstruct Site objects from cached data
      final siteService = SiteService();
      final allSites = await siteService.getSites();
      final checkedInSites = <Site>[];
      
      for (final siteId in (cached['siteIds'] as List)) {
        try {
          final site = allSites.firstWhere((s) => s.id == siteId);
          checkedInSites.add(site);
        } catch (e) {
          // Site not found, skip
        }
      }
      
      return {
        'userCheckIns': Map<String, int>.from(cached['userCheckIns'] as Map),
        'checkedInSites': checkedInSites,
        'checkInTimestamps': (cached['checkInTimestamps'] as Map).map(
          (key, value) => MapEntry(key as String, DateTime.parse(value as String))
        ),
        'checkInDetails': (cached['checkInDetails'] as Map).map(
          (key, value) => MapEntry(key as String, Map<String, dynamic>.from(value as Map))
        ),
      };
    } catch (e) {
      print('ExplorerCheckIn: Error loading check-in cache: $e');
      return null;
    }
  }

  /// Save check-in data to cache
  Future<void> _saveCheckInDataToCache(
    String userId,
    Map<String, int> userCheckIns,
    List<Site> checkedInSites,
    Map<String, DateTime> checkInTimestamps,
    Map<String, Map<String, dynamic>> checkInDetails,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cacheKey = 'checkin_data_cache_$userId';
      
      final cacheData = {
        'cacheTime': DateTime.now().toIso8601String(),
        'userCheckIns': userCheckIns,
        'siteIds': checkedInSites.map((s) => s.id).toList(),
        'checkInTimestamps': checkInTimestamps.map(
          (key, value) => MapEntry(key, value.toIso8601String())
        ),
        'checkInDetails': checkInDetails.map(
          (key, value) => MapEntry(key, {
            'volunteerId': value['volunteerId'],
            'volunteerGreetingName': value['volunteerGreetingName'],
            'volunteerRandomColor': value['volunteerRandomColor'],
            'sequence': value['sequence'],
            'source': value['source'],
          })
        ),
      };
      
      await prefs.setString(cacheKey, jsonEncode(cacheData));
      print('ExplorerCheckIn: Saved check-in data to cache');
    } catch (e) {
      print('ExplorerCheckIn: Error saving check-in cache: $e');
    }
  }

  /// Wait for authentication to be ready and token to be valid
  Future<void> _waitForAuthReady() async {
    final user = _auth.currentUser;
    if (user == null) return;

    try {
      // Force token refresh to ensure we have a valid token
      await user.getIdToken(true);
      print('ExplorerCheckInScreen: Authentication token refreshed successfully');
    } catch (e) {
      print('ExplorerCheckInScreen: Token refresh failed: $e');
      // If token refresh fails, the auth state listener will handle sign out
      throw Exception('Authentication token invalid: $e');
    }
  }

  Timer? _initializationDebouncer;
  bool _isInitialized = false;

  @override
  void initState() {
    super.initState();
    // Initialize badge manager
    _initializeBadgeManager();
    
    // Load cached queue state IMMEDIATELY to prevent flicker
    _loadCachedQueueState();
    
    // Debounce initialization to prevent rapid recreation
    _debouncedInitialize();
  }

  Future<void> _initializeBadgeManager() async {
    await _badgeManager.initialize();
    _badgeManager.addListener(_onBadgeManagerChanged);
  }

  void _onBadgeManagerChanged() {
    if (mounted) {
      setState(() {
        // Badge counts are automatically updated through the BadgeManager
      });
    }
  }

  void _debouncedInitialize() {
    _initializationDebouncer?.cancel();
    _initializationDebouncer = Timer(const Duration(milliseconds: 100), () {
      if (mounted && !_isInitialized) {
        _initializeData();
      }
    });
  }

  Future<void> _initializeData() async {
    if (_isInitialized) return;
    _isInitialized = true;
    
    try {
      // Load ALL data in parallel for maximum speed - no artificial delays
      // (Cached queue state already loaded in initState())
      await Future.wait([
        _loadExplorerGreetingName(),
        _loadUserColors(),
        _loadPartySize(),
        _checkQueueStatus(), // Check real queue status and update cache
        _loadUserPosition(),
        _loadCurrentHereLocation(), // Load current "I'm here" location
        _loadUserCheckIns(), // Load user's check-in history in parallel
      ]);
      
      // Load the site name for the current "I'M HERE" location (after location is loaded)
      await _loadCurrentHereSiteName();
      
      // Ensure we show checked-in sites if we have any, regardless of queue status
      if (mounted && _checkedInSites.isNotEmpty) {
        setState(() {
          _shouldShowHistoryView = true;
        });
      }
      
      print('ExplorerCheckIn: Updated _shouldShowHistoryView to ${_shouldShowHistoryView}, loaded ${_checkedInSites.length} sites');
      
      // Check if we need to show the party size modal automatically
      // CRITICAL FIX: Check prompt flag FIRST to prevent re-prompting on tab switches
      if (_explorerGreetingName != null) {
        final prefs = await SharedPreferences.getInstance();
        final hasBeenPrompted = prefs.getBool('party_size_prompted_${_auth.currentUser?.uid}') ?? false;
        
        // Only proceed if user hasn't been prompted before
        if (!hasBeenPrompted && _partySize == null) {
          // Double-check Firestore for partySize in case it wasn't loaded properly
          // This handles cases where no-app users converted to app users and have partySize recorded
          final user = _auth.currentUser;
          if (user != null) {
            try {
              final userDoc = await _firestore
                  .collection('users')
                  .doc(user.uid)
                  .get();
              
              if (userDoc.exists) {
                final userData = userDoc.data();
                final firestorePartySize = userData?['partySize'] as int?;
                
                if (firestorePartySize != null) {
                  // Party size exists in Firestore, update local state and mark as prompted
                  setState(() {
                    _partySize = firestorePartySize;
                  });
                  await prefs.setBool('party_size_prompted_${user.uid}', true);
                  print('ExplorerCheckInScreen: Found existing partySize in Firestore: $firestorePartySize, marked as prompted, skipping dialog');
                  return; // Skip showing the dialog
                }
              }
            } catch (e) {
              print('ExplorerCheckInScreen: Error checking Firestore for partySize: $e');
            }
          }
          
          // Show modal after a brief delay to ensure UI is ready
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _showPartySizeModal();
            }
          });
        } else if (hasBeenPrompted) {
          print('ExplorerCheckInScreen: User has already been prompted for party size, skipping dialog');
        }
      }
      
      // Start listeners after initial data is loaded with staggered timing
      await Future.delayed(const Duration(milliseconds: 100));
      if (mounted) _listenForVolunteers();
      
      await Future.delayed(const Duration(milliseconds: 200));
      if (mounted) _listenForCheckInStatus();
      
      await Future.delayed(const Duration(milliseconds: 300));
      // Load check-in history to show previously checked-in sites
      if (mounted) _loadExplorerCheckIns();
      
      _loadFirstCheckedInSite();
      _startTimer();
      _startCheckInRefreshTimer();
    } catch (e) {
      print('Error during initialization: $e');
      _isInitialized = false; // Allow retry
    }
  }

  @override
  void dispose() {
    // Cancel debouncer
    _initializationDebouncer?.cancel();
    
    // Remove badge manager listener
    _badgeManager.removeListener(_onBadgeManagerChanged);
    
    // Cancel all listeners for this screen
    _firestoreOptimizer.cancelListener('explorer_volunteers_${widget.site.id}');
    _firestoreOptimizer.cancelListener('explorer_status_${_auth.currentUser?.uid}_${widget.site.id}');
    _firestoreOptimizer.cancelListener('explorer_checkins_${_auth.currentUser?.uid}');
    _firestoreOptimizer.cancelListener('volunteer_checkins_${_auth.currentUser?.uid}');
    
    // Clear cache for this screen's data
    _cacheService.invalidateCache('volunteers_${widget.site.id}');
    _cacheService.invalidateCache('status_${_auth.currentUser?.uid}_${widget.site.id}');
    
    _timer?.cancel();
    _checkInRefreshTimer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(ExplorerCheckInScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Only reinitialize if the site changed
    if (oldWidget.site.id != widget.site.id) {
      // Cancel old listeners first
      _firestoreOptimizer.cancelListener('explorer_volunteers_${oldWidget.site.id}');
      _firestoreOptimizer.cancelListener('explorer_status_${_auth.currentUser?.uid}_${oldWidget.site.id}');
      
      // Clear old cache data
      _cacheService.invalidateCache('volunteers_${oldWidget.site.id}');
      _cacheService.invalidateCache('status_${_auth.currentUser?.uid}_${oldWidget.site.id}');
      
      // Reset initialization flag and use debounced approach
      _isInitialized = false;
      _debouncedInitialize();
    } else {
      // Same site, but force refresh check-in data in case we missed updates
      // This is especially important when navigating back to the OPENED tab
      print('ExplorerCheckInScreen: Same site, forcing check-in data refresh');
      _refreshCheckInData();
    }
  }

  Future<void> _loadExplorerGreetingName() async {
    try {
      final user = _auth.currentUser;
      if (user != null) {
        // Wait for authentication to be ready
        await _waitForAuthReady();
        
        // Use cached user data
        final userData = await _cacheService.getCachedUserData(
          userId: user.uid,
          firestore: _firestore,
        );
        
        if (userData != null && userData.isNotEmpty) {
          setState(() {
            _explorerGreetingName = userData['greetingName'] as String?;
          });
        }
      }
    } catch (e) {
      print('Error loading explorer greeting name: $e');
    }
  }

  Future<void> _loadUserColors() async {
    final userColors = await _userColorService.getUserColors();
    setState(() {
      _userBackgroundColor = userColors['background']!;
      _userTextColor = userColors['text']!;
    });
  }

  Future<void> _loadPartySize() async {
    try {
      final user = _auth.currentUser;
      if (user != null) {
        // Wait for authentication to be ready
        await _waitForAuthReady();
        
        // Check if this is a converted user - if so, force fresh data
        bool forceRefresh = false;
        try {
          final userDoc = await _firestore.collection('users').doc(user.uid).get();
          if (userDoc.exists) {
            final userData = userDoc.data() as Map<String, dynamic>;
            final convertedFromNonApp = userData['convertedFromNonApp'] as bool? ?? false;
            if (convertedFromNonApp) {
              forceRefresh = true;
              print('ExplorerCheckInScreen: Converted user detected, forcing fresh party size load');
            }
          }
        } catch (e) {
          print('ExplorerCheckInScreen: Error checking conversion status: $e');
        }
        
        // Use cached user data (with force refresh for converted users)
        final userData = await _cacheService.getCachedUserData(
          userId: user.uid,
          firestore: _firestore,
          forceRefresh: forceRefresh,
        );
        
        if (userData != null && userData.isNotEmpty) {
          final partySize = userData['partySize'] as int?;
          print('ExplorerCheckInScreen: Loaded party size from cache: $partySize');
          setState(() {
            _partySize = partySize;
          });
          
          // CRITICAL FIX: If party size exists in Firestore, mark as prompted
          // This prevents re-prompting when switching tabs
          if (partySize != null) {
            final prefs = await SharedPreferences.getInstance();
            final hasBeenPrompted = prefs.getBool('party_size_prompted_${user.uid}') ?? false;
            if (!hasBeenPrompted) {
              await prefs.setBool('party_size_prompted_${user.uid}', true);
              print('ExplorerCheckInScreen: Marked existing party size as prompted (loaded from Firestore)');
            }
          }
        } else {
          print('ExplorerCheckInScreen: No user data found in cache');
        }
      }
    } catch (e) {
      print('Error loading party size: $e');
    }
  }

  Future<void> _loadUserPosition() async {
    try {
      final position = await _locationService.getCurrentPosition();
      if (mounted) {
        setState(() {
          _userPosition = position;
        });
      }
    } catch (e) {
      print('Error loading user position: $e');
    }
  }

  Future<void> _loadCurrentHereLocation() async {
    try {
      final currentHereLocation = await _checkInService.getCurrentHereLocation();
      if (mounted) {
        setState(() {
          _currentHereLocation = currentHereLocation;
        });
      }
    } catch (e) {
      print('Error loading current here location: $e');
    }
  }

  /// Load cached queue state to show immediately (eliminates double-load flicker)
  Future<void> _loadCachedQueueState() async {
    try {
      print('ExplorerCheckIn: STARTING to load cached USER-SPECIFIC queue state for site ${widget.site.id}');
      final hasQueue = await _checkInService.getLastQueueState(widget.site.id, isUserSpecific: true);
      
      print('ExplorerCheckIn: LOADED cached USER-SPECIFIC queue state for site ${widget.site.id}: hasQueue=$hasQueue');
      
      if (mounted) {
        // Set basic state immediately to show UI
        setState(() {
          _isInQueue = hasQueue;
          _isLoading = false; // Show UI immediately with cached state
          _isSwipeDownAnimating = false; // Never animate on initial load
          
          // For non-queue mode, assume history view should be shown
          // (This prevents KNOCK, KNOCK flicker while we check for actual check-ins)
          if (!hasQueue) {
            _shouldShowHistoryView = true;
          }
        });
        print('ExplorerCheckIn: SET _isInQueue to $hasQueue, _shouldShowHistoryView to ${!hasQueue}, _isSwipeDownAnimating to false');
        
        // Check for existing check-ins in background to confirm history view and load sites
        if (!hasQueue) {
          _checkInService.getUserCheckIns().then((userCheckIns) async {
            if (mounted && userCheckIns.isNotEmpty) {
              // Load the actual checked-in sites to prevent KNOCK, KNOCK flicker
              final siteService = SiteService();
              final allSites = await siteService.getSites();
              final checkedInSites = <Site>[];
              
              for (final siteId in userCheckIns.keys) {
                try {
                  final site = allSites.firstWhere((s) => s.id == siteId);
                  checkedInSites.add(site);
                } catch (e) {
                  print('ExplorerCheckIn: Site not found for ID: $siteId');
                }
              }
              
              if (mounted) {
                setState(() {
                  _shouldShowHistoryView = userCheckIns.isNotEmpty;
                  _checkedInSites = checkedInSites; // Set immediately to prevent flicker
                  _userCheckIns = userCheckIns;
                });
                print('ExplorerCheckIn: Updated _shouldShowHistoryView to ${userCheckIns.isNotEmpty}, loaded ${checkedInSites.length} sites');
              }
            }
          });
        }
      }
    } catch (e) {
      print('Error loading cached queue state: $e');
      // Fallback to false (NON-QUEUE mode)
      if (mounted) {
        setState(() {
          _isInQueue = false;
          _isLoading = false; // Show UI even on error
        });
        print('ExplorerCheckIn: SET _isInQueue to false due to error, _isLoading to false');
      }
    }
  }

  /// Check if user is actually in the queue at this site
  Future<void> _checkQueueStatus() async {
    try {
      final user = _auth.currentUser;
      if (user == null) {
        _isInQueue = false;
        return;
      }

      final queueDoc = await _firestore
          .collection('sites')
          .doc(widget.site.id)
          .collection('checkInQueue')
          .doc(user.uid)
          .get();

      if (mounted) {
        setState(() {
          _isInQueue = queueDoc.exists;
        });
        
        // Save queue state for next time (eliminates double-load flicker)
        _checkInService.setLastQueueState(widget.site.id, queueDoc.exists, isUserSpecific: true);
      }
      print('ExplorerCheckIn: User is in queue at ${widget.site.id}: $_isInQueue (queueDoc.exists: ${queueDoc.exists})');
    } catch (e) {
      print('Error checking queue status: $e');
      if (mounted) {
        setState(() {
          _isInQueue = false;
        });
        
        // Save fallback state
        _checkInService.setLastQueueState(widget.site.id, false, isUserSpecific: true);
      }
    }
  }

  /// Get the site name for the current "I'M HERE" location
  /// Uses the same logic as group chat to prioritize I'M HERE AGAIN site or most recent check-in
  String _getCurrentHereSiteName() {
    // Use BadgeManager's group chat logic for consistent site name selection
    return _badgeManager.getGroupChatLocation();
  }

  /// Load the site name for the current "I'M HERE" location
  Future<void> _loadCurrentHereSiteName() async {
    if (_currentHereLocation != null) {
      try {
        final siteDoc = await _firestore
            .collection('sites')
            .doc(_currentHereLocation!)
            .get();
        
        if (siteDoc.exists) {
          final siteData = siteDoc.data() as Map<String, dynamic>;
          if (mounted) {
            setState(() {
              _currentHereSiteName = siteData['siteName'] as String?;
            });
          }
          print('ExplorerCheckIn: Loaded current here site name: $_currentHereSiteName');
        }
      } catch (e) {
        print('Error loading current here site name: $e');
      }
    }
  }

  Future<void> _loadFirstCheckedInSite() async {
    try {
      // Load from SharedPreferences first
      final persistentFirstSiteId = await _checkInService.getFirstCheckedInSiteId();
      
      if (persistentFirstSiteId != null) {
        if (mounted) {
          setState(() {
            _firstCheckedInSiteId = persistentFirstSiteId;
          });
        }
        return;
      }

      // If not in SharedPreferences, check Firestore and set it
      final user = _auth.currentUser;
      if (user != null) {
        // Wait for authentication to be ready
        await _waitForAuthReady();
        
        final earliestCheckIn = await _firestore
            .collection('checkIns')
            .where('explorerId', isEqualTo: user.uid)
            .where('isAppUser', isEqualTo: true)
            .orderBy('sequence')
            .limit(1)
            .get();

        if (earliestCheckIn.docs.isNotEmpty) {
          final data = earliestCheckIn.docs.first.data();
          final siteId = data['siteId'] as String;
          
          // Set in SharedPreferences for persistence
          await _checkInService.setFirstCheckedInSiteId(siteId);
          
          if (mounted) {
            setState(() {
              _firstCheckedInSiteId = siteId;
            });
          }
        }
      }
    } catch (e) {
      print('Error loading first checked-in site: $e');
    }
  }

  Future<void> _savePartySize(int size) async {
    // Update the UI state immediately for responsive user experience
    setState(() {
      _partySize = size;
    });
    
    try {
      final user = _auth.currentUser;
      if (user != null) {
        // Update user profile in background
        await _firestore
            .collection('users')
            .doc(user.uid)
            .update({'partySize': size});
        
        // Also update the check-in queue document if user is currently "here"
        final currentHereLocation = await _checkInService.getCurrentHereLocation();
        if (currentHereLocation == widget.site.id) {
          await _firestore
              .collection('sites')
              .doc(widget.site.id)
              .collection('checkInQueue')
              .doc(user.uid)
              .update({'partySize': size});
          print('DEBUG: Updated check-in queue partySize to $size for user ${user.uid}');
        }
        
        // Mark that the user has been prompted for party size
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('party_size_prompted_${user.uid}', true);
        print('DEBUG: Marked party size as prompted for user ${user.uid}');
      }
    } catch (e) {
      print('Error saving party size: $e');
      // If there's an error, we could optionally revert the UI state
      // but for now we'll keep the optimistic update
    }
  }

  void _listenForVolunteers() async {
    try {
      // Use the site where the user is currently "I'M HERE" for volunteer listing
      // If user is not "I'M HERE" anywhere, use the site they're viewing
      final siteIdForVolunteers = _currentHereLocation ?? widget.site.id;
      
      // Use cached volunteers data to reduce listener creation
      final volunteers = await _cacheService.getCachedVolunteers(
        siteId: siteIdForVolunteers,
        firestore: _firestore,
        onUpdate: (updatedVolunteers) {
          if (mounted) {
            setState(() {
              _volunteers = updatedVolunteers.where((volunteer) => 
                volunteer['userId'] != _auth.currentUser?.uid
              ).toList();
              _isLoading = false;
            });
          }
        },
      );
      
      // Set initial data
      if (mounted) {
        setState(() {
          _volunteers = volunteers.where((volunteer) => 
            volunteer['userId'] != _auth.currentUser?.uid
          ).toList();
          _isLoading = false;
        });
      }
    } catch (error) {
      print('Error loading volunteers: $error');
      
      // Handle authentication errors specifically
      if (error.toString().contains('UNAUTHENTICATED') || 
          error.toString().contains('INVALID_REFRESH_TOKEN')) {
        print('ExplorerCheckInScreen: Authentication error in volunteer loading');
        // Don't throw - let the auth wrapper handle sign out
      }
      
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  void _listenForCheckInStatus() async {
    // Listen for check-in completion
    final user = _auth.currentUser;
    if (user == null) return;

    try {
      // Use cached check-in status with real-time updates
      await _cacheService.getCachedCheckInStatus(
        userId: user.uid,
        siteId: widget.site.id,
        firestore: _firestore,
        onUpdate: (exists) async {
          if (exists) {
            // User is still in queue - fetch timestamp if needed
            final doc = await _firestore
                .collection('sites')
                .doc(widget.site.id)
                .collection('checkInQueue')
                .doc(user.uid)
                .get();
            
            if (doc.exists) {
              final data = doc.data() as Map<String, dynamic>;
              if (mounted) {
                setState(() {
                  _explorerTimestamp = data['timestamp'];
                  _isInQueue = true; // User is confirmed to be in queue
                  _wasInQueuePreviously = true; // Mark that user was in queue
                });
                
                // Save queue state
                _checkInService.setLastQueueState(widget.site.id, true, isUserSpecific: true);
              }
            }
          } else if (mounted) {
            // User is NOT in queue - this could be:
            // 1. Initial load where user was never in queue (_wasInQueuePreviously = false)
            // 2. User was checked in by volunteer (_wasInQueuePreviously = true)
            
            // Only process as check-in completion if there was an actual transition
            final wasActuallyCheckedIn = _wasInQueuePreviously;
            
            if (wasActuallyCheckedIn) {
              print('Explorer removed from check-in queue, staying on explorer screen');
              
              // Clear the explorer's "here" location so the site reappears in their sites list
              await _checkInService.setCurrentHereLocation(null);
              
              // Set first checked-in site if not already set (persistent)
              if (_firstCheckedInSiteId == null) {
                await _checkInService.setFirstCheckedInSiteId(widget.site.id);
                _firstCheckedInSiteId = widget.site.id;
              }
              
              // Start the swipe down animation and then set checked-in state
              setState(() {
                _isSwipeDownAnimating = true;
                _isCheckedInToImHereSiteId = true;
                _lastCheckedInSiteId = widget.site.id;
                _hasShownCheckInAnimation = false; // Reset for the new check-in animation
              });
              
              // Animation completion is now handled by the SwipeDownAnimation callback
              // This provides more reliable timing than a fixed delay
              
              // Stay on the explorer screen and refresh the check-in history
              // This will show the newly completed check-in in the history section
              _loadExplorerCheckIns();
              
              // Show a success message to indicate the check-in was completed (only once)
              if (!_hasShownCheckInMessage) {
                _hasShownCheckInMessage = true;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('SUCCESSFULLY CHECKED IN AT ${widget.site.siteName.toUpperCase()}!'),
                    backgroundColor: Colors.green,
                    duration: const Duration(seconds: 3),
                  ),
                );
              }
            }
            
            // Always update queue status and save state (whether transition or not)
            setState(() {
              _isInQueue = false;
              _wasInQueuePreviously = false; // Reset for next time
            });
            
            // Save queue state
            _checkInService.setLastQueueState(widget.site.id, false, isUserSpecific: true);
          }
        },
      );
    } catch (error) {
      print('Error listening for check-in status: $error');
      
      // Handle authentication errors specifically
      if (error.toString().contains('UNAUTHENTICATED') || 
          error.toString().contains('INVALID_REFRESH_TOKEN')) {
        print('ExplorerCheckInScreen: Authentication error in check-in status listener');
        // Don't throw - let the auth wrapper handle sign out
      }
    }
  }

  void _startTimer() {
    // Update the UI every 30 seconds to refresh waiting times
    _timer = Timer.periodic(const Duration(seconds: 30), (timer) {
      if (mounted) {
        setState(() {
          // This will trigger a rebuild to update waiting times
        });
      }
    });
  }

  void _startCheckInRefreshTimer() {
    // Refresh check-in data every 15 seconds to catch any missed updates
    // This is especially important when Firestore listeners fail due to missing indexes
    _checkInRefreshTimer = Timer.periodic(const Duration(seconds: 15), (timer) {
      if (mounted) {
        print('ExplorerCheckInScreen: Periodic check-in refresh triggered');
        _refreshCheckInData();
      }
    });
  }

  /// Load check-in details from multiple sources (extracted from _loadUserCheckIns)
  Future<void> _loadCheckInDetails(Map<String, Map<String, dynamic>> checkInDetails, Map<String, int> userCheckIns) async {
    try {
      // 1. Load volunteer check-in details (when current user was the volunteer)
      final volunteerQuery = await _firestore
          .collection('volunteerCheckIn')
          .where('volunteerId', isEqualTo: _auth.currentUser?.uid)
          .get();

      for (var doc in volunteerQuery.docs) {
        final data = doc.data();
        final siteId = data['siteId'] as String;
        
        checkInDetails[siteId] = {
          'volunteerId': data['volunteerId'],
          'volunteerGreetingName': data['volunteerGreetingName'],
          'volunteerRandomColor': data['volunteerRandomColor'],
          'timestamp': data['timestamp'],
          'source': 'volunteerCheckIn',
        };
        print('ExplorerCheckInScreen: Site $siteId check-in detail: volunteerColor = ${data['volunteerRandomColor']}, source = volunteerCheckIn');
      }

      // 2. Load explorer check-in details (when current user was the explorer)
      final explorerQuery = await _firestore
          .collection('checkIns')
          .where('explorerId', isEqualTo: _auth.currentUser?.uid)
          .where('isAppUser', isEqualTo: true)
          .get();

      for (var doc in explorerQuery.docs) {
        final data = doc.data();
        final siteId = data['siteId'] as String;
        
        // Only add if we don't already have details for this site
        if (!checkInDetails.containsKey(siteId)) {
          checkInDetails[siteId] = {
            'volunteerId': data['volunteerId'],
            'volunteerGreetingName': data['volunteerGreetingName'],
            'volunteerRandomColor': data['volunteerRandomColor'],
            'timestamp': data['timestamp'],
            'source': 'checkIns',
          };
          print('ExplorerCheckInScreen: Site $siteId check-in detail: volunteerColor = ${data['volunteerRandomColor']}, source = checkIns');
        }
      }

      // 3. Load phone-based check-in details for converted users
      final user = _auth.currentUser;
      if (user != null) {
        final userDoc = await _firestore.collection('users').doc(user.uid).get();
        if (userDoc.exists) {
          final userData = userDoc.data() as Map<String, dynamic>;
          final phoneNumber = userData['phoneNumber'] as String?;
          final convertedFromNonApp = userData['convertedFromNonApp'] as bool? ?? false;

          if (convertedFromNonApp && phoneNumber != null) {
            final phoneFormats = <String>[];
            phoneFormats.add(phoneNumber);
            
            final digitsOnly = phoneNumber.replaceAll(RegExp(r'[^\d]'), '');
            if (digitsOnly.length >= 10) {
              phoneFormats.add(digitsOnly.substring(digitsOnly.length - 10));
            }
            if (digitsOnly.length == 11) {
              phoneFormats.add(digitsOnly);
            }

            for (final phoneFormat in phoneFormats) {
              final phoneQuery = await _firestore
                  .collection('checkIns')
                  .where('explorerId', isEqualTo: phoneFormat)
                  .where('isAppUser', isEqualTo: false)
                  .get();

              for (var doc in phoneQuery.docs) {
                final data = doc.data();
                final siteId = data['siteId'] as String;
                
                if (!checkInDetails.containsKey(siteId) && userCheckIns.containsKey(siteId)) {
                  String? volunteerColor = data['volunteerRandomColor'] as String?;
                  final volunteerId = data['volunteerId'] as String?;
                  
                  if (volunteerColor == null && volunteerId != null) {
                    try {
                      final volunteerDoc = await _firestore.collection('users').doc(volunteerId).get();
                      if (volunteerDoc.exists) {
                        final volunteerData = volunteerDoc.data() as Map<String, dynamic>;
                        volunteerColor = volunteerData['randomColor'] as String?;
                      }
                    } catch (e) {
                      print('ExplorerCheckInScreen: Error fetching volunteer color: $e');
                    }
                  }
                  
                  checkInDetails[siteId] = {
                    'volunteerId': volunteerId,
                    'volunteerGreetingName': data['volunteerGreetingName'],
                    'volunteerRandomColor': volunteerColor,
                    'timestamp': data['timestamp'],
                    'source': 'phoneCheckIns',
                  };
                  print('ExplorerCheckInScreen: Site $siteId check-in detail: volunteerColor = $volunteerColor, source = phoneCheckIns');
                }
              }
            }
          }
        }
      }
    } catch (e) {
      print('ExplorerCheckInScreen: Error loading check-in details: $e');
    }
  }

  /// Robust refresh method that uses the working CheckInService
  Future<void> _refreshCheckInData() async {
    try {
      print('ExplorerCheckInScreen: Refreshing check-in data...');
      
      // Use the working CheckInService method instead of the failing Firestore listener
      final userCheckIns = await _checkInService.getUserCheckIns();
      
      if (userCheckIns.isNotEmpty) {
        // Get all sites to convert site IDs to Site objects
        final siteService = SiteService();
        final allSites = await siteService.getSites();
        
        // Convert site IDs to Site objects
        final checkedInSites = <Site>[];
        for (final siteId in userCheckIns.keys) {
          try {
            final site = allSites.firstWhere((s) => s.id == siteId);
            checkedInSites.add(site);
          } catch (e) {
            print('ExplorerCheckInScreen: Site not found for ID: $siteId');
          }
        }
        
        // Get check-in timestamps for proper sorting
        final checkInTimestamps = await _getCheckInTimestamps();
        
        // Sort sites by check-in timestamp (most recent first, oldest last)
        checkedInSites.sort((a, b) {
          final timestampA = checkInTimestamps[a.id];
          final timestampB = checkInTimestamps[b.id];
          
          // If both have timestamps, sort by timestamp (most recent first)
          if (timestampA != null && timestampB != null) {
            return timestampB.compareTo(timestampA);
          }
          
          // If only one has timestamp, prioritize it
          if (timestampA != null) return -1;
          if (timestampB != null) return 1;
          
          // If neither has timestamp, maintain current order
          return 0;
        });
        
        // Get detailed check-in info using the same logic as _loadUserCheckIns
        final checkInDetails = <String, Map<String, dynamic>>{};
        await _loadCheckInDetails(checkInDetails, userCheckIns);
        
        // Update UI if there are changes
        if (mounted) {
          final hasChanges = _checkedInSites.length != checkedInSites.length ||
                           _userCheckIns.length != userCheckIns.length;
          
          if (hasChanges) {
            setState(() {
              _userCheckIns = userCheckIns;
              _checkedInSites = checkedInSites;
              _checkInTimestamps = checkInTimestamps;
              _checkInDetails = checkInDetails;
            });
            print('ExplorerCheckInScreen: Check-in data refreshed - ${checkedInSites.length} sites');
          } else {
            print('ExplorerCheckInScreen: No changes detected in check-in data');
          }
        }
      } else {
        if (mounted && _checkedInSites.isNotEmpty) {
          setState(() {
            _checkedInSites = [];
            _userCheckIns = {};
            _checkInTimestamps = {};
            _checkInDetails = {};
          });
          print('ExplorerCheckInScreen: Cleared check-in data - no check-ins found');
        }
      }
    } catch (e) {
      print('ExplorerCheckInScreen: Error refreshing check-in data: $e');
    }
  }

  void _loadExplorerCheckIns() {
    // Load both explorer and volunteer check-in history
    final explorerStream = _firestore
        .collection('checkIns')
        .where('explorerId', isEqualTo: _auth.currentUser?.uid)
        .where('isAppUser', isEqualTo: true)
        .orderBy('sequence')
        .snapshots();
    
    final volunteerStream = _firestore
        .collection('volunteerCheckIn')
        .where('volunteerId', isEqualTo: _auth.currentUser?.uid)
        .orderBy('timestamp', descending: false)
        .snapshots();
    
    try {
      // Use a simpler approach - listen to both streams separately
      // First, listen to explorer check-ins (CRITICAL for animation timing - bypass optimization delays)
      print('ExplorerCheckIn: Creating DIRECT listener for immediate animation response');
      explorerStream.listen(
        (snapshot) => _handleExplorerCheckIns(snapshot),
        onError: (error) => print('Error loading explorer check-ins: $error'),
      );
      
      // Then, listen to volunteer check-ins (also bypass delays for immediate response)
      print('ExplorerCheckIn: Creating DIRECT listener for volunteer check-ins');
      volunteerStream.listen(
        (snapshot) => _handleVolunteerCheckIns(snapshot),
        onError: (error) => print('Error loading volunteer check-ins: $error'),
      );
    } catch (e) {
      print('Error creating Firestore listeners: $e');
    }
  }

  void _handleExplorerCheckIns(QuerySnapshot snapshot) async {
    await _processCheckIns(snapshot.docs, 'explorer');
  }

  void _handleVolunteerCheckIns(QuerySnapshot snapshot) async {
    await _processCheckIns(snapshot.docs, 'volunteer');
  }

  Future<void> _processCheckIns(List<QueryDocumentSnapshot> docs, String type) async {
    final checkIns = <String, int>{};
    final siteIds = <String>[];
    final checkInDetails = <String, Map<String, dynamic>>{};
    
    // Get existing data to merge with
    checkIns.addAll(_userCheckIns);
    checkInDetails.addAll(_checkInDetails);
    
    for (var doc in docs) {
      final data = doc.data() as Map<String, dynamic>;
      final siteId = data['siteId'] as String;
      
      // Handle both explorer and volunteer check-ins
      int sequence;
      if (data.containsKey('sequence')) {
        // Explorer check-in
        sequence = data['sequence'] as int;
      } else {
        // Volunteer check-in - use timestamp-based sequence
        final timestamp = data['timestamp'] as Timestamp;
        sequence = timestamp.seconds;
      }
      
      // Only add if we haven't seen this site before, or if this is an earlier sequence
      if (!checkIns.containsKey(siteId) || sequence < checkIns[siteId]!) {
        checkIns[siteId] = sequence;
        if (!siteIds.contains(siteId)) {
          siteIds.add(siteId);
        }
        // Store detailed check-in information
        checkInDetails[siteId] = {
          'volunteerId': data['volunteerId'] ?? data['explorerId'],
          'volunteerGreetingName': data['volunteerGreetingName'] ?? data['explorerGreetingName'],
          'volunteerRandomColor': data['volunteerRandomColor'] ?? data['explorerRandomColor'],
          'timestamp': data['timestamp'],
          'sequence': sequence,
        };
        
      }
    }
    
    // Get site details for checked-in sites
    final sites = <Site>[];
    for (final siteId in checkIns.keys) {
      try {
        final siteDoc = await _firestore.collection('sites').doc(siteId).get();
        if (siteDoc.exists) {
          final site = Site.fromFirestore(siteDoc);
          
          // Calculate distance and bearing if we have user position
          if (_userPosition != null) {
            final distance = _locationService.calculateDistance(
              _userPosition!.latitude,
              _userPosition!.longitude,
              site.coordinates.latitude,
              site.coordinates.longitude,
            );
            final bearing = _locationService.calculateBearing(
              _userPosition!.latitude,
              _userPosition!.longitude,
              site.coordinates.latitude,
              site.coordinates.longitude,
            );
            
            site.distanceFromUser = distance;
            site.bearingFromUser = bearing;
          }
          
          sites.add(site);
        }
      } catch (e) {
        print('Error loading site $siteId: $e');
      }
    }
    
    // Sort sites by check-in timestamp (most recent first)
    sites.sort((a, b) {
      final timestampA = checkInDetails[a.id]?['timestamp'] as Timestamp?;
      final timestampB = checkInDetails[b.id]?['timestamp'] as Timestamp?;
      
      if (timestampA == null && timestampB == null) return 0;
      if (timestampA == null) return 1;
      if (timestampB == null) return -1;
      
      return timestampB.compareTo(timestampA); // Most recent first
    });
    
    // Extract timestamps from checkInDetails for consistency
    final timestamps = <String, DateTime>{};
    for (final entry in checkInDetails.entries) {
      final timestamp = entry.value['timestamp'] as Timestamp?;
      if (timestamp != null) {
        timestamps[entry.key] = timestamp.toDate();
      }
    }
    
    if (mounted) {
      setState(() {
        // Update with all check-ins (both explorer and volunteer)
        _userCheckIns = checkIns;
        _checkedInSites = sites;
        _checkInTimestamps = timestamps;
        _checkInDetails = checkInDetails;
      });
    }
  }

  String _getExplorerWaitingTime() {
    return _formatTimestamp(_explorerTimestamp);
  }

  /// Format check-in time in the same style as open times (e.g., "1:12P")
  String _formatCheckInTime(dynamic timestamp) {
    if (timestamp == null) return 'UNKNOWN TIME';
    
    DateTime dateTime;
    if (timestamp is Timestamp) {
      dateTime = timestamp.toDate();
    } else if (timestamp is DateTime) {
      dateTime = timestamp;
    } else {
      return 'UNKNOWN TIME';
    }
    
    final hour = dateTime.hour;
    final minute = dateTime.minute;
    
    // Format hour
    String hourFormatted;
    if (hour == 0) {
      hourFormatted = '12';
    } else if (hour < 12) {
      hourFormatted = hour.toString();
    } else if (hour == 12) {
      hourFormatted = '12';
    } else {
      hourFormatted = (hour - 12).toString();
    }
    
    // Format minute with leading zero if needed
    final minuteFormatted = minute.toString().padLeft(2, '0');
    
    // Determine AM/PM
    final period = hour < 12 ? 'A' : 'P';
    
    return '$hourFormatted:$minuteFormatted$period';
  }

  /// Convert hex color to color name
  String _getColorName(String hexColor) {
    // Remove # if present and normalize
    String normalizedHex = hexColor.replaceAll('#', '').toUpperCase();
    
    // Map of hex colors to color names based on the color palette
    const colorMap = {
      'FF00FF': 'MAGENTA',
      '00FFFF': 'CYAN', 
      'FFFF00': 'YELLOW',
      'FF0000': 'RED',
      '00FF00': 'GREEN',
      '0000FF': 'BLUE',
      'FF8000': 'ORANGE',
      '8000FF': 'PURPLE',
      'FF0080': 'PINK',
      '80FF00': 'LIME',
    };
    
    return colorMap[normalizedHex] ?? 'UNKNOWN';
  }

  String _formatTimestamp(dynamic timestamp) {
    if (timestamp == null) return 'UNKNOWN TIME';
    
    DateTime dateTime;
    if (timestamp is Timestamp) {
      dateTime = timestamp.toDate();
    } else if (timestamp is DateTime) {
      dateTime = timestamp;
    } else {
      return 'UNKNOWN TIME';
    }
    
    final now = DateTime.now();
    final difference = now.difference(dateTime);
    
    // Always show in minutes
    final totalMinutes = difference.inMinutes;
    return '${totalMinutes}m';
  }

  /// Compass rose widget using image asset for waiting cards
  Widget _buildStandardCompassRose(double bearing, Color color, double size) {
    return Transform.rotate(
      angle: bearing * (math.pi / 180),
      child: Container(
        width: size,
        height: size,
        child: ColorFiltered(
          colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
          child: Image.asset(
            'assets/compassrose.png',
            width: size,
            height: size,
            fit: BoxFit.contain,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget bodyContent = SafeArea(
      child: Column(
        children: [
            // Fixed Header with salutation
            Container(
              color: _userBackgroundColor,
              padding: const EdgeInsets.all(16.0),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          'OPENED (${_badgeManager.starRatingBadgeCount})',
                          style: TextStyle(
                            fontSize: 36,
                            fontWeight: FontWeight.w900,
                            color: _userTextColor,
                            letterSpacing: -1,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: _showSettings,
                        icon: Icon(
                          Icons.settings,
                          color: _userTextColor,
                          size: 28,
                        ),
                        tooltip: 'SETTINGS',
                        padding: const EdgeInsets.all(4),
                        constraints: const BoxConstraints(),
                      ),
                    ],
                  ),
                  if (_explorerGreetingName != null && _explorerGreetingName!.isNotEmpty)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Show time-based greeting when viewing history (assignedColor is default '#000000' or after successful check-in)
                              // Show site welcome when currently at the site
                              // Priority: Queue mode overrides history view
                              // Don't show history view during swipe down animation
                              (!_isInQueue && _shouldShowHistoryView && !_isSwipeDownAnimating)
                                  ? _partySize != null
                                      ? RichText(
                                          text: TextSpan(
                                            children: [
                                              TextSpan(
                                                text: 'GOOD ${_getTimeBasedGreeting()}, ${_explorerGreetingName?.toUpperCase()} ',
                                                style: TextStyle(
                                                  fontSize: 18,
                                                  fontWeight: FontWeight.w700,
                                                  color: _userTextColor,
                                                  letterSpacing: 0.5,
                                                ),
                                              ),
                                              WidgetSpan(
                                                child: GestureDetector(
                                                  onTap: _showPartySizeModal,
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                                                    child: Icon(
                                                      Icons.edit,
                                                      size: 20,
                                                      color: _userTextColor,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        )
                                      : RichText(
                                          text: TextSpan(
                                            text: 'GOOD ${_getTimeBasedGreeting()}, ${_explorerGreetingName?.toUpperCase()}',
                                            style: TextStyle(
                                              fontSize: 18,
                                              fontWeight: FontWeight.w700,
                                              color: _userTextColor,
                                              letterSpacing: 0.5,
                                            ),
                                          ),
                                        )
                                  : _partySize != null
                                      ? RichText(
                                          text: TextSpan(
                                            children: [
                                              TextSpan(
                                                text: 'WELCOME TO ${widget.site.siteName.toUpperCase()}, ${_explorerGreetingName?.toUpperCase()} ',
                                                style: TextStyle(
                                                  fontSize: 20,
                                                  fontWeight: FontWeight.w700,
                                                  color: _userTextColor,
                                                  letterSpacing: 0.5,
                                                ),
                                              ),
                                              WidgetSpan(
                                                child: GestureDetector(
                                                  onTap: _showPartySizeModal,
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                                                    child: Icon(
                                                      Icons.edit,
                                                      size: 20,
                                                      color: _userTextColor,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        )
                                      : RichText(
                                          text: TextSpan(
                                            text: 'WELCOME TO ${widget.site.siteName.toUpperCase()}, ${_explorerGreetingName?.toUpperCase()}',
                                            style: TextStyle(
                                              fontSize: 20,
                                              fontWeight: FontWeight.w700,
                                              color: _userTextColor,
                                              letterSpacing: 0.5,
                                            ),
                                          ),
                                        ),
                            ],
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            // Scrollable content below the salutation
            Expanded(
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(24.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Debug: Always show current state
                      // In history view only, show ratings section first, then volunteers section
                      // Priority: Queue mode overrides history view
                      // Show history view immediately when appropriate (no animation delays)
                      if (!_isInQueue && _shouldShowHistoryView) ...[ 
                        // Add instructional text and check-in history list first in no-I'm-here state
                        if (_checkedInSites.isNotEmpty) ...[
                          // Debug: Check if we're in the right condition
                          RichText(
                            textAlign: TextAlign.center,
                            text: TextSpan(
                              text: 'DID YOU LIKE THIS SITE? PLEASE PROVIDE A STAR RATING IN EACH CARD AFTER VISITING.',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: _userTextColor,
                                letterSpacing: 0.3,
                              ),
                            ),
                            overflow: TextOverflow.visible,
                            maxLines: 4,
                          ),
                          const SizedBox(height: 16),
                          ...(_checkedInSites.map((site) {
                            final checkInNumber = _userCheckIns[site.id];
                            final hasDistanceInfo = site.distanceFromUser != null && site.bearingFromUser != null;
                            final checkInDetail = _checkInDetails[site.id];
                            final volunteerName = checkInDetail?['volunteerGreetingName'] as String?;
                            final volunteerColor = checkInDetail?['volunteerRandomColor'] as String?;
                            final checkInTimestamp = checkInDetail?['timestamp'];
                            
                            // Debug logging for volunteer color
                            if (checkInDetail != null) {
                              print('ExplorerCheckInScreen: Site ${site.id} check-in detail: volunteerColor = $volunteerColor, source = ${checkInDetail['source']}');
                            }
                            
                            
                            // Check if this is the newly checked-in site AND animation hasn't been shown yet
                            final isNewlyCheckedIn = _lastCheckedInSiteId == site.id && !_hasShownCheckInAnimation;
                            
                            Widget siteWidget = Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Distance and direction indicator (same as Sites screen)
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    // Distance and direction indicator (left side)
                                    if (hasDistanceInfo)
                                      Row(
                                        children: [
                                          RichText(
                                            text: TextSpan(
                                              text: _locationService.formatDistance(site.distanceFromUser!),
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                                color: _userTextColor,
                                                letterSpacing: 0.3,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Transform.rotate(
                                            angle: (site.bearingFromUser! - 90) * math.pi / 180, // Adjust for arrow direction
                                            child: Icon(
                                              Icons.arrow_forward,
                                              color: _userTextColor,
                                              size: 24,
                                            ),
                                          ),
                                        ],
                                      )
                                    else
                                      const SizedBox.shrink(),
                                    // Check-in time with volunteer color highlight (same position as open times on sites screen)
                                    if (checkInTimestamp != null)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: Colors.transparent,
                                        ),
                                        child: RichText(
                                          text: TextSpan(
                                            children: [
                                              TextSpan(
                                                text: 'CHECKED IN ',
                                                style: TextStyle(
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.w700,
                                                  color: _userTextColor,
                                                ),
                                              ),
                                              TextSpan(
                                                text: _formatCheckInTime(checkInTimestamp),
                                                style: TextStyle(
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.w700,
                                                  color: volunteerColor != null ? (() {
                                                    try {
                                                      final backgroundColor = UserColorService.hexToColor(volunteerColor);
                                                      // Use proper contrast color based on background lightness
                                                      return UserColorService.getContrastTextColor(backgroundColor);
                                                    } catch (e) {
                                                      return Colors.white; // Fallback to white for red background
                                                    }
                                                  })() : _userTextColor,
                                                  backgroundColor: volunteerColor != null ? (() {
                                                    try {
                                                      return UserColorService.hexToColor(volunteerColor);
                                                    } catch (e) {
                                                      return Colors.red; // Use red to make it obvious there's an issue
                                                    }
                                                  })() : null,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                
                                // Site card with buttons (same as sites screen)
                                Container(
                                  width: double.infinity,
                                  margin: const EdgeInsets.only(bottom: 16),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    border: Border.all(color: Colors.black, width: 2),
                                  ),
                                  padding: const EdgeInsets.all(16.0),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      // Site name
                                      Text(
                                        site.siteName.toUpperCase(),
                                        style: TextStyle(
                                          fontSize: _siteTitleFontSize,
                                          fontWeight: _siteTitleFontWeight,
                                          color: Colors.black,
                                          letterSpacing: -1,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      // Star rating
                                      _buildStarRating(site.id),
                                      const SizedBox(height: 16),
                                      // I'M HERE AGAIN button
                                      _buildImHereAgainButton(site),
                                      const SizedBox(height: 8),
                                      // Action buttons (same as sites screen)
                                      _buildActionButton(
                                        'ABOUT',
                                        Colors.white,
                                        Colors.black,
                                        Colors.black,
                                        onPressed: () => _onMoreInfo(site),
                                      ),
                                      const SizedBox(height: 8),
                                      _buildActionButton(
                                        'NAVIGATE TO',
                                        Colors.white,
                                        Colors.black,
                                        Colors.black,
                                        onPressed: () => _onNavigateToSite(site),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            );
                            
                            // Wrap newly checked-in site with swipe-in animation (from left, like coming from SITES tab)
                            if (isNewlyCheckedIn) {
                              // Set the flag immediately to prevent animation from retriggering on rebuilds
                              if (!_hasShownCheckInAnimation) {
                                WidgetsBinding.instance.addPostFrameCallback((_) {
                                  if (mounted) {
                                    setState(() {
                                      _hasShownCheckInAnimation = true;
                                    });
                                  }
                                });
                              }
                              
                              return SwipeInFromLeftAnimation(
                                child: siteWidget,
                                onAnimationComplete: () {
                                  // Clear the newly checked-in flag after animation completes
                                  if (mounted) {
                                    setState(() {
                                      _lastCheckedInSiteId = null;
                                    });
                                  }
                                },
                              );
                            }
                            
                            return siteWidget;
                          }).toList()),
                          const SizedBox(height: 24),
                        ],
                        
                        // Then show the volunteers section with updated text for no-I'm-here state
                        RichText(
                          textAlign: TextAlign.center,
                          text: TextSpan(
                            text: _volunteers.length > 1 
                              ? 'WHO\'S AT ${_getCurrentHereSiteName().toUpperCase()} FROM DOORS OPEN? PLEASE SEE LIST BELOW (COUNT ${_volunteers.length})'
                              : 'WHO\'S AT ${_getCurrentHereSiteName().toUpperCase()} FROM DOORS OPEN? PLEASE SEE LIST BELOW',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: _userTextColor,
                              letterSpacing: 0.3,
                            ),
                          ),
                          overflow: TextOverflow.visible,
                          maxLines: 4,
                        ),
                      ] else ...[ 
                        // In waiting state, show the original order: instruction text first, then volunteers
                        RichText(
                          textAlign: TextAlign.center,
                          text: TextSpan(
                            text: _volunteers.length > 1 
                              ? 'KNOCK, KNOCK, WHO\'S AT ${_getCurrentHereSiteName().toUpperCase()} FROM DOORS OPEN TO GREET YOU AND CHECK YOU IN? PLEASE SEE LIST BELOW (COUNT ${_volunteers.length})'
                              : 'KNOCK, KNOCK, WHO\'S AT ${_getCurrentHereSiteName().toUpperCase()} FROM DOORS OPEN TO GREET YOU AND CHECK YOU IN? PLEASE SEE LIST BELOW',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: _userTextColor,
                              letterSpacing: 0.3,
                            ),
                          ),
                          overflow: TextOverflow.visible,
                          maxLines: 4,
                        ),
                      ],
                      const SizedBox(height: 16),
                      
                      // Volunteers List (wrapped with animation if transitioning to no-I'm-here state)
                      _buildVolunteersList(),
                      
                      // In queue version, show CHECKED-IN cards second (after volunteers)
                      if (_isInQueue && _checkedInSites.isNotEmpty) ...[
                        const SizedBox(height: 24),
                        RichText(
                          textAlign: TextAlign.center,
                          text: TextSpan(
                            text: 'DID YOU LIKE THIS SITE? PLEASE PROVIDE A STAR RATING FOR EACH ONE AFTER VISITING.',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: _userTextColor,
                              letterSpacing: 0.3,
                            ),
                          ),
                          overflow: TextOverflow.visible,
                          maxLines: 4,
                        ),
                        const SizedBox(height: 16),
                        ...(_checkedInSites.map((site) {
                          final checkInNumber = _userCheckIns[site.id];
                          final hasDistanceInfo = site.distanceFromUser != null && site.bearingFromUser != null;
                          final checkInDetail = _checkInDetails[site.id];
                          final volunteerName = checkInDetail?['volunteerGreetingName'] as String?;
                          final volunteerColor = checkInDetail?['volunteerRandomColor'] as String?;
                          final checkInTimestamp = checkInDetail?['timestamp'];
                          
                          // Check if this is the newly checked-in site AND animation hasn't been shown yet
                          final isNewlyCheckedIn = _lastCheckedInSiteId == site.id && !_hasShownCheckInAnimation;
                          
                          Widget siteWidget = Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Distance and direction indicator (same as Sites screen)
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  // Distance and direction indicator (left side)
                                  if (hasDistanceInfo)
                                    Row(
                                      children: [
                                        RichText(
                                          text: TextSpan(
                                            text: _locationService.formatDistance(site.distanceFromUser!),
                                            style: TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w700,
                                              color: _userTextColor,
                                              letterSpacing: 0.3,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Transform.rotate(
                                          angle: (site.bearingFromUser! - 90) * math.pi / 180, // Adjust for arrow direction
                                          child: Icon(
                                            Icons.arrow_forward,
                                            color: _userTextColor,
                                            size: 24,
                                          ),
                                        ),
                                      ],
                                    )
                                  else
                                    const SizedBox.shrink(),
                                  // Check-in time with volunteer color highlight (same position as open times on sites screen)
                                  if (checkInTimestamp != null)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.transparent,
                                      ),
                                      child: RichText(
                                        text: TextSpan(
                                          children: [
                                            TextSpan(
                                              text: 'CHECKED IN ',
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                                color: _userTextColor,
                                              ),
                                            ),
                                            TextSpan(
                                              text: _formatCheckInTime(checkInTimestamp),
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                                color: volunteerColor != null ? (() {
                                                  try {
                                                    final backgroundColor = UserColorService.hexToColor(volunteerColor);
                                                    // Use proper contrast color based on background lightness
                                                    return UserColorService.getContrastTextColor(backgroundColor);
                                                  } catch (e) {
                                                    return Colors.white; // Fallback to white for red background
                                                  }
                                                })() : _userTextColor,
                                                backgroundColor: volunteerColor != null ? (() {
                                                  try {
                                                    return UserColorService.hexToColor(volunteerColor);
                                                  } catch (e) {
                                                    return Colors.red; // Use red to make it obvious there's an issue
                                                  }
                                                })() : null,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              
                              // Site card with buttons (same as sites screen)
                              Container(
                                width: double.infinity,
                                margin: const EdgeInsets.only(bottom: 16),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  border: Border.all(color: Colors.black, width: 2),
                                ),
                                padding: const EdgeInsets.all(16.0),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // Site name
                                    Text(
                                      site.siteName.toUpperCase(),
                                        style: TextStyle(
                                          fontSize: _siteTitleFontSize,
                                          fontWeight: _siteTitleFontWeight,
                                          color: Colors.black,
                                          letterSpacing: -1,
                                        ),
                                    ),
                                    const SizedBox(height: 16),
                                    
                                    // Star rating widget
                                    _buildStarRating(site.id),
                                    
                                    const SizedBox(height: 16),
                                    
                                    // I'M HERE AGAIN button
                                    _buildImHereAgainButton(site),
                                    const SizedBox(height: 8),
                                    // Action buttons (same as sites screen)
                                    _buildActionButton(
                                      'ABOUT',
                                      Colors.white,
                                      Colors.black,
                                      Colors.black,
                                      onPressed: () => _onMoreInfo(site),
                                    ),
                                    const SizedBox(height: 8),
                                    _buildActionButton(
                                      'NAVIGATE TO',
                                      Colors.white,
                                      Colors.black,
                                      Colors.black,
                                      onPressed: () => _onNavigateToSite(site),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          );
                          
                          // Apply animation if this is the newly checked-in site (from left, like coming from SITES tab)
                          if (isNewlyCheckedIn) {
                            // Set the flag immediately to prevent animation from retriggering on rebuilds
                            if (!_hasShownCheckInAnimation) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted) {
                                  setState(() {
                                    _hasShownCheckInAnimation = true;
                                  });
                                }
                              });
                            }
                            
                            return SwipeInFromLeftAnimation(
                              child: siteWidget,
                              onAnimationComplete: () {
                                setState(() {
                                  _lastCheckedInSiteId = null; // Clear the flag after animation
                                });
                              },
                            );
                          }
                          
                          return siteWidget;
                        }).toList()),
                      ],
                      
                      // DUPLICATE SECTION DISABLED: Checked-in cards should only appear in history view
                      // if (!_isCheckedInToImHereSiteId && _checkedInSites.isNotEmpty) ...[
                      if (false) ...[
                        const SizedBox(height: 24),
                        RichText(
                          textAlign: TextAlign.center,
                          text: TextSpan(
                            text: 'DID YOU LIKE THIS SITE? PLEASE PROVIDE A STAR RATING FOR EACH ONE AFTER VISITING.',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: _userTextColor,
                              letterSpacing: 0.3,
                            ),
                          ),
                          overflow: TextOverflow.visible,
                          maxLines: 4,
                        ),
                        const SizedBox(height: 16),
                        ...(_checkedInSites.map((site) {
                          final checkInNumber = _userCheckIns[site.id];
                          final hasDistanceInfo = site.distanceFromUser != null && site.bearingFromUser != null;
                          final checkInDetail = _checkInDetails[site.id];
                          final volunteerName = checkInDetail?['volunteerGreetingName'] as String?;
                          final volunteerColor = checkInDetail?['volunteerRandomColor'] as String?;
                          final checkInTimestamp = checkInDetail?['timestamp'];
                          
                          
                          // Check if this is the newly checked-in site
                          final isNewlyCheckedIn = _lastCheckedInSiteId == site.id;
                          
                          Widget siteWidget = Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Distance and direction indicator (same as Sites screen)
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  // Distance and direction indicator (left side)
                                  if (hasDistanceInfo)
                                    Row(
                                      children: [
                                        RichText(
                                          text: TextSpan(
                                            text: _locationService.formatDistance(site.distanceFromUser!),
                                            style: TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w700,
                                              color: _userTextColor,
                                              letterSpacing: 0.3,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Transform.rotate(
                                          angle: (site.bearingFromUser! - 90) * math.pi / 180, // Adjust for arrow direction
                                          child: Icon(
                                            Icons.arrow_forward,
                                            color: _userTextColor,
                                            size: 24,
                                          ),
                                        ),
                                      ],
                                    )
                                  else
                                    const SizedBox.shrink(),
                                  // Check-in time with volunteer color highlight (same position as open times on sites screen)
                                  if (checkInTimestamp != null)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.transparent,
                                      ),
                                      child: RichText(
                                        text: TextSpan(
                                          children: [
                                            TextSpan(
                                              text: 'CHECKED IN ',
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                                color: _userTextColor,
                                              ),
                                            ),
                                            TextSpan(
                                              text: _formatCheckInTime(checkInTimestamp),
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                                color: volunteerColor != null ? (() {
                                                  try {
                                                    final backgroundColor = UserColorService.hexToColor(volunteerColor);
                                                    // Use proper contrast color based on background lightness
                                                    return UserColorService.getContrastTextColor(backgroundColor);
                                                  } catch (e) {
                                                    return Colors.white; // Fallback to white for red background
                                                  }
                                                })() : _userTextColor,
                                                backgroundColor: volunteerColor != null ? (() {
                                                  try {
                                                    return UserColorService.hexToColor(volunteerColor);
                                                  } catch (e) {
                                                    return Colors.red; // Use red to make it obvious there's an issue
                                                  }
                                                })() : null,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              
                              // Site card with buttons (same as sites screen)
                              Container(
                                width: double.infinity,
                                margin: const EdgeInsets.only(bottom: 16),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  border: Border.all(color: Colors.black, width: 2),
                                ),
                                padding: const EdgeInsets.all(16.0),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // Site name
                                    Text(
                                      site.siteName.toUpperCase(),
                                        style: TextStyle(
                                          fontSize: _siteTitleFontSize,
                                          fontWeight: _siteTitleFontWeight,
                                          color: Colors.black,
                                          letterSpacing: -1,
                                        ),
                                    ),
                                    const SizedBox(height: 16),
                                    // Star rating
                                    _buildStarRating(site.id),
                                    const SizedBox(height: 16),
                                    // Action buttons (same as sites screen)
                                    _buildActionButton(
                                      'ABOUT',
                                      Colors.white,
                                      Colors.black,
                                      Colors.black,
                                      onPressed: () => _onMoreInfo(site),
                                    ),
                                    const SizedBox(height: 8),
                                    _buildActionButton(
                                      'NAVIGATE TO',
                                      Colors.white,
                                      Colors.black,
                                      Colors.black,
                                      onPressed: () => _onNavigateToSite(site),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          );
                          
                          // Wrap newly checked-in site with swipe-in animation (from left, like coming from SITES tab)
                          if (isNewlyCheckedIn) {
                            // Set the flag immediately to prevent animation from retriggering on rebuilds
                            if (!_hasShownCheckInAnimation) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted) {
                                  setState(() {
                                    _hasShownCheckInAnimation = true;
                                  });
                                }
                              });
                            }
                            
                            return SwipeInFromLeftAnimation(
                              child: siteWidget,
                              onAnimationComplete: () {
                                // Clear the newly checked-in flag after animation completes
                                if (mounted) {
                                  setState(() {
                                    _lastCheckedInSiteId = null;
                                  });
                                }
                              },
                            );
                          }
                          
                          return siteWidget;
                        }).toList()),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );

    // Wrap with animation if animating
    if (_isAnimating) {
      bodyContent = SwipeToLeftAnimation(
        onAnimationComplete: _onLeaveAnimationComplete,
        child: bodyContent,
      );
    }

    return Scaffold(
      backgroundColor: _userBackgroundColor, // User's random color background
      body: bodyContent,
      // Bottom Navigation
      bottomNavigationBar: const BottomNavigationWidget(activeTab: 'explorer'),
    );
  }

  /// Handle leaving the site before being checked in
  Future<void> _handleLeave() async {
    try {
      // Start the swipe left animation
      setState(() {
        _isAnimating = true;
      });
      
      // The animation will complete and call _onLeaveAnimationComplete
    } catch (e) {
      print('Error handling leave: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ERROR LEAVING SITE')),
        );
      }
    }
  }

  /// Show modal for selecting total number of explorers
  void _showPartySizeModal() {
    // Initialize with current party size (total explorers)
    int selectedNumber = _partySize ?? 1;
    
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              backgroundColor: _userBackgroundColor,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.zero,
              ),
              title: Text(
                _partySize == null 
                    ? 'HOW MANY DOORS OPEN EXPLORERS ARE YOU CHECKING IN?'
                    : 'EDIT PARTY SIZE',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: _userTextColor,
                ),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'SELECT NUMBER:',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: _userTextColor,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        onPressed: selectedNumber > 1 ? () {
                          setState(() {
                            selectedNumber--;
                          });
                          // Write to Firestore immediately when number changes
                          _savePartySize(selectedNumber);
                        } : null,
                        icon: Icon(
                          Icons.remove_circle_outline,
                          color: selectedNumber > 1 ? _userTextColor : _userTextColor.withOpacity(0.3),
                          size: 32,
                        ),
                      ),
                      Container(
                        width: 80,
                        height: 60,
                        decoration: BoxDecoration(
                          border: Border.all(color: _userTextColor, width: 2),
                          color: Colors.transparent,
                        ),
                        child: Center(
                          child: Text(
                            selectedNumber.toString(),
                            style: TextStyle(
                              fontSize: 32,
                              fontWeight: FontWeight.w900,
                              color: _userTextColor,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: selectedNumber < 20 ? () {
                          setState(() {
                            selectedNumber++;
                          });
                          // Write to Firestore immediately when number changes
                          _savePartySize(selectedNumber);
                        } : null,
                        icon: Icon(
                          Icons.add_circle_outline,
                          color: selectedNumber < 20 ? _userTextColor : _userTextColor.withOpacity(0.3),
                          size: 32,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    // If party size was null (first time), set it to 1 by default when canceling
                    if (_partySize == null) {
                      _savePartySize(1);
                    }
                    Navigator.of(context).pop();
                  },
                  child: Text(
                    'CANCEL',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: _userTextColor,
                    ),
                  ),
                ),
                ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    // Party size is already saved from the +/- buttons
                    // Force a rebuild to ensure UI updates immediately
                    if (mounted) {
                      setState(() {
                        // Trigger rebuild to ensure pencil icon appears
                      });
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.black,
                    foregroundColor: Colors.white,
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.zero,
                    ),
                  ),
                  child: const Text(
                    'CONFIRM',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// Handle animation completion and navigate back to sites screen
  Future<void> _onLeaveAnimationComplete() async {
    try {
      // Remove explorer from check-in queue
      await _checkInService.removeFromQueue(widget.site.id);
      
      // Clear explorer's "here" location
      await _checkInService.setCurrentHereLocation(null);
      
      // Navigate back to sites screen
      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (context) => const SiteListScreen()),
          (route) => false,
        );
      }
    } catch (e) {
      print('Error completing leave: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ERROR LEAVING SITE')),
        );
      }
    }
  }

  /// Build I'M HERE AGAIN button for explorer
  Widget _buildImHereAgainButton(Site site) {
    // Disable the button if the site matches the current "I'm here" location
    final isDisabled = _currentHereLocation == site.id;
    
    return _buildActionButton(
      'I\'M HERE AGAIN',
      isDisabled ? Colors.grey[300]! : Colors.white,
      isDisabled ? Colors.grey[600]! : Colors.black,
      isDisabled ? Colors.grey[600]! : Colors.black,
      onPressed: isDisabled ? null : () => _onImHereAgain(site),
    );
  }

  /// Handle LEAVE BEFORE CHECK-IN button press for explorer
  void _onLeaveBeforeCheckIn() async {
    try {
      final user = _auth.currentUser;
      if (user == null) {
        print('Error: No authenticated user found');
        return;
      }

      // Remove from check-in queue (same as volunteer's _removeExplorer method)
      await _firestore
          .collection('sites')
          .doc(widget.site.id)
          .collection('checkInQueue')
          .doc(user.uid)
          .delete();

      // Clear the current "here" location to remove the user from the queue
      await _checkInService.setCurrentHereLocation(null);
      
      // Update local state to reflect the change
      setState(() {
        _currentHereLocation = null;
        _isInQueue = false; // User is no longer in queue
      });
      
      // Save queue state
      _checkInService.setLastQueueState(widget.site.id, false, isUserSpecific: true);
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('YOU HAVE LEFT THE CHECK-IN QUEUE'),
            backgroundColor: Colors.orange,
            duration: Duration(seconds: 2),
          ),
        );
        
        // Navigate back to the DOORS tab since the user is no longer "here"
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(
            builder: (context) => const SiteListScreen(),
          ),
          (route) => false,
        );
      }
    } catch (e) {
      print('Error leaving check-in queue: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Error leaving queue. Please try again.'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  /// Handle I'M HERE AGAIN button press for explorer
  void _onImHereAgain(Site site) async {
    try {
      final user = _auth.currentUser;
      if (user == null) {
        print('Error: No authenticated user found');
        return;
      }

      // If user is currently in queue at this site, remove them from the queue
      if (_isInQueue && _currentHereLocation == widget.site.id) {
        print('ExplorerCheckIn: Removing user from queue before updating location');
        await _firestore
            .collection('sites')
            .doc(widget.site.id)
            .collection('checkInQueue')
            .doc(user.uid)
            .delete();
      }

      // Update current_here_location to the new site
      await _checkInService.setCurrentHereLocation(site.id);
      
      // Update local state to reflect the change
      setState(() {
        _currentHereLocation = site.id;
        _currentHereSiteName = site.siteName; // Update the site name immediately
        _isInQueue = false; // Turn off queue mode - user is now in no-queue mode
      });
      
      // Save queue state
      _checkInService.setLastQueueState(widget.site.id, false, isUserSpecific: true);
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('LOCATION UPDATED TO: ${site.siteName.toUpperCase()}'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 2),
          ),
        );
        
        // Refresh the current OPENED tab to show no-queue mode
        // Reinitialize data to reflect the new location and queue status
        _isInitialized = false;
        _debouncedInitialize();
      }
    } catch (e) {
      print('Error updating location: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('ERROR UPDATING LOCATION'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Widget _buildActionButton(
    String text, 
    Color backgroundColor,
    Color textColor,
    Color borderColor, {
    bool isActive = false,
    bool isDisabled = false,
    VoidCallback? onPressed,
  }) {
    // For "I'm here" button when active, use high contrast colors
    Color activeTextColor;
    Color activeBackgroundColor;
    Color activeBorderColor = borderColor;
    bool showLockIcon = false;
    
    if (isDisabled) {
      // Disabled state - grayed out
      activeBackgroundColor = Colors.grey[200]!;
      activeTextColor = Colors.grey[600]!;
      activeBorderColor = Colors.grey[400]!;
      
    } else if (isActive && text == "I'M HERE!") {
      // High contrast for "I'm here" button
      activeBackgroundColor = Colors.black;
      activeTextColor = Colors.white;
    } else if (isActive) {
      // For other active buttons, use the card's background color
      activeBackgroundColor = Colors.black;
      activeTextColor = backgroundColor;
    } else {
      // Normal state
      activeBackgroundColor = Colors.transparent;
      activeTextColor = textColor;
    }
    
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: activeBackgroundColor,
          foregroundColor: activeTextColor,
          side: BorderSide(
            color: activeBorderColor,
            width: 2,
          ),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.zero,
          ),
          padding: const EdgeInsets.symmetric(vertical: 8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (showLockIcon) ...[
              const Icon(
                Icons.lock,
                size: 16,
                color: Colors.grey,
              ),
              const SizedBox(width: 8),
            ],
            Text(
              text,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: activeTextColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLeaveButton(
    String text, 
    Color backgroundColor,
    Color textColor,
    Color borderColor, {
    VoidCallback? onPressed,
  }) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.transparent,
          foregroundColor: textColor,
          side: BorderSide(
            color: borderColor,
            width: 2,
          ),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.zero,
          ),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        ),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: textColor,
          ),
        ),
      ),
    );
  }

  /// Navigate to site information (same as sites screen)
  Future<void> _onMoreInfo(Site site) async {
    try {
      print('ExplorerCheckIn: _onMoreInfo called for site: ${site.siteName}');
      
      // Log the ABOUT button press
      await _buttonLoggingService.logAboutPress(
        siteId: site.id,
        siteName: site.siteName,
      );
      
      if (site.siteInfoURL.isNotEmpty) {
        // Clean and validate the URL
        String urlString = site.siteInfoURL.trim();
        
        // Add protocol if missing
        if (!urlString.startsWith('http://') && !urlString.startsWith('https://')) {
          urlString = 'https://$urlString';
        }
        
        final uri = Uri.parse(urlString);
        
        // Try different launch modes in order of preference
        final launchModes = [
          LaunchMode.externalApplication, // Try external browser first
          LaunchMode.externalNonBrowserApplication, // Try other apps
          LaunchMode.inAppWebView, // Fallback to in-app web view
          LaunchMode.platformDefault, // Use platform default
        ];
        
        bool launched = false;
        for (final mode in launchModes) {
          try {
            await launchUrl(uri, mode: mode);
            launched = true;
            break;
          } catch (e) {
            // Continue to next launch mode
          }
        }
        
        if (!launched) {
          // Try fallback methods
          try {
            await launch(urlString);
            launched = true;
          } catch (e) {
            try {
              await launch(urlString, forceSafariVC: false);
              launched = true;
            } catch (e) {
              // All methods failed
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('UNABLE TO OPEN ${site.siteName.toUpperCase()} INFO'),
                    backgroundColor: Colors.red,
                    duration: const Duration(seconds: 3),
                  ),
                );
              }
            }
          }
        }
      } else {
        // No URL available
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('NO INFO AVAILABLE FOR ${site.siteName.toUpperCase()}'),
              backgroundColor: Colors.orange,
              duration: const Duration(seconds: 2),
            ),
          );
        }
      }
    } catch (e) {
      print('Error showing more info: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('ERROR OPENING ${site.siteName.toUpperCase()} INFO'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  /// Navigate to site location (same as sites screen)
  Future<void> _onNavigateToSite(Site site) async {
    try {
      // Log the NAVIGATE TO button press
      await _buttonLoggingService.logNavigateToPress(
        siteId: site.id,
        siteName: site.siteName,
      );
      // Create a search query with site name and zip code to avoid name clashes
      final zipCode = site.zipCode;
      final searchQuery = zipCode.isNotEmpty 
          ? '${site.siteName} $zipCode'
          : site.siteName;
      
      // URL encode the search query
      final encodedQuery = Uri.encodeComponent(searchQuery);
      
      // Try different URL formats for navigation
      final urls = [
        // Google Maps app intent (Android)
        'geo:0,0?q=$encodedQuery',
        // Google Maps web search  
        'https://www.google.com/maps/search/?api=1&query=$encodedQuery',
        // Generic web search as fallback
        'https://www.google.com/search?q=$encodedQuery',
      ];
      
      bool launched = false;
      for (final urlString in urls) {
        try {
          final uri = Uri.parse(urlString);
          await launchUrl(uri, mode: LaunchMode.externalApplication);
          launched = true;
          break;
        } catch (e) {
          // Continue to next URL
        }
      }
      
      if (!launched) {
        // Fallback to coordinates if name-based search fails
        final fallbackUrl = 'https://www.google.com/maps/search/?api=1&query=${site.coordinates.latitude},${site.coordinates.longitude}';
        await launchUrl(Uri.parse(fallbackUrl), mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      print('Error launching navigation: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('COULD NOT OPEN NAVIGATION APP')),
        );
      }
    }
  }

  /// Build star rating widget
  Widget _buildStarRating(String siteId) {
    return StarRatingWidget(
      siteId: siteId,
      color: Colors.black,
      enabled: true,
    );
  }

  /// Build "NO ONE FOUND" display with proper queue mode logic
  Widget _buildNoVolunteersFound() {
    if (_isInQueue) {
      // Queue mode: White card with LEAVE button
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 16),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.black, width: 2),
        ),
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            // "NO ONE FOUND" with volunteer greeting name styling (no background)
            Text(
              'NO ONE FOUND',
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w900,
                color: Colors.black, // Black text on white card background
                height: 1.0,
                letterSpacing: -1,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            // LEAVE BEFORE CHECK-IN button
            _buildActionButton(
              'LEAVE BEFORE CHECK-IN',
              Colors.white,
              Colors.black,
              Colors.black,
              onPressed: () => _onLeaveBeforeCheckIn(),
            ),
          ],
        ),
      );
    } else {
      // No-queue mode: Simple text display
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        child: Text(
          'NO ONE FOUND',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w900,
            color: _userTextColor,
            fontFamily: 'Archivo Black',
          ),
        ),
      );
    }
  }

  /// Build volunteers list with optional animation
  Widget _buildVolunteersList() {
    Widget volunteersList = _isLoading
        ? Center(
            child: CircularProgressIndicator(color: _userTextColor),
          )
        : _volunteers.isEmpty
            ? _buildNoVolunteersFound()
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: _volunteers.map((volunteer) {
                  final volunteerColor = UserColorService.hexToColor(volunteer['assignedColor'] ?? '#000000');
                  final textColor = UserColorService.getContrastTextColor(volunteerColor);
                  
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Location information row (only show if not checked in)
                      if (!_isCheckedInToImHereSiteId) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: RichText(
                                text: TextSpan(
                                  text: 'FIND: ${_getColorName(volunteer['assignedColor'] ?? '#000000')}',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: _userTextColor,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                RichText(
                                  text: TextSpan(
                                    text: _getExplorerWaitingTime(),
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: _userTextColor,
                                      letterSpacing: 0.3,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.timer,
                                  size: 14,
                                  color: _userTextColor,
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                      ],
                      
                      // Volunteer display: white card with LEAVE button in queue version, colored background only in no-queue version
                      if (_isInQueue) ...[
                        // Queue version: White card with LEAVE BEFORE CHECK-IN button
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 16),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            border: Border.all(color: Colors.black, width: 2),
                          ),
                          padding: const EdgeInsets.all(16.0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Volunteer name with color background
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: volunteerColor.withOpacity(0.8),
                                ),
                                child: Text(
                                  (volunteer['greetingName'] as String).toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 28,
                                    fontWeight: FontWeight.w900,
                                    color: textColor,
                                    fontFamily: 'Archivo Black',
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              
                              // LEAVE BEFORE CHECK-IN button
                              _buildActionButton(
                                'LEAVE BEFORE CHECK-IN',
                                Colors.white,
                                Colors.black,
                                Colors.black,
                                onPressed: () => _onLeaveBeforeCheckIn(),
                              ),
                            ],
                          ),
                        ),
                      ] else ...[
                        // No-queue version: Colored background only (informational)
                        Container(
                          margin: const EdgeInsets.only(bottom: 16),
                          child: Builder(
                            builder: (context) {
                              // Use static color for all states
                              final displayColor = volunteerColor.withOpacity(0.8);
                              
                              return Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: displayColor,
                                ),
                                child: Text(
                                  (volunteer['greetingName'] as String).toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 28, // Same size as siteName on Sites screen
                                    fontWeight: FontWeight.w900,
                                    color: textColor,
                                    fontFamily: 'Archivo Black',
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ],
                  );
                }).toList(),
              );

    // Apply swipe down animation ONLY when actively checking in (not on initial load)
    if (_isSwipeDownAnimating && _isCheckedInToImHereSiteId) {
      return SwipeDownAnimation(
        child: volunteersList,
        onAnimationComplete: () {
          // No delay - instant transition to history view
          if (mounted) {
            setState(() {
              _isSwipeDownAnimating = false;
              _shouldShowHistoryView = true;
            });
          }
        },
      );
    }

    return volunteersList;
  }

  /// Get the appropriate time-based greeting (morning/afternoon/evening)
  String _getTimeBasedGreeting() {
    final hour = DateTime.now().hour;
    
    if (hour >= 5 && hour < 12) {
      return 'MORNING';
    } else if (hour >= 12 && hour < 17) {
      return 'AFTERNOON';
    } else {
      return 'EVENING';
    }
  }

  void _showSettings() async {
    // Check user types
    final isVolunteer = await _checkInService.isVolunteer();
    final isAdmin = await _checkInService.isAdmin();
    final showGreetingNameSection = isVolunteer || !isAdmin; // Show for volunteers and explorers

    // Get current delay time if user is admin
    int currentDelayTime = 2; // Default
    if (isAdmin) {
      try {
        final doc = await _firestore
            .collection('adminSettings')
            .doc('groupChat')
            .get();
        if (doc.exists) {
          currentDelayTime = doc.data()?['delayTime'] ?? 2;
        }
      } catch (e) {
        print('Error loading delay time: $e');
      }
    }

    // Get current user role
    final currentRole = await _checkInService.getCurrentUserRole();

    showDialog(
      context: context,
      builder: (context) => _ExplorerSettingsDialog(
        userBackgroundColor: _userBackgroundColor,
        userTextColor: _userTextColor,
        showGreetingNameSection: showGreetingNameSection,
        currentGreetingName: _explorerGreetingName,
        isAdmin: isAdmin,
        currentDelayTime: currentDelayTime,
        currentRole: currentRole,
        onSignOut: () {
          Navigator.pop(context);
          _signOut();
        },
        onUpdateGreetingName: (newName) async {
          await _updateGreetingName(newName);
        },
        onUpdateDelayTime: (newDelayTime) async {
          await _updateDelayTime(newDelayTime);
        },
        onUpdateRole: (newRole) async {
          await _updateUserRole(newRole);
          // Close the dialog
          Navigator.pop(context);
          
          // If role changed from explorer to volunteer, navigate back to sites to refresh bottom navigation
          if (newRole == 'volunteer') {
            Navigator.of(context).pushAndRemoveUntil(
              MaterialPageRoute(builder: (context) => const SiteListScreen()),
              (route) => false,
            );
          } else {
            // For other role changes, just refresh the current screen
            await _initializeData();
          }
        },
        onDeleteAccount: () {
          Navigator.pop(context);
          _showDeleteAccountConfirmation();
        },
        onRefresh: () {
          _initializeData();
        },
      ),
    );
  }

  Future<void> _showDeleteAccountConfirmation() async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => _DeleteAccountConfirmationDialog(
        userBackgroundColor: _userBackgroundColor,
        userTextColor: _userTextColor,
        greetingName: _explorerGreetingName ?? '',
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
        await _firestore.collection('users').doc(user.uid).delete();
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
      await _firestore.clearPersistence();
      print('Firestore cache cleared');
    } catch (e) {
      print('Error clearing Firestore cache: $e');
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
      
      // Sign out from Firebase Auth
      await _auth.signOut();
      print('Firebase Auth sign out completed');
      
      // Sign out from Google Sign-In (if user signed in with Google)
      await _googleSignIn.signOut();
      print('Google Sign-In sign out completed');
      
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

  Future<void> _updateGreetingName(String newName) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return;

      await _firestore
          .collection('users')
          .doc(user.uid)
          .update({'greetingName': newName});

      if (mounted) {
        setState(() {
          _explorerGreetingName = newName;
        });
        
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
            content: Text('FAILED TO UPDATE GREETING NAME'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<void> _updateDelayTime(int newDelayTime) async {
    try {
      await _firestore
          .collection('adminSettings')
          .doc('groupChat')
          .set({'delayTime': newDelayTime}, SetOptions(merge: true));

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('DELAY TIME UPDATED TO: $newDelayTime SECONDS'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      print('Error updating delay time: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('FAILED TO UPDATE DELAY TIME'),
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
        
        // Note: UI refresh now happens after dialog closes
        
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('FAILED TO UPDATE ROLE'),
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
            content: Text('FAILED TO UPDATE ROLE'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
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

class _ExplorerSettingsDialog extends StatefulWidget {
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

  const _ExplorerSettingsDialog({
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
  State<_ExplorerSettingsDialog> createState() => _ExplorerSettingsDialogState();
}

class _ExplorerSettingsDialogState extends State<_ExplorerSettingsDialog> {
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
