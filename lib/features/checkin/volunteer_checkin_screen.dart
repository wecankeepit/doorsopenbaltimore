import 'dart:async';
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
import '../../services/firestore_optimization_service.dart';
import '../../services/location_service.dart';
import '../../services/badge_manager.dart';
import '../../widgets/bottom_navigation_widget.dart';
import '../../widgets/star_rating_widget.dart';
import '../../widgets/non_app_explorer_modal.dart';
import '../sites/site_list_screen.dart';
import '../auth/auth_screen.dart';
import '../../services/button_logging_service.dart';


class VolunteerCheckInScreen extends StatefulWidget {
  final Site site;

  const VolunteerCheckInScreen({
    super.key,
    required this.site,
  });

  @override
  State<VolunteerCheckInScreen> createState() => _VolunteerCheckInScreenState();
}

class _VolunteerCheckInScreenState extends State<VolunteerCheckInScreen> {
  final CheckInService _checkInService = CheckInService();
  final UserColorService _userColorService = UserColorService();
  final FirestoreOptimizationService _firestoreOptimizer = FirestoreOptimizationService();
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

  List<Map<String, dynamic>> _waitingExplorers = [];
  List<Map<String, dynamic>> _volunteerCheckIns = [];
  String? _volunteerGreetingName;
  Color _userBackgroundColor = const Color(0xFFFFD700); // Default yellow
  Color _userTextColor = Colors.black;
  Position? _userPosition;
  String? _currentHereLocation; // Track current "I'm here" location
  String? _currentSiteName; // Track current site name for display
  StreamSubscription<QuerySnapshot>? _explorerSubscription;
  StreamSubscription<QuerySnapshot>? _checkInsSubscription;
  StreamSubscription<QuerySnapshot>? _volunteerCheckInsSubscription;
  Timer? _timer;
  Timer? _listenerDebounceTimer; // Debounce timer for listener updates
  
  // Enhanced state management for robust check-in operations
  final Set<String> _checkInInProgress = <String>{}; // Track check-ins in progress
  final Set<String> _recentlyCheckedIn = <String>{}; // Track recently checked-in users
  Timer? _recentlyCheckedInCleanupTimer; // Timer to clean up recently checked-in set
  bool _isRefreshing = false; // Prevent multiple simultaneous refreshes
  int _lastKnownQueueSize = 0; // Track queue size changes for better refresh logic

  @override
  void initState() {
    super.initState();
    // Initialize badge manager
    _initializeBadgeManager();
    // Run initialization operations in parallel to avoid blocking
    _initializeData();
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

  Future<void> _initializeData() async {
    // Run all initialization operations in parallel, including cached queue state
    await Future.wait([
      _loadVolunteerGreetingName(),
      _loadUserColors(),
      _loadUserPosition(),
      _loadCurrentHereLocation(),
      _loadCachedQueueState(), // Load cached state immediately
    ]);
    
    // Start listeners after initial data is loaded with staggered timing to avoid rate limiting
    _listenForWaitingExplorers();
    
    // Load volunteer check-ins after a short delay to avoid rate limiting
    Future.delayed(const Duration(milliseconds: 500), () async {
      if (mounted) await _loadVolunteerCheckIns();
    });
    
    // Force refresh the waiting explorers listener after a short delay
    // This helps fix issues when navigating from other tabs (like BALT)
    Future.delayed(const Duration(milliseconds: 1000), () {
      if (mounted) {
        _refreshWaitingExplorersListener();
      }
    });
    
    // Also do a direct query to get immediate queue state
    // This ensures we show waiting explorers even if the listener is delayed
    Future.delayed(const Duration(milliseconds: 200), () {
      if (mounted) {
        _loadWaitingExplorersDirectly();
      }
    });
    
    _startTimer();
  }

  @override
  void dispose() {
    // Remove badge manager listener
    _badgeManager.removeListener(_onBadgeManagerChanged);
    
    // Cancel listeners for both possible site IDs
    final currentSiteId = _currentHereLocation ?? widget.site.id;
    _firestoreOptimizer.cancelListener('volunteer_explorers_${widget.site.id}');
    _firestoreOptimizer.cancelListener('volunteer_explorers_$currentSiteId');
    // Note: Removed volunteer_checkins and volunteer_checkin_history listeners - now using direct queries
    _timer?.cancel();
    _listenerDebounceTimer?.cancel();
    _recentlyCheckedInCleanupTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadVolunteerGreetingName() async {
    try {
      final user = _auth.currentUser;
      if (user != null) {
        final userDoc = await _firestore
            .collection('users')
            .doc(user.uid)
            .get();
        if (userDoc.exists) {
          final userData = userDoc.data() as Map<String, dynamic>;
          setState(() {
            _volunteerGreetingName = userData['greetingName'] as String?;
          });
        }
      }
    } catch (e) {
      print('Error loading volunteer greeting name: $e');
    }
  }

  Future<void> _loadUserColors() async {
    final userColors = await _userColorService.getUserColors();
    setState(() {
      _userBackgroundColor = userColors['background']!;
      _userTextColor = userColors['text']!;
    });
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
      final currentHere = await _checkInService.getCurrentHereLocation();
      if (mounted) {
        setState(() {
          _currentHereLocation = currentHere;
          // Initialize site name based on current location
          if (currentHere != null) {
            // Try to find the site name from volunteer check-ins
            final currentCheckIn = _volunteerCheckIns.firstWhere(
              (checkIn) => checkIn['siteId'] == currentHere,
              orElse: () => {'siteName': null},
            );
            _currentSiteName = currentCheckIn['siteName'] as String?;
          }
        });
      }
    } catch (e) {
      print('Error loading current here location: $e');
    }
  }

  /// Load cached queue state to show immediately (eliminates double-load flicker)
  Future<void> _loadCachedQueueState() async {
    try {
      final siteId = _currentHereLocation ?? widget.site.id;
      final hasQueue = await _checkInService.getLastQueueState(siteId);
      
      print('VolunteerCheckIn: Loading cached queue state for site $siteId: hasQueue=$hasQueue');
      
      if (mounted) {
        setState(() {
          if (hasQueue) {
            // Show placeholder queue state immediately to prevent flicker
            _waitingExplorers = [{'isPlaceholder': true, 'greetingName': 'Loading...'}];
          } else {
            // Show "ALL CLEAR" immediately
            _waitingExplorers = [];
          }
        });
      }
    } catch (e) {
      print('Error loading cached queue state: $e');
      // Fallback to empty state (NON-QUEUE mode)
      if (mounted) {
        setState(() {
          _waitingExplorers = [];
        });
      }
    }
  }

  /// Save current queue state for next time (eliminates double-load flicker)
  void _saveCurrentQueueState() {
    try {
      final siteId = _currentHereLocation ?? widget.site.id;
      final hasQueue = _waitingExplorers.isNotEmpty && 
                      !(_waitingExplorers.length == 1 && _waitingExplorers.first['isPlaceholder'] == true);
      final explorerCount = hasQueue ? _waitingExplorers.length : 0;
      
      // Save asynchronously without blocking UI
      _checkInService.setLastQueueState(siteId, hasQueue, explorerCount: explorerCount);
      
      print('VolunteerCheckIn: Saved queue state for site $siteId: hasQueue=$hasQueue, explorerCount=$explorerCount');
    } catch (e) {
      print('Error saving queue state: $e');
    }
  }

  void _listenForWaitingExplorers() {
    // Use current here location if available, otherwise fall back to widget site
    final siteId = _currentHereLocation ?? widget.site.id;
    
    // Listen for explorers waiting to check in (non-volunteers only)
    // Volunteers check themselves in, so they shouldn't appear in the waiting queue
    final stream = _firestore
        .collection('sites')
        .doc(siteId)
        .collection('checkInQueue')
        .where('status', isEqualTo: 'waiting')
        .where('isVolunteer', isEqualTo: false)
        .orderBy('timestamp')
        .snapshots();

    _firestoreOptimizer.createOptimizedListener<QuerySnapshot>(
      listenerId: 'volunteer_explorers_$siteId',
      stream: stream,
      onData: (snapshot) {
        
        // Cancel any existing debounce timer
        _listenerDebounceTimer?.cancel();
        
        // Debounce the UI update to prevent rapid successive updates
        // This helps ensure animations and success feedback have time to complete
        _listenerDebounceTimer = Timer(const Duration(milliseconds: 800), () {
          if (!mounted || _isRefreshing) return;
          
          final waitingUsers = <Map<String, dynamic>>[];
          
          for (var doc in snapshot.docs) {
            final data = doc.data() as Map<String, dynamic>;
            final userId = data['userId'] as String?;
            
            if (userId == null) continue;
            
            
            // Skip the current user (volunteer)
            if (userId == _auth.currentUser?.uid) {
              continue;
            }
            
            // Skip users currently being checked in
            if (_checkInInProgress.contains(userId)) {
              continue;
            }
            
            // Skip recently checked-in users to prevent immediate re-display
            if (_recentlyCheckedIn.contains(userId)) {
              print('VolunteerCheckIn: Listener skipping user $userId - recently checked in');
              continue;
            }
            
            // Add explorer to waiting list (volunteers are filtered out by the query)
            final partySize = data['partySize'];
            final partySizeInt = partySize is int ? partySize : (partySize is num ? partySize.toInt() : 1);
            print('VolunteerCheckIn: Adding user ${data['greetingName']} to waiting list - partySize: $partySize -> $partySizeInt');
            waitingUsers.add({
              'userId': userId,
              'greetingName': data['greetingName'] ?? 'Explorer',
              'assignedColor': data['assignedColor'] ?? '#000000',
              'partySize': partySizeInt,
              'timestamp': data['timestamp'],
            });
          }
          
          print('VolunteerCheckIn: Final waiting list has ${waitingUsers.length} users');
          
          // Only update UI if there's a meaningful change
          if (mounted && (_waitingExplorers.length != waitingUsers.length || 
                          _lastKnownQueueSize != waitingUsers.length)) {
            setState(() {
              _waitingExplorers = waitingUsers;
              _lastKnownQueueSize = waitingUsers.length;
            });
            print('VolunteerCheckIn: Listener updated UI with ${_waitingExplorers.length} waiting explorers');
            
            // Save queue state for next time (eliminates double-load flicker)
            _saveCurrentQueueState();
          } else {
            print('VolunteerCheckIn: Listener detected no meaningful change, skipping UI update');
          }
        });
      },
      onError: (error) {
        print('VolunteerCheckIn: Error listening for waiting explorers: $error');
      },
    );
  }

  /// Force refresh the waiting explorers listener
  /// This helps fix issues when navigating from other tabs
  void _refreshWaitingExplorersListener() {
    print('VolunteerCheckIn: Refreshing waiting explorers listener');
    
    // Cancel the existing listener for both possible site IDs
    final currentSiteId = _currentHereLocation ?? widget.site.id;
    _firestoreOptimizer.cancelListener('volunteer_explorers_${widget.site.id}');
    _firestoreOptimizer.cancelListener('volunteer_explorers_$currentSiteId');
    
    // Wait a moment then recreate it
    Future.delayed(const Duration(milliseconds: 100), () {
      if (mounted) {
        _listenForWaitingExplorers();
      }
    });
  }

  /// Schedule a robust refresh with proper state management
  void _scheduleRobustRefresh({Duration delay = const Duration(milliseconds: 500)}) {
    Timer(delay, () async {
      if (!mounted || _isRefreshing) return;
      
      _isRefreshing = true;
      try {
        await _loadWaitingExplorersDirectly();
      } finally {
        _isRefreshing = false;
      }
    });
  }

  /// Load waiting explorers directly with a query (fallback for listener issues)
  Future<void> _loadWaitingExplorersDirectly() async {
    try {
      // Use current here location if available, otherwise fall back to widget site
      final siteId = _currentHereLocation ?? widget.site.id;
      print('VolunteerCheckIn: Loading waiting explorers directly for site: $siteId');
      
      final querySnapshot = await _firestore
          .collection('sites')
          .doc(siteId)
          .collection('checkInQueue')
          .where('status', isEqualTo: 'waiting')
          .where('isVolunteer', isEqualTo: false)
          .orderBy('timestamp')
          .get();

      print('VolunteerCheckIn: Direct query found ${querySnapshot.docs.length} waiting explorers');
      
      final waitingUsers = <Map<String, dynamic>>[];
      
      for (var doc in querySnapshot.docs) {
        final data = doc.data();
        final userId = data['userId'] as String?;
        
        if (userId == null) continue;
        
        print('VolunteerCheckIn: Direct query processing doc ${doc.id} - userId: $userId, greetingName: ${data['greetingName']}');
        
        // Skip the current user (volunteer)
        if (userId == _auth.currentUser?.uid) {
          print('VolunteerCheckIn: Direct query skipping current user');
          continue;
        }
        
        // Skip users currently being checked in
        if (_checkInInProgress.contains(userId)) {
          print('VolunteerCheckIn: Skipping user $userId - check-in in progress');
          continue;
        }
        
        // Skip recently checked-in users to prevent immediate re-display
        if (_recentlyCheckedIn.contains(userId)) {
          print('VolunteerCheckIn: Skipping user $userId - recently checked in');
          continue;
        }
        
        // Add explorer to waiting list
        final partySize = data['partySize'];
        final partySizeInt = partySize is int ? partySize : (partySize is num ? partySize.toInt() : 1);
        print('VolunteerCheckIn: Direct query adding user ${data['greetingName']} - partySize: $partySize -> $partySizeInt');
        waitingUsers.add({
          'userId': userId,
          'greetingName': data['greetingName'] ?? 'Explorer',
          'assignedColor': data['assignedColor'] ?? '#000000',
          'partySize': partySizeInt,
          'timestamp': data['timestamp'],
        });
      }
      
      print('VolunteerCheckIn: Direct query final waiting list has ${waitingUsers.length} users');
      
      // Only update UI if there's a meaningful change
      if (mounted && (_waitingExplorers.length != waitingUsers.length || 
                      _lastKnownQueueSize != waitingUsers.length)) {
        setState(() {
          _waitingExplorers = waitingUsers;
          _lastKnownQueueSize = waitingUsers.length;
        });
        print('VolunteerCheckIn: Direct query updated UI with ${_waitingExplorers.length} waiting explorers');
        
        // Save queue state for next time (eliminates double-load flicker)
        _saveCurrentQueueState();
      } else {
        print('VolunteerCheckIn: No meaningful change detected, skipping UI update');
      }
    } catch (e) {
      print('VolunteerCheckIn: Error in direct query for waiting explorers: $e');
    }
  }


  Future<void> _loadVolunteerCheckIns() async {
    try {
      final querySnapshot = await _firestore
          .collection('volunteerCheckIn')
          .where('volunteerId', isEqualTo: _auth.currentUser?.uid)
          .orderBy('timestamp', descending: true)
          .get();

      final checkIns = <Map<String, dynamic>>[];
      final seenSites = <String>{};

      for (var doc in querySnapshot.docs) {
        final data = doc.data() as Map<String, dynamic>;
        final siteId = data['siteId'] as String;

        if (!seenSites.contains(siteId)) {
          seenSites.add(siteId);
          checkIns.add({
            'siteId': siteId,
            'siteName': data['siteName'],
            'timestamp': data['timestamp'],
            'greetingName': data['greetingName'],
          });
        }
      }
      _loadEarliestVolunteerCheckIns(checkIns);
    } catch (error) {
      print('Error loading volunteer check-ins: $error');
    }
  }

  void _loadEarliestVolunteerCheckIns(List<Map<String, dynamic>> currentCheckIns) async {
    try {
      final siteIds = currentCheckIns.map((checkIn) => checkIn['siteId'] as String).toList();
      final earliestCheckIns = <Map<String, dynamic>>[];

      for (final siteId in siteIds) {
        final earliestQuery = await _firestore
            .collection('volunteerCheckIn')
            .where('volunteerId', isEqualTo: _auth.currentUser?.uid)
            .where('siteId', isEqualTo: siteId)
            .orderBy('timestamp', descending: false)
            .limit(1)
            .get();

        if (earliestQuery.docs.isNotEmpty) {
          final data = earliestQuery.docs.first.data();
          
          // Load site information for distance/bearing calculation
          final siteDoc = await _firestore.collection('sites').doc(siteId).get();
          if (siteDoc.exists) {
            final site = Site.fromFirestore(siteDoc);
            
            // Calculate distance and bearing if we have user position
            double? distance;
            double? bearing;
            if (_userPosition != null) {
              distance = _locationService.calculateDistance(
                _userPosition!.latitude,
                _userPosition!.longitude,
                site.coordinates.latitude,
                site.coordinates.longitude,
              );
              bearing = _locationService.calculateBearing(
                _userPosition!.latitude,
                _userPosition!.longitude,
                site.coordinates.latitude,
                site.coordinates.longitude,
              );
            }
            
            earliestCheckIns.add({
              'siteId': siteId,
              'siteName': data['siteName'],
              'timestamp': data['timestamp'],
              'greetingName': data['greetingName'],
              'distance': distance,
              'bearing': bearing,
            });
          }
        }
      }
      earliestCheckIns.sort((a, b) {
        final timestampA = a['timestamp'] as Timestamp;
        final timestampB = b['timestamp'] as Timestamp;
        return timestampB.compareTo(timestampA);
      });

      if (mounted) {
        setState(() {
          _volunteerCheckIns = earliestCheckIns;
          
          // Update current site name if we have a current location
          if (_currentHereLocation != null && _currentSiteName == null) {
            final currentCheckIn = earliestCheckIns.firstWhere(
              (checkIn) => checkIn['siteId'] == _currentHereLocation,
              orElse: () => {'siteName': null},
            );
            _currentSiteName = currentCheckIn['siteName'] as String?;
          }
        });
      }
    } catch (e) {
      print('Error loading earliest volunteer check-ins: $e');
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

  Future<void> _checkInExplorer(Map<String, dynamic> explorer) async {
    final explorerId = explorer['userId'] as String;
    final explorerName = explorer['greetingName'] as String;
    
    // Prevent duplicate check-ins
    if (_checkInInProgress.contains(explorerId)) {
      print('VolunteerCheckIn: Check-in already in progress for $explorerName');
      return;
    }
    
    // Mark check-in as in progress
    _checkInInProgress.add(explorerId);
    
    try {
      final user = _auth.currentUser;
      if (user == null) {
        print('ERROR: No authenticated user found');
        return;
      }

      print('Starting robust check-in process for explorer: $explorerId');

      // Show loading feedback immediately
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Checking in $explorerName...'),
            backgroundColor: Colors.blue,
            duration: const Duration(seconds: 2),
          ),
        );
      }

      // Get the explorer's next sequence number
      print('Fetching sequence number for explorer...');
      final sequenceQuery = await _firestore
          .collection('checkIns')
          .where('explorerId', isEqualTo: explorerId)
          .where('isAppUser', isEqualTo: true)
          .orderBy('sequence', descending: true)
          .limit(1)
          .get();

      int nextSequence = 1;
      if (sequenceQuery.docs.isNotEmpty) {
        final lastCheckIn = sequenceQuery.docs.first.data();
        nextSequence = (lastCheckIn['sequence'] as int? ?? 0) + 1;
      }
      print('Next sequence number: $nextSequence');

      // Get volunteer's profile data for the check-in record
      print('Fetching volunteer profile data...');
      final volunteerDoc = await _firestore.collection('users').doc(user.uid).get();
      final volunteerData = volunteerDoc.data() as Map<String, dynamic>? ?? {};
      print('Volunteer data retrieved successfully');
      
      // Create permanent check-in record
      print('Creating permanent check-in record...');
      
      // Use current here location if available, otherwise fall back to widget site
      final actualSiteId = _currentHereLocation ?? widget.site.id;
      final actualSiteName = _currentSiteName ?? widget.site.siteName;
      
      print('🏢 Check-in site: $actualSiteId ($actualSiteName)');
      
      final checkInData = {
        'explorerId': explorerId,
        'isAppUser': true,
        'volunteerId': user.uid,
        'volunteerGreetingName': volunteerData['greetingName'] ?? 'Volunteer',
        'volunteerRandomColor': volunteerData['randomColor'] ?? '#000000',
        'siteId': actualSiteId,
        'siteName': actualSiteName,
        'timestamp': FieldValue.serverTimestamp(),
        'partySize': explorer['partySize'],
        'sequence': nextSequence,
      };
      
      await _firestore.collection('checkIns').add(checkInData);
      print('Check-in record created successfully');

      // Update user's denormalized data and ensure partySize is set
      print('Updating explorer user document...');
      final updateData = <String, dynamic>{
        'lastCheckInSiteId': actualSiteId,
        'lastCheckInSiteName': actualSiteName,
        'totalCheckIns_2025': FieldValue.increment(1),
      };
      
      final partySize = explorer['partySize'] as int?;
      if (partySize != null) {
        updateData['partySize'] = partySize;
      }
      
      await _firestore.collection('users').doc(explorerId).update(updateData);
      print('Explorer user document updated successfully');

      // Remove from check-in queue
      print('Removing explorer from check-in queue...');
      await _firestore
          .collection('sites')
          .doc(actualSiteId)
          .collection('checkInQueue')
          .doc(explorerId)
          .delete();
      print('Explorer removed from check-in queue successfully');

      // Add to recently checked-in set to prevent immediate re-display
      _recentlyCheckedIn.add(explorerId);
      
      // Schedule cleanup of recently checked-in set
      _recentlyCheckedInCleanupTimer?.cancel();
      _recentlyCheckedInCleanupTimer = Timer(const Duration(seconds: 10), () {
        _recentlyCheckedIn.remove(explorerId);
      });

      // Show success feedback
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('✅ $explorerName checked in successfully!'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 3),
          ),
        );
      }

      // Immediately update the UI optimistically (remove from local list)
      if (mounted) {
        setState(() {
          _waitingExplorers.removeWhere((e) => e['userId'] == explorerId);
          _lastKnownQueueSize = _waitingExplorers.length;
        });
        print('VolunteerCheckIn: Optimistically updated UI, removed $explorerName');
        
        // Save updated queue state
        _saveCurrentQueueState();
      }

      // Schedule a robust refresh after success feedback
      _scheduleRobustRefresh(delay: const Duration(milliseconds: 2000));

      // Note: We do NOT clear the explorer's "here" location because:
      // 1. The explorer's "here" location is stored in their own SharedPreferences
      // 2. The volunteer cannot modify another user's local storage
      // 3. The explorer should remain "here" until they decide to leave

    } catch (e) {
      print('Error checking in explorer: $e');
      String errorMessage = 'Failed to check in explorer';
      
      // Provide more specific error messages for common issues
      if (e.toString().contains('permission-denied')) {
        errorMessage = 'Permission denied - check user roles';
      } else if (e.toString().contains('not-found')) {
        errorMessage = 'User or site data not found';
      } else if (e.toString().contains('network')) {
        errorMessage = 'Network error - check connection';
      } else if (e.toString().contains('auth')) {
        errorMessage = 'Authentication error - please sign in again';
      }
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('❌ $errorMessage'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 5),
          ),
        );
      }
      
      // Schedule refresh even on error to ensure consistency
      _scheduleRobustRefresh(delay: const Duration(milliseconds: 1000));
      
    } finally {
      // Always remove from in-progress set
      _checkInInProgress.remove(explorerId);
    }
  }

  Future<void> _removeExplorer(Map<String, dynamic> explorer) async {
    final explorerId = explorer['userId'] as String;
    final explorerName = explorer['greetingName'] as String;
    
    try {
      // Remove from check-in queue
      await _firestore
          .collection('sites')
          .doc(widget.site.id)
          .collection('checkInQueue')
          .doc(explorerId)
          .delete();

      // Show success feedback
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$explorerName removed from queue'),
            backgroundColor: Colors.orange,
            duration: const Duration(seconds: 2),
          ),
        );
      }

      // Immediately update the UI optimistically (remove from local list)
      if (mounted) {
        setState(() {
          _waitingExplorers.removeWhere((e) => e['userId'] == explorerId);
          _lastKnownQueueSize = _waitingExplorers.length;
        });
        print('VolunteerCheckIn: Optimistically removed $explorerName from UI');
        
        // Save updated queue state
        _saveCurrentQueueState();
      }

      // Schedule a robust refresh to ensure consistency
      _scheduleRobustRefresh(delay: const Duration(milliseconds: 1000));

      // Note: We do NOT clear the explorer's "here" location because:
      // 1. The explorer's "here" location is stored in their own SharedPreferences
      // 2. The volunteer cannot modify another user's local storage
      // 3. The explorer will get an appropriate error when they try to check in
      // 4. The explorer can still see the site in their sites list to "I'm here" again

    } catch (e) {
      print('Error removing explorer: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to remove explorer'),
            backgroundColor: Colors.red,
          ),
        );
      }
      
      // Schedule refresh even on error to ensure consistency
      _scheduleRobustRefresh(delay: const Duration(milliseconds: 500));
    }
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

  /// Get current site name based on current_here_location
  String _getCurrentSiteName() {
    if (_currentHereLocation != null) {
      // First, try to use the stored site name from "I'M HERE AGAIN" selection
      if (_currentSiteName != null) {
        return _currentSiteName!;
      }
      
      // Find the site name from the checked-in sites
      final currentCheckIn = _volunteerCheckIns.firstWhere(
        (checkIn) => checkIn['siteId'] == _currentHereLocation,
        orElse: () => {'siteName': null},
      );
      
      // If we found a check-in record, use its site name
      if (currentCheckIn['siteName'] != null) {
        return currentCheckIn['siteName'] as String;
      }
      
      // If no check-in record found, try to get site name from the current site widget
      // This handles the case where volunteer just selected a new location via "I'M HERE AGAIN"
      if (_currentHereLocation == widget.site.id) {
        return widget.site.siteName;
      }
      
      // Fallback: return a generic message
      return 'SELECTED SITE';
    }
    return widget.site.siteName;
  }

  /// Build star rating widget
  Widget _buildStarRating(String siteId) {
return StarRatingWidget(
      siteId: siteId,
      color: Colors.black,
      enabled: true,
    );
  }

  /// Build I'M HERE AGAIN button for checked-in sites
  Widget _buildImHereAgainButton(Map<String, dynamic> checkIn) {
    return FutureBuilder<int?>(
      future: _checkInService.getVolunteerReassignmentState(),
      builder: (context, snapshot) {
        final isReassignmentMode = snapshot.data == 1;
        
        return _buildActionButton(
          'I\'M HERE AGAIN',
          Colors.white,
          Colors.black,
          Colors.black,
          isDisabled: !isReassignmentMode, // Disabled unless in reassignment mode
          onPressed: isReassignmentMode ? () => _onImHereAgain(checkIn) : null,
        );
      },
    );
  }

  /// Handle I'M HERE AGAIN button press for volunteers
  Future<void> _onImHereAgain(Map<String, dynamic> checkIn) async {
    try {
      final siteId = checkIn['siteId'] as String;
      print('Volunteer I\'M HERE AGAIN pressed for site: $siteId');
      
      // For volunteers in reassignment mode, change current_here_location and enable normal check-in behavior
      await _checkInService.setCurrentHereLocation(siteId);
      
      // Turn off reassignment mode since volunteer has chosen a new location
      await _checkInService.setVolunteerReassignmentState(0);
      
      // Update the volunteer's presence in the checkInQueue to make them visible to explorers
      // This preserves the one-check-in-per-site rule while ensuring visibility
      await _updateVolunteerQueuePresence(siteId, checkIn['siteName'] as String?);
      
      // Update local state to reflect the change
      setState(() {
        _currentHereLocation = siteId;
        _currentSiteName = checkIn['siteName'] as String?;
      });
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('YOU ARE NOW AT ${checkIn['siteName']?.toString().toUpperCase() ?? 'SITE'}'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 2),
          ),
        );
      }
      
      // Refresh the current OPENED tab instead of navigating away
      // Reinitialize data to reflect the new location
      _initializeData();
    } catch (e) {
      print('Error handling I\'M HERE AGAIN for volunteer: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('ERROR: COULD NOT UPDATE LOCATION'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  /// Update volunteer's presence in checkInQueue to ensure visibility to explorers
  /// This moves the volunteer from their old queue location to the new one
  Future<void> _updateVolunteerQueuePresence(String newSiteId, String? siteName) async {
    try {
      final user = _auth.currentUser;
      if (user == null) {
        print('❌ _updateVolunteerQueuePresence: No authenticated user');
        return;
      }

      print('🔄 Updating volunteer queue presence for site: $newSiteId, user: ${user.uid}');
      
      // Get user data for queue entry
      String? greetingName;
      String? assignedColor;
      final userDoc = await _firestore.collection('users').doc(user.uid).get();
      if (userDoc.exists) {
        final userData = userDoc.data() as Map<String, dynamic>;
        greetingName = userData['greetingName'] as String?;
        assignedColor = userData['randomColor'] as String?;
        print('📋 User data loaded: greetingName=$greetingName, assignedColor=$assignedColor');
      } else {
        print('❌ User document not found for: ${user.uid}');
      }
      
      // First, remove volunteer from any existing queue entries at other sites
      print('🧹 Cleaning up old queue entries...');
      final sitesSnapshot = await _firestore.collection('sites').get();
      int cleanupCount = 0;
      for (var siteDoc in sitesSnapshot.docs) {
        if (siteDoc.id != newSiteId) {
          try {
            await _firestore
                .collection('sites')
                .doc(siteDoc.id)
                .collection('checkInQueue')
                .doc(user.uid)
                .delete();
            cleanupCount++;
          } catch (e) {
            // Ignore errors - document might not exist
          }
        }
      }
      print('🧹 Cleaned up $cleanupCount old queue entries');
      
      // Add volunteer to the new site's queue
      final queueData = {
        'userId': user.uid,
        'greetingName': greetingName ?? 'Volunteer',
        'assignedColor': assignedColor ?? '#FFD700',
        'timestamp': FieldValue.serverTimestamp(),
        'status': 'waiting',
        'isVolunteer': true,
        'siteName': siteName,
      };
      
      print('📝 Adding volunteer to queue with data: $queueData');
      
      await _firestore
          .collection('sites')
          .doc(newSiteId)
          .collection('checkInQueue')
          .doc(user.uid)
          .set(queueData);
      
      print('✅ Volunteer queue presence updated successfully for site: $newSiteId');
      
      // Verify the document was created by reading it back
      final verifyDoc = await _firestore
          .collection('sites')
          .doc(newSiteId)
          .collection('checkInQueue')
          .doc(user.uid)
          .get();
      
      if (verifyDoc.exists) {
        final verifyData = verifyDoc.data() as Map<String, dynamic>;
        print('✅ Verification successful - document exists with data: $verifyData');
      } else {
        print('❌ Verification failed - document was not created');
      }
      
    } catch (e) {
      print('❌ Error updating volunteer queue presence: $e');
      print('❌ Error details: ${e.toString()}');
      // Don't throw - this is a background operation
    }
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
    return Scaffold(
      backgroundColor: _userBackgroundColor, // User's random color background
      body: SafeArea(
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
                  if (_volunteerGreetingName != null && _volunteerGreetingName!.isNotEmpty)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        RichText(
                          overflow: TextOverflow.ellipsis,
                          maxLines: 3,
                          text: TextSpan(
                            children: [
                              TextSpan(
                                text: 'THANKS FOR SERVING AS A VOLUNTEER AT ${_getCurrentSiteName().toUpperCase()}, ${_volunteerGreetingName?.toUpperCase()} ',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: _userTextColor,
                                  letterSpacing: 0.5,
                                ),
                              ),
                              WidgetSpan(
                                child: GestureDetector(
                                  onTap: _showReassignmentDialog,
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
                      // Instruction text (now part of scrollable content)
                      RichText(
                        textAlign: TextAlign.center,
                        text: TextSpan(
                          text: _waitingExplorers.length > 1 
                            ? 'KNOCK, KNOCK, WHO\'S WAITING TO BE CHECKED IN FROM THE APP? PLEASE SEE LIST BELOW (COUNT ${_waitingExplorers.fold<int>(0, (sum, explorer) => sum + ((explorer['partySize'] as num?)?.toInt() ?? 1))})'
                            : 'KNOCK, KNOCK, WHO\'S WAITING TO BE CHECKED IN FROM THE APP? PLEASE SEE LIST BELOW',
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
                      
                      // Explorers List - positioned immediately below instruction text
                      _waitingExplorers.isEmpty
                          ? Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(32),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                border: Border.all(color: Colors.black, width: 2),
                              ),
                              child: Text(
                                'ALL CLEAR',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.black,
                                  fontFamily: 'Archivo Black',
                                ),
                              ),
                            )
                          : Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: _waitingExplorers.map((explorer) {
                                final explorerColor = UserColorService.hexToColor(explorer['assignedColor'] ?? '#000000');
                                final textColor = UserColorService.getContrastTextColor(explorerColor);
                                
                                return Dismissible(
                                  key: Key('explorer_${explorer['userId']}'),
                                  direction: DismissDirection.endToStart, // Swipe left
                                  background: Container(
                                    color: Colors.red,
                                    alignment: Alignment.centerRight,
                                    padding: const EdgeInsets.only(right: 20),
                                    child: const Icon(
                                      Icons.delete,
                                      color: Colors.white,
                                      size: 32,
                                    ),
                                  ),
                                  confirmDismiss: (direction) async {
                                    // Show confirmation dialog
                                    return await showDialog<bool>(
                                      context: context,
                                      builder: (context) => AlertDialog(
                                        shape: const RoundedRectangleBorder(
                                          borderRadius: BorderRadius.zero,
                                        ),
                                        title: const Text('REMOVE EXPLORER'),
                                        content: Text('REMOVE ${explorer['greetingName']} FROM THE CHECK-IN QUEUE?'),
                                        actions: [
                                          TextButton(
                                            onPressed: () => Navigator.of(context).pop(false),
                                            child: const Text('CANCEL'),
                                          ),
                                          TextButton(
                                            onPressed: () => Navigator.of(context).pop(true),
                                            child: const Text('REMOVE', style: TextStyle(color: Colors.red)),
                                          ),
                                        ],
                                      ),
                                    ) ?? false;
                                  },
                                  onDismissed: (direction) {
                                    _removeExplorer(explorer);
                                  },
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      // Directional arrow and time indicator (same line, left and right justified)
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          // Explorer screen label (left side)
                                          RichText(
                                            text: TextSpan(
                                              text: 'FIND: ${_getColorName(explorer['assignedColor'] ?? '#000000')}',
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                                color: _userTextColor,
                                                letterSpacing: 0.3,
                                              ),
                                            ),
                                          ),
                                          // Time indicator (right side)
                                          Row(
                                            children: [
                                              RichText(
                                                text: TextSpan(
                                                  text: _formatTimestamp(explorer['timestamp']),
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
                                      
                                      // Explorer card
                                      Container(
                                        margin: const EdgeInsets.only(bottom: 16),
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          border: Border.all(color: Colors.black, width: 2),
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.all(16),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              // Explorer name with color background
                                              Builder(
                                                builder: (context) {
                                                  final staticColor = explorerColor.withOpacity(0.8);
                                                  
                                                  // Calculate display text once
                                                  final greetingName = (explorer['greetingName'] as String).toUpperCase();
                                                  final partySize = explorer['partySize'] as int;
                                                  final displayText = '${greetingName}${partySize > 1 ? ' ($partySize)' : ''}';
                                                  
                                                  return Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                                    decoration: BoxDecoration(
                                                      color: staticColor,
                                                    ),
                                                    child: Text(
                                                      displayText,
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
                                              const SizedBox(height: 16),
                                              // Check button
                                              _buildActionButton(
                                                _checkInInProgress.contains(explorer['userId'])
                                                    ? 'CHECKING IN...'
                                                    : 'CHECK IN ${(explorer['greetingName'] as String).toUpperCase()}',
                                                Colors.white,
                                                Colors.black,
                                                Colors.black,
                                                onPressed: _checkInInProgress.contains(explorer['userId']) 
                                                    ? null 
                                                    : () => _checkInExplorer(explorer),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }).toList(),
                            ),
                      
                      // Non-app explorer registration section
                      const SizedBox(height: 32),
                      RichText(
                        textAlign: TextAlign.center,
                        text: TextSpan(
                          text: 'KNOCK, KNOCK, WHO\'S WAITING TO BE CHECKED IN WITHOUT THE APP? PLEASE CLICK BUTTON BELOW',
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
                      // Wrap button in card
                      Container(
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border.all(color: Colors.black, width: 2),
                        ),
                        padding: const EdgeInsets.all(16.0),
                        child: SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: _showNonAppExplorerModal,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.grey,
                              foregroundColor: Colors.black,
                              side: const BorderSide(color: Colors.black, width: 2),
                              shape: const RoundedRectangleBorder(
                                borderRadius: BorderRadius.zero,
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 8),
                            ),
                            child: const Text(
                              'NO-APP CHECK-IN',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                      
                      // Add instructional text and check-in history list
                      if (_volunteerCheckIns.isNotEmpty) ...[
                        const SizedBox(height: 24),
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
                        ...(_volunteerCheckIns.map((checkIn) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Distance and directional information (above card, left aligned)
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  // Distance and direction indicator (left side)
                                  if (checkIn['distance'] != null && checkIn['bearing'] != null)
                                    Row(
                                      children: [
                                        RichText(
                                          text: TextSpan(
                                            text: _locationService.formatDistance(checkIn['distance'] as double),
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
                                          angle: (checkIn['bearing'] as double) * (math.pi / 180),
                                          child: Icon(
                                            Icons.arrow_forward,
                                            color: _userTextColor,
                                            size: 16,
                                          ),
                                        ),
                                      ],
                                    )
                                  else
                                    const SizedBox.shrink(),
                                  // Check-in time (same position as open times on sites screen)
                                  RichText(
                                    text: TextSpan(
                                      text: 'CHECKED IN ${_formatCheckInTime(checkIn['timestamp'])}',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                        color: _userTextColor,
                                        letterSpacing: 0.3,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              
                              // Site card with buttons (same as sites screen)
                              Container(
                                margin: const EdgeInsets.only(bottom: 16),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  border: Border.all(color: Colors.black, width: 2),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      // Site name
                                      Text(
                                        (checkIn['siteName'] as String).toUpperCase(),
                                        style: TextStyle(
                                          fontSize: _siteTitleFontSize,
                                          fontWeight: _siteTitleFontWeight,
                                          color: Colors.black,
                                          fontFamily: 'Archivo Black',
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      // Star rating
                                      _buildStarRating(checkIn['siteId'] as String),
                                      const SizedBox(height: 8),
                                      // I'M HERE AGAIN button
                                      _buildImHereAgainButton(checkIn),
                                      const SizedBox(height: 8),
                                      // Action buttons (same as sites screen)
                                      _buildActionButton(
                                        'ABOUT',
                                        Colors.white,
                                        Colors.black,
                                        Colors.black,
                                        onPressed: () => _onMoreInfo(checkIn),
                                      ),
                                      const SizedBox(height: 8),
                                      _buildActionButton(
                                        'NAVIGATE TO',
                                        Colors.white,
                                        Colors.black,
                                        Colors.black,
                                        onPressed: () => _onNavigateToSite(checkIn),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          );
                        }).toList()),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      // Bottom Navigation
      bottomNavigationBar: const BottomNavigationWidget(activeTab: 'volunteer'),
    );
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
    // For active buttons, use high contrast colors
    Color activeTextColor;
    Color activeBackgroundColor;
    Color activeBorderColor = borderColor;
    
    if (isDisabled) {
      // Disabled state - grayed out
      activeBackgroundColor = Colors.grey[200]!;
      activeTextColor = Colors.grey[600]!;
      activeBorderColor = Colors.grey[400]!;
    } else if (isActive) {
      // High contrast for active buttons
      activeBackgroundColor = Colors.black;
      activeTextColor = Colors.white;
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
        child: Text(
          text,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: activeTextColor,
          ),
        ),
      ),
    );
  }

  /// Show non-app explorer registration modal
  void _showNonAppExplorerModal() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) {
        return NonAppExplorerModal(
          siteId: widget.site.id,
          siteName: widget.site.siteName,
          onCheckInComplete: () {
            // Refresh the data to show any updates
            setState(() {
              // This will trigger a rebuild
            });
          },
        );
      },
    );
  }

  /// Show reassignment confirmation dialog
  void _showReassignmentDialog() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          backgroundColor: _userBackgroundColor,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.zero,
          ),
          title: Text(
            'REASSIGNMENT',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w900,
              color: _userTextColor,
            ),
          ),
          content: Text(
            'ARE YOU SURE YOU WANT TO BE REASSIGNED FROM ${widget.site.siteName.toUpperCase()}?',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: _userTextColor,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop(); // Close dialog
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
              onPressed: () async {
                Navigator.of(context).pop(); // Close dialog
                await _handleReassignment();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.black,
                foregroundColor: Colors.white,
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.zero,
                ),
              ),
              child: const Text(
                "I'VE BEEN REASSIGNED",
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
  }

  /// Handle the reassignment process
  Future<void> _handleReassignment() async {
    try {
      // Remove volunteer from check-in queue
      await _checkInService.removeFromQueue(widget.site.id);
      
      // Clear volunteer's "here" location
      await _checkInService.setCurrentHereLocation(null);
      
      // Set reassignment state to 1 (enables I'M HERE buttons even with check-ins)
      await _checkInService.setVolunteerReassignmentState(1);
      
      // Navigate back to sites screen
      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (context) => const SiteListScreen()),
          (route) => false,
        );
      }
    } catch (e) {
      print('Error handling reassignment: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ERROR PROCESSING REASSIGNMENT')),
        );
      }
    }
  }

  /// Navigate to site information (same as sites screen)
  Future<void> _onMoreInfo(Map<String, dynamic> checkIn) async {
    try {
      final siteId = checkIn['siteId'] as String;
      final siteName = checkIn['siteName'] as String;
      
      print('VolunteerCheckIn: _onMoreInfo called for site: $siteName');
      
      // Log the ABOUT button press
      await _buttonLoggingService.logAboutPress(
        siteId: siteId,
        siteName: siteName,
      );
      
      // Load site data from Firestore to get siteInfoURL
      final siteDoc = await _firestore.collection('sites').doc(siteId).get();
      if (siteDoc.exists) {
        final site = Site.fromFirestore(siteDoc);
        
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
                      content: Text('UNABLE TO OPEN ${siteName.toUpperCase()} INFO'),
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
                content: Text('NO INFO AVAILABLE FOR ${siteName.toUpperCase()}'),
                backgroundColor: Colors.orange,
                duration: const Duration(seconds: 2),
              ),
            );
          }
        }
      } else {
        // Site document not found
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('SITE NOT FOUND: ${siteName.toUpperCase()}'),
              backgroundColor: Colors.red,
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
            content: Text('ERROR OPENING ${checkIn['siteName']?.toString().toUpperCase() ?? 'SITE'} INFO'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  /// Navigate to site location (same as sites screen)
  Future<void> _onNavigateToSite(Map<String, dynamic> checkIn) async {
    try {
      final siteName = checkIn['siteName'] as String;
      final siteId = checkIn['siteId'] as String;
      
      // Log the NAVIGATE TO button press
      await _buttonLoggingService.logNavigateToPress(
        siteId: siteId,
        siteName: siteName,
      );
      // Create a search query with site name
      final searchQuery = siteName;
      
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
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('COULD NOT OPEN NAVIGATION APP')),
          );
        }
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
      builder: (context) => _VolunteerSettingsDialog(
        userBackgroundColor: _userBackgroundColor,
        userTextColor: _userTextColor,
        showGreetingNameSection: showGreetingNameSection,
        currentGreetingName: _volunteerGreetingName,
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
          
          // If role changed from volunteer to explorer, navigate back to sites to refresh bottom navigation
          if (newRole == 'explorer') {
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
        greetingName: _volunteerGreetingName ?? '',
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
          _volunteerGreetingName = newName;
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
            content: Text('ERROR UPDATING GREETING NAME'),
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
            content: Text('ERROR UPDATING DELAY TIME'),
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
}

class _VolunteerSettingsDialog extends StatefulWidget {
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

  const _VolunteerSettingsDialog({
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
  State<_VolunteerSettingsDialog> createState() => _VolunteerSettingsDialogState();
}

class _VolunteerSettingsDialogState extends State<_VolunteerSettingsDialog> {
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
