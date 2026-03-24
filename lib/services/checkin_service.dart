import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'firestore_optimization_service.dart';
import 'role_change_service.dart';
import 'badge_manager.dart';

class CheckInService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirestoreOptimizationService _optimizer = FirestoreOptimizationService();

  /// Clear all user-specific SharedPreferences to prevent cross-user contamination
  /// This should be called when a new user signs in
  Future<void> clearUserSpecificPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      
      // Clear user-specific check-in data that could cause cross-contamination
      await prefs.remove('current_here_location');
      await prefs.remove('volunteer_checked_in_state');
      await prefs.remove('volunteer_reassignment_state');
      await prefs.remove('first_checked_in_site_id');
      
      // Clear email-related data that could cause contamination
      await prefs.remove('email_for_signin');
      
    } catch (e) {
      print('Error clearing user-specific SharedPreferences: $e');
    }
  }

  /// Wait for authentication to be ready and token to be valid
  Future<void> _waitForAuthReady() async {
    final user = _auth.currentUser;
    if (user == null) return;

    try {
      // Force token refresh to ensure we have a valid token
      await user.getIdToken(true);
      // print('CheckInService: Authentication token refreshed successfully'); // Reduced verbosity
    } catch (e) {
      print('CheckInService: Token refresh failed: $e');
      // If token refresh fails, the auth state listener will handle sign out
      throw Exception('Authentication token invalid: $e');
    }
  }

  /// Get the current user's check-ins for the year
  Future<Map<String, int>> getUserCheckIns({int? eventYear}) async {
    try {
      final user = _auth.currentUser;
      if (user == null) {
        return {};
      }
      

      // Wait for authentication to be fully established
      await _waitForAuthReady();

      eventYear ??= DateTime.now().year;
      // print('CheckInService: Fetching check-ins for user ${user.uid} for year $eventYear'); // Reduced verbosity

      // Load check-ins from BOTH collections regardless of current role
      // This ensures that role changes don't cause data loss
      Map<String, int> checkIns = {};
      String? firstSiteId;
      int nextSequence = 1;
      
      // print('CheckInService: Loading check-ins from BOTH collections for comprehensive data'); // Reduced verbosity
      
      // 1. First, get check-ins from volunteerCheckIn collection (when user was a volunteer)
      QuerySnapshot volunteerQuerySnapshot = await _firestore
          .collection('volunteerCheckIn')
          .where('volunteerId', isEqualTo: user.uid)
          .orderBy('timestamp', descending: false)
          .get();

      // print('CheckInService: Found ${volunteerQuerySnapshot.docs.length} volunteer check-in documents'); // Reduced verbosity
      
      for (var doc in volunteerQuerySnapshot.docs) {
        final data = doc.data() as Map<String, dynamic>;
        final siteId = data['siteId'] as String;
        
        if (!checkIns.containsKey(siteId)) {
          checkIns[siteId] = nextSequence;
          
          // Track the first site (sequence 1)
          if (nextSequence == 1) {
            firstSiteId = siteId;
          }
          
          // print('CheckInService: Volunteer site $siteId has sequence $nextSequence'); // Reduced verbosity
          nextSequence++;
        }
      }
      
      // 2. Then, get check-ins from checkIns collection (when user was/is an explorer)
      QuerySnapshot explorerQuerySnapshot = await _firestore
          .collection('checkIns')
          .where('explorerId', isEqualTo: user.uid)
          .where('isAppUser', isEqualTo: true)
          .orderBy('sequence')
          .get();

      // print('CheckInService: Found ${explorerQuerySnapshot.docs.length} explorer check-in documents'); // Reduced verbosity
      
      for (var doc in explorerQuerySnapshot.docs) {
        final data = doc.data() as Map<String, dynamic>;
        final siteId = data['siteId'] as String;
        
        if (!checkIns.containsKey(siteId)) {
          checkIns[siteId] = nextSequence;
          
          // Track the first site (sequence 1) if we haven't found one yet
          if (firstSiteId == null && nextSequence == 1) {
            firstSiteId = siteId;
          }
          
          nextSequence++;
        }
      }

      // 3. Check if user was converted from a no-app user and include their previous phone-based check-ins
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
            phoneFormats.add(digitsOnly.substring(digitsOnly.length - 10));
          }
          
          // Add 11-digit format with leading 1 (e.g., 17539512580)
          if (digitsOnly.length == 10) {
            phoneFormats.add('1$digitsOnly');
          } else if (digitsOnly.length == 11 && digitsOnly.startsWith('1')) {
            // If it's already 11 digits with leading 1, also try without the 1
            phoneFormats.add(digitsOnly.substring(1));
          }
          
          
          int totalFound = 0;
          
          // Search for check-ins with each phone number format
          for (String phoneFormat in phoneFormats) {
            try {
              QuerySnapshot phoneCheckInsSnapshot = await _firestore
                  .collection('checkIns')
                  .where('phoneNumber', isEqualTo: phoneFormat)
                  .where('noAppUser', isEqualTo: true)
                  .where('eventYear', isEqualTo: eventYear)
                  .orderBy('timestamp')
                  .get();

              totalFound += phoneCheckInsSnapshot.docs.length;
              
              for (var doc in phoneCheckInsSnapshot.docs) {
                final data = doc.data() as Map<String, dynamic>;
                final siteId = data['siteId'] as String;
                final docPhoneNumber = data['phoneNumber'] as String?;
                
                
                if (!checkIns.containsKey(siteId)) {
                  checkIns[siteId] = nextSequence;
                  
                  // Track the first site (sequence 1) if we haven't found one yet
                  if (firstSiteId == null && nextSequence == 1) {
                    firstSiteId = siteId;
                  }
                  
                  nextSequence++;
                }
              }
            } catch (e) {
              print('CheckInService: Error querying phone format $phoneFormat: $e');
            }
          }

        }
      }

      // Ensure first checked-in site ID is set in SharedPreferences for existing users
      if (firstSiteId != null) {
        final existingFirstSiteId = await getFirstCheckedInSiteId();
        if (existingFirstSiteId == null) {
          await setFirstCheckedInSiteId(firstSiteId);
        }
      }

      // print('CheckInService: Returning check-ins map: $checkIns'); // Reduced verbosity
      return checkIns;
    } catch (e) {
      print('Error fetching user check-ins: $e');
      
      // Handle authentication errors specifically
      if (e.toString().contains('UNAUTHENTICATED') || 
          e.toString().contains('INVALID_REFRESH_TOKEN')) {
        // Don't throw - let the calling code handle gracefully
      }
      
      return {};
    }
  }

  /// Get the site where the user is currently marked as "I'm here"
  Future<String?> getCurrentHereLocation() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('current_here_location');
    } catch (e) {
      print('Error getting current here location: $e');
      return null;
    }
  }

  /// Sync I'M HERE state with queue state - if user is in any volunteer's queue, set their I'M HERE location
  Future<void> syncHereLocationWithQueue() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return;

      // Check if user is already marked as "here" somewhere
      final currentHereLocation = await getCurrentHereLocation();
      if (currentHereLocation != null) {
        return;
      }


      // Query all sites to find if user is in any checkInQueue
      final sitesQuery = await _firestore.collection('sites').get();
      
      for (var siteDoc in sitesQuery.docs) {
        try {
          final queueDoc = await _firestore
              .collection('sites')
              .doc(siteDoc.id)
              .collection('checkInQueue')
              .doc(user.uid)
              .get();

          if (queueDoc.exists) {
            
            // Set the I'M HERE location to match the queue location
            await setCurrentHereLocation(siteDoc.id);
            return; // Found and synced, no need to check other sites
          }
        } catch (e) {
          print('CheckInService: Error checking queue for site ${siteDoc.id}: $e');
          // Continue checking other sites
        }
      }

    } catch (e) {
      print('Error syncing here location with queue: $e');
    }
  }

  /// Set the site where the user is currently "here"
  Future<void> setCurrentHereLocation(String? siteId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (siteId != null) {
        await prefs.setString('current_here_location', siteId);
      } else {
        await prefs.remove('current_here_location');
      }
      
      // Refresh BadgeManager location data when location changes
      await BadgeManager().refreshLocationData();
    } catch (e) {
      print('Error setting current here location: $e');
    }
  }

  /// Get the volunteer checked-in state
  Future<bool> getVolunteerCheckedInState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool('volunteer_checked_in_state') ?? false;
    } catch (e) {
      print('Error getting volunteer checked-in state: $e');
      return false;
    }
  }

  /// Set the volunteer checked-in state
  Future<void> setVolunteerCheckedInState(bool isCheckedIn) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('volunteer_checked_in_state', isCheckedIn);
    } catch (e) {
      print('Error setting volunteer checked-in state: $e');
    }
  }

  /// Get the volunteer reassignment state
  /// null = default state (I'M HERE disabled if has check-ins)
  /// 1 = reassigned state (I'M HERE enabled even with check-ins)
  Future<int?> getVolunteerReassignmentState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt('volunteer_reassignment_state');
    } catch (e) {
      print('Error getting volunteer reassignment state: $e');
      return null;
    }
  }

  /// Set the volunteer reassignment state
  /// null = default state (I'M HERE disabled if has check-ins)
  /// 1 = reassigned state (I'M HERE enabled even with check-ins)
  Future<void> setVolunteerReassignmentState(int? state) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (state == null) {
        await prefs.remove('volunteer_reassignment_state');
      } else {
        await prefs.setInt('volunteer_reassignment_state', state);
      }
    } catch (e) {
      print('Error setting volunteer reassignment state: $e');
    }
  }

  /// Get the last known queue state for a site (user-specific for explorers)
  Future<bool> getLastQueueState(String siteId, {bool isUserSpecific = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final user = _auth.currentUser;
      
      String cacheKey;
      if (isUserSpecific && user != null) {
        // User-specific cache for explorer queue status
        cacheKey = 'user_queue_states_${user.uid}';
      } else {
        // Site-wide cache for volunteer queue status
        cacheKey = 'site_queue_states';
      }
      
      print('CheckInService: Getting queue state with cacheKey=$cacheKey, siteId=$siteId');
      
      final statesJson = prefs.getString(cacheKey) ?? '{}';
      final states = jsonDecode(statesJson) as Map<String, dynamic>;
      
      print('CheckInService: Cache contents: $statesJson');
      
      // Default to false (NON-QUEUE) if no saved state
      final hasQueue = states[siteId]?['hasQueue'] ?? false;
      print('CheckInService: Returning hasQueue=$hasQueue for site $siteId');
      return hasQueue;
    } catch (e) {
      print('Error getting last queue state for site $siteId: $e');
      return false;
    }
  }

  /// Save current queue state for a site (user-specific for explorers)
  Future<void> setLastQueueState(String siteId, bool hasQueue, {int? explorerCount, bool isUserSpecific = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final user = _auth.currentUser;
      
      String cacheKey;
      if (isUserSpecific && user != null) {
        // User-specific cache for explorer queue status
        cacheKey = 'user_queue_states_${user.uid}';
      } else {
        // Site-wide cache for volunteer queue status
        cacheKey = 'site_queue_states';
      }
      
      final statesJson = prefs.getString(cacheKey) ?? '{}';
      final states = jsonDecode(statesJson) as Map<String, dynamic>;
      
      states[siteId] = {
        'hasQueue': hasQueue,
        'lastUpdated': DateTime.now().toIso8601String(),
        'explorerCount': explorerCount ?? 0,
      };
      
      await prefs.setString(cacheKey, jsonEncode(states));
      print('Saved queue state for site $siteId: hasQueue=$hasQueue, explorerCount=${explorerCount ?? 0}, userSpecific=$isUserSpecific');
    } catch (e) {
      print('Error setting last queue state for site $siteId: $e');
    }
  }

  /// Get the first checked-in site ID (persistent state)
  Future<String?> getFirstCheckedInSiteId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('first_checked_in_site_id');
    } catch (e) {
      print('Error getting first checked-in site ID: $e');
      return null;
    }
  }

  /// Get the last checked-in site ID from user profile
  Future<String?> getLastCheckedInSiteId() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return null;

      final doc = await _firestore
          .collection('users')
          .doc(user.uid)
          .get();

      if (doc.exists) {
        final data = doc.data() as Map<String, dynamic>;
        return data['lastCheckInSiteId'] as String?;
      }
      return null;
    } catch (e) {
      print('Error getting last checked-in site ID: $e');
      return null;
    }
  }

  /// Get the last volunteer check-in site ID for volunteers
  Future<String?> getLastVolunteerCheckInSiteId() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return null;

      // Query the volunteerCheckIn collection for this user's most recent check-in
      final querySnapshot = await _firestore
          .collection('volunteerCheckIn')
          .where('volunteerId', isEqualTo: user.uid)
          .orderBy('timestamp', descending: true)
          .limit(1)
          .get();

      if (querySnapshot.docs.isNotEmpty) {
        final data = querySnapshot.docs.first.data() as Map<String, dynamic>;
        return data['siteId'] as String?;
      }
      return null;
    } catch (e) {
      print('Error getting last volunteer check-in site ID: $e');
      
      // Handle authentication errors specifically
      if (e.toString().contains('UNAUTHENTICATED') || 
          e.toString().contains('INVALID_REFRESH_TOKEN')) {
        print('Authentication error detected, user may need to sign in again');
        // Don't throw - let the calling code handle gracefully
      }
      
      return null;
    }
  }

  /// Set the first checked-in site ID (persistent state)
  Future<void> setFirstCheckedInSiteId(String? siteId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (siteId != null) {
        await prefs.setString('first_checked_in_site_id', siteId);
        print('First checked-in site ID set to: $siteId');
      } else {
        await prefs.remove('first_checked_in_site_id');
        print('First checked-in site ID cleared');
      }
    } catch (e) {
      print('Error setting first checked-in site ID: $e');
    }
  }

  /// Ensure first checked-in site ID is properly set for existing users
  Future<void> ensureFirstCheckedInSiteId() async {
    try {
      // Check if already set
      final existingFirstSiteId = await getFirstCheckedInSiteId();
      if (existingFirstSiteId != null) {
        print('First checked-in site ID already set: $existingFirstSiteId');
        return;
      }

      // Not set, look up from Firestore
      final user = _auth.currentUser;
      if (user == null) return;

      // Check both explorer and volunteer check-ins to find the first site
      String? firstSiteId;
      
      // 1. Check explorer check-ins first
      final explorerQuerySnapshot = await _firestore
          .collection('checkIns')
          .where('explorerId', isEqualTo: user.uid)
          .where('isAppUser', isEqualTo: true)
          .orderBy('sequence')
          .limit(1)
          .get();

      if (explorerQuerySnapshot.docs.isNotEmpty) {
        final data = explorerQuerySnapshot.docs.first.data();
        firstSiteId = data['siteId'] as String;
        print('Found first site from explorer check-ins: $firstSiteId');
      } else {
        // 2. If no explorer check-ins, check volunteer check-ins
        final volunteerQuerySnapshot = await _firestore
            .collection('volunteerCheckIn')
            .where('volunteerId', isEqualTo: user.uid)
            .orderBy('timestamp', descending: false)
            .limit(1)
            .get();

        if (volunteerQuerySnapshot.docs.isNotEmpty) {
          final data = volunteerQuerySnapshot.docs.first.data();
          firstSiteId = data['siteId'] as String;
          print('Found first site from volunteer check-ins: $firstSiteId');
        }
      }

      if (firstSiteId != null) {
        await setFirstCheckedInSiteId(firstSiteId);
        print('Migrated first checked-in site ID from Firestore: $firstSiteId');
      } else {
        print('No check-ins found in either collection for user');
      }
    } catch (e) {
      print('Error ensuring first checked-in site ID: $e');
    }
  }

  /// Ensure volunteer checked-in state is properly synchronized with Firestore data
  Future<void> ensureVolunteerCheckedInState() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return;

      // Check if user is a volunteer or admin
      final isVolunteerUser = await isVolunteer();
      final isAdminUser = await isAdmin();
      final isVolunteerOrAdminUser = isVolunteerUser || isAdminUser;
      
      if (!isVolunteerOrAdminUser) {
        print('User is not a volunteer/admin, skipping volunteer state sync');
        return;
      }

      // Check current state in SharedPreferences
      final currentState = await getVolunteerCheckedInState();
      print('Current volunteer checked-in state in SharedPreferences: $currentState');

      // Check if volunteer has any check-ins in Firestore
      final volunteerCheckInsQuery = await _firestore
          .collection('volunteerCheckIn')
          .where('volunteerId', isEqualTo: user.uid)
          .limit(1)
          .get();

      final hasVolunteerCheckIns = volunteerCheckInsQuery.docs.isNotEmpty;
      print('Volunteer has check-ins in Firestore: $hasVolunteerCheckIns');

      // Sync the state: if there are check-ins in Firestore, state should be true
      if (hasVolunteerCheckIns && !currentState) {
        print('Syncing volunteer checked-in state: setting to true (found check-ins in Firestore)');
        await setVolunteerCheckedInState(true);
      } else if (!hasVolunteerCheckIns && currentState) {
        print('Syncing volunteer checked-in state: setting to false (no check-ins in Firestore)');
        await setVolunteerCheckedInState(false);
      } else {
        print('Volunteer checked-in state is already in sync');
      }
    } catch (e) {
      print('Error ensuring volunteer checked-in state: $e');
    }
  }

  /// Check if user has ever hit "I'M HERE" or has any check-ins
  /// This determines if the OPENED tab should be shown
  Future<bool> hasUserEverCheckedIn() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      // Wait for authentication to be ready
      await _waitForAuthReady();

      // Check if user has any check-ins (from either collection)
      final userCheckIns = await getUserCheckIns();
      final hasCheckIns = userCheckIns.isNotEmpty;
      
      // Also check if user has ever been "here" at a location
      // This covers the case where they hit "I'M HERE" but didn't complete check-in
      final hasBeenHere = await _hasUserEverBeenHere();
      
      print('CheckInService: User has check-ins: $hasCheckIns, has been here: $hasBeenHere');
      
      return hasCheckIns || hasBeenHere;
    } catch (e) {
      print('Error checking if user has ever checked in: $e');
      return false;
    }
  }

  /// Check if user has ever been "here" at any location
  /// This is stored in SharedPreferences as current_here_location history
  Future<bool> _hasUserEverBeenHere() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      
      // Check if there's a current here location
      final currentHere = prefs.getString('current_here_location');
      if (currentHere != null && currentHere.isNotEmpty) {
        return true;
      }
      
      // Check if there's a first checked-in site ID (indicates they've been somewhere)
      final firstSiteId = prefs.getString('first_checked_in_site_id');
      if (firstSiteId != null && firstSiteId.isNotEmpty) {
        return true;
      }
      
      return false;
    } catch (e) {
      print('Error checking if user has ever been here: $e');
      return false;
    }
  }

  /// Check if I'M HERE buttons should be disabled for volunteers based on new reassignment logic
  /// Returns true if buttons should be disabled
  Future<bool> shouldDisableImHereForVolunteer() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      // Check if user is a volunteer or admin
      final isVolunteerUser = await isVolunteer();
      final isAdminUser = await isAdmin();
      final isVolunteerOrAdminUser = isVolunteerUser || isAdminUser;
      
      if (!isVolunteerOrAdminUser) {
        return false; // Not a volunteer, don't disable
      }

      // Check if volunteer has any check-ins
      final userCheckIns = await getUserCheckIns();
      final hasCheckIns = userCheckIns.isNotEmpty;
      
      if (!hasCheckIns) {
        // No check-ins = I'M HERE always enabled
        print('Volunteer has no check-ins, I\'M HERE enabled');
        return false;
      }

      // Has check-ins - check reassignment state
      final reassignmentState = await getVolunteerReassignmentState();
      
      if (reassignmentState == null) {
        // Default state with check-ins = I'M HERE disabled
        print('Volunteer has check-ins and reassignmentState=null, I\'M HERE disabled');
        return true;
      } else if (reassignmentState == 1) {
        // Reassigned state with check-ins = I'M HERE enabled
        print('Volunteer has check-ins and reassignmentState=1, I\'M HERE enabled');
        return false;
      }

      // Fallback to disabled for safety
      return true;
    } catch (e) {
      print('Error checking if I\'M HERE should be disabled: $e');
      return false; // Don't disable on error
    }
  }

  /// Check if user has already been checked in at a specific site
  Future<bool> hasBeenCheckedInAtSite(String siteId) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      // Check if user is a volunteer or admin
      final isVolunteerUser = await isVolunteer();
      final isAdminUser = await isAdmin();
      final isVolunteerOrAdminUser = isVolunteerUser || isAdminUser;

      if (isVolunteerOrAdminUser) {
        // For volunteers/admins, check volunteerCheckIn collection
        final volunteerQuerySnapshot = await _firestore
            .collection('volunteerCheckIn')
            .where('volunteerId', isEqualTo: user.uid)
            .where('siteId', isEqualTo: siteId)
            .limit(1)
            .get();

        return volunteerQuerySnapshot.docs.isNotEmpty;
      } else {
        // For explorers, check checkIns collection
        final querySnapshot = await _firestore
            .collection('checkIns')
            .where('explorerId', isEqualTo: user.uid)
            .where('isAppUser', isEqualTo: true)
            .where('siteId', isEqualTo: siteId)
            .limit(1)
            .get();

        return querySnapshot.docs.isNotEmpty;
      }
    } catch (e) {
      print('Error checking if user has been checked in at site: $e');
      return false;
    }
  }

  /// Mark user as "here" at a specific site
  Future<bool> markAsHere(String siteId) async {
    try {
      print('=== markAsHere called for site: $siteId ===');
      final user = _auth.currentUser;
      if (user == null) {
        print('No user found, returning false');
        return false;
      }
      print('User found: ${user.uid}');

      // Check if user has already been checked in at this site
      final alreadyCheckedIn = await hasBeenCheckedInAtSite(siteId);
      print('Already checked in: $alreadyCheckedIn');
      if (alreadyCheckedIn) {
        print('User has already been checked in at site $siteId');
        return false; // Don't add to queue if already checked in
      }

      // Check if user is already "here" at a different site and clean up if needed
      final currentHereLocation = await getCurrentHereLocation();
      if (currentHereLocation != null && currentHereLocation != siteId) {
        print('User is already at site $currentHereLocation, cleaning up before switching to $siteId');
        await _cleanupPreviousSite(currentHereLocation);
      }

      // Set new "here" location
      print('Setting current here location to: $siteId');
      await setCurrentHereLocation(siteId);

      // Check if user is volunteer or admin
      final isVolunteerUser = await isVolunteer();
      final isAdminUser = await isAdmin();
      final isVolunteerOrAdminUser = isVolunteerUser || isAdminUser;
      print('Is volunteer: $isVolunteerUser, Is admin: $isAdminUser');

      // Get user's random color
      final userRandomColor = await _getUserRandomColor();
      print('User random color: $userRandomColor');

      // Get party size and ensure it's set in user profile if not already set
      int partySize = await _getUserPartySize();
      
      // Add to check-in queue in Firestore
      print('Adding to check-in queue...');
      await _firestore
          .collection('sites')
          .doc(siteId)
          .collection('checkInQueue')
          .doc(user.uid)
          .set({
        'userId': user.uid,
        'greetingName': await _getUserGreetingName(),
        'partySize': partySize,
        'timestamp': FieldValue.serverTimestamp(),
        'assignedColor': userRandomColor,
        'status': 'waiting',
        'isVolunteer': isVolunteerOrAdminUser, // Store volunteer/admin status directly
      });
      print('Added to check-in queue successfully');

      // If user is a volunteer or admin, also create a record in volunteerCheckIn collection
      // and set the volunteer checked-in state
      if (isVolunteerOrAdminUser) {
        print('Creating volunteer check-in record...');
        await _firestore.collection('volunteerCheckIn').add({
          'volunteerId': user.uid,
          'siteId': siteId,
          'siteName': await _getSiteName(siteId),
          'timestamp': FieldValue.serverTimestamp(),
          'greetingName': await _getUserGreetingName(),
        });
        print('Volunteer check-in record created successfully');
        
        // Set volunteer checked-in state to true
        await setVolunteerCheckedInState(true);
        print('Volunteer checked-in state set to true');
        
        // Reset reassignment state to null (default state)
        await setVolunteerReassignmentState(null);
        print('Volunteer reassignment state reset to null');
      }

      print('markAsHere completed successfully, returning true');
      return true;
    } catch (e) {
      print('Error marking as here: $e');
      return false;
    }
  }

  /// Get user's greeting name from their profile
  Future<String> _getUserGreetingName() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return 'Anonymous';

      final doc = await _firestore
          .collection('users')
          .doc(user.uid)
          .get();

      if (doc.exists) {
        final data = doc.data() as Map<String, dynamic>;
        return data['greetingName'] ?? 'Anonymous';
      }
      return 'Anonymous';
    } catch (e) {
      return 'Anonymous';
    }
  }

  /// Get site name from siteId
  Future<String> _getSiteName(String siteId) async {
    try {
      final doc = await _firestore.collection('sites').doc(siteId).get();
      if (doc.exists) {
        final data = doc.data() as Map<String, dynamic>;
        // Check for both 'name' and 'siteName' fields to handle different data structures
        return data['name'] ?? data['siteName'] ?? 'Unknown Site';
      }
      return 'Unknown Site';
    } catch (e) {
      print('Error getting site name: $e');
      return 'Unknown Site';
    }
  }

  /// Get user's party size from their profile
  Future<int> _getUserPartySize() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return 1;

      final doc = await _firestore
          .collection('users')
          .doc(user.uid)
          .get();

      if (doc.exists) {
        final data = doc.data() as Map<String, dynamic>;
        final partySize = data['partySize'] as int?;
        return partySize ?? 1; // Default to 1 if not set
      }
      return 1;
    } catch (e) {
      print('Error getting user party size: $e');
      return 1;
    }
  }

  /// Get user's random color from their profile
  Future<String> _getUserRandomColor() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return _generateRandomColor();

      final doc = await _firestore
          .collection('users')
          .doc(user.uid)
          .get();

      if (doc.exists) {
        final data = doc.data() as Map<String, dynamic>;
        final randomColor = data['randomColor'] as String?;
        if (randomColor != null) {
          return randomColor;
        }
      }
      
      // Fallback to generating a new color if user doesn't have one
      return _generateRandomColor();
    } catch (e) {
      print('Error getting user random color: $e');
      return _generateRandomColor();
    }
  }

  /// Generate a random bright color for visual linking (fallback method)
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

  /// Get the assigned color for the current user at a specific site
  Future<String?> getAssignedColor(String siteId) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return null;

      final doc = await _firestore
          .collection('sites')
          .doc(siteId)
          .collection('checkInQueue')
          .doc(user.uid)
          .get();

      if (doc.exists) {
        final data = doc.data() as Map<String, dynamic>;
        return data['assignedColor'] as String?;
      }
      return null;
    } catch (e) {
      print('Error getting assigned color: $e');
      return null;
    }
  }

  /// Remove user from check-in queue (when they leave without checking in)
  Future<void> removeFromQueue(String siteId) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return;

      // Check if user is a volunteer or admin before removing from queue
      final isVolunteerOrAdminUser = await isVolunteerOrAdmin();

      await _firestore
          .collection('sites')
          .doc(siteId)
          .collection('checkInQueue')
          .doc(user.uid)
          .delete();

      // Clear the "here" location if it matches
      final currentLocation = await getCurrentHereLocation();
      if (currentLocation == siteId) {
        await setCurrentHereLocation(null);
      }

      // If user is a volunteer or admin, also reset their checked-in state
      if (isVolunteerOrAdminUser) {
        await setVolunteerCheckedInState(false);
        print('Volunteer checked-in state reset to false');
      }
    } catch (e) {
      print('Error removing from queue: $e');
    }
  }

  /// Clean up user's presence at a previous site (used when switching sites)
  Future<void> _cleanupPreviousSite(String siteId) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return;

      print('Cleaning up previous site: $siteId');

      // Remove from check-in queue at the previous site
      await _firestore
          .collection('sites')
          .doc(siteId)
          .collection('checkInQueue')
          .doc(user.uid)
          .delete();

      // If user was a volunteer or admin, also clean up volunteer check-in record and reset state
      final isVolunteerOrAdminUser = await isVolunteerOrAdmin();
      if (isVolunteerOrAdminUser) {
        // Find and remove volunteer check-in record for this site
        final volunteerCheckInQuery = await _firestore
            .collection('volunteerCheckIn')
            .where('volunteerId', isEqualTo: user.uid)
            .where('siteId', isEqualTo: siteId)
            .get();

        for (var doc in volunteerCheckInQuery.docs) {
          await doc.reference.delete();
        }

        // Reset volunteer checked-in state when cleaning up previous site
        await setVolunteerCheckedInState(false);
        print('Volunteer checked-in state reset during site cleanup');
      }

      print('Cleanup completed for site: $siteId');
    } catch (e) {
      print('Error cleaning up previous site: $e');
    }
  }

  /// Check if user is a volunteer for the current year
  Future<bool> isVolunteer() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      final doc = await _firestore
          .collection('users')
          .doc(user.uid)
          .get();

      if (doc.exists) {
        final data = doc.data() as Map<String, dynamic>;
        final roles = data['roles'] as Map<String, dynamic>? ?? {};
        final currentYear = DateTime.now().year;
        return roles['volunteer_$currentYear'] == true;
      }
      return false;
    } catch (e) {
      print('Error checking volunteer status: $e');
      return false;
    }
  }

  /// Check if user is an admin for the current year
  Future<bool> isAdmin() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      final doc = await _firestore
          .collection('users')
          .doc(user.uid)
          .get();

      if (doc.exists) {
        final data = doc.data() as Map<String, dynamic>;
        final roles = data['roles'] as Map<String, dynamic>? ?? {};
        final currentYear = DateTime.now().year;
        return roles['admin_$currentYear'] == true;
      }
      return false;
    } catch (e) {
      print('Error checking admin status: $e');
      return false;
    }
  }

  /// Check if user is a volunteer or admin for the current year
  Future<bool> isVolunteerOrAdmin() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      final doc = await _firestore
          .collection('users')
          .doc(user.uid)
          .get();

      if (doc.exists) {
        final data = doc.data() as Map<String, dynamic>;
        final roles = data['roles'] as Map<String, dynamic>? ?? {};
        final currentYear = DateTime.now().year;
        return roles['volunteer_$currentYear'] == true || roles['admin_$currentYear'] == true;
      }
      return false;
    } catch (e) {
      print('Error checking volunteer/admin status: $e');
      return false;
    }
  }

  /// Get the current user's role (volunteer, explorer, or admin)
  Future<String> getCurrentUserRole() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return 'explorer';

      final doc = await _firestore
          .collection('users')
          .doc(user.uid)
          .get();

      if (doc.exists) {
        final data = doc.data() as Map<String, dynamic>;
        final roles = data['roles'] as Map<String, dynamic>? ?? {};
        final currentYear = DateTime.now().year;
        
        if (roles['admin_$currentYear'] == true) {
          return 'admin';
        } else if (roles['volunteer_$currentYear'] == true) {
          return 'volunteer';
        }
      }
      return 'explorer';
    } catch (e) {
      print('Error getting current user role: $e');
      return 'explorer';
    }
  }

  /// Update user role between volunteer and explorer
  /// Admins cannot change their role through this method
  /// Uses RoleChangeService to handle complex role transition logic
  Future<bool> updateUserRole(String newRole) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      // Only allow switching between volunteer and explorer
      if (newRole != 'volunteer' && newRole != 'explorer') {
        print('Invalid role: $newRole. Only volunteer and explorer are allowed.');
        return false;
      }

      // Create a new RoleChangeService instance for this operation
      final roleChangeService = RoleChangeService();
      
      // Check if user can change roles
      final canChange = await roleChangeService.canChangeRole();
      if (!canChange) {
        print('User cannot change roles');
        return false;
      }

      // Get current role
      final currentRole = await roleChangeService.getCurrentRole();
      
      // If no current role is set, this might be a new user setting their initial role
      if (currentRole == null) {
        print('No current role found - setting initial role to $newRole');
        
        // Set initial role directly
        final currentYear = DateTime.now().year;
        final userDoc = await _firestore.collection('users').doc(user.uid).get();
        
        if (!userDoc.exists) {
          print('User document does not exist');
          return false;
        }
        
        final userData = userDoc.data() as Map<String, dynamic>? ?? {};
        Map<String, dynamic> roles = userData['roles'] as Map<String, dynamic>? ?? {};
        
        // Set the new role
        if (newRole == 'volunteer') {
          roles['volunteer_$currentYear'] = true;
          roles['explorer_$currentYear'] = false;
        } else if (newRole == 'explorer') {
          roles['explorer_$currentYear'] = true;
          roles['volunteer_$currentYear'] = false;
        } else {
          print('Invalid role: $newRole');
          return false;
        }
        
        // Update user role in Firestore
        try {
          await _firestore.collection('users').doc(user.uid).update({
            'roles': roles,
          });
          print('Successfully set initial role to $newRole');
          await clearUserSpecificPreferences();
          return true;
        } catch (updateError) {
          print('Update failed, trying set with merge: $updateError');
          // If update fails, try using set with merge
          await _firestore.collection('users').doc(user.uid).set({
            'roles': roles,
          }, SetOptions(merge: true));
          print('Successfully set initial role to $newRole using merge');
          await clearUserSpecificPreferences();
          return true;
        }
      }

      // Don't allow admins to change their role
      if (currentRole == 'admin') {
        print('Admin users cannot change their role');
        return false;
      }

      // Handle role change using RoleChangeService
      bool success = false;
      if (currentRole == 'volunteer' && newRole == 'explorer') {
        success = await roleChangeService.changeVolunteerToExplorer();
      } else if (currentRole == 'explorer' && newRole == 'volunteer') {
        success = await roleChangeService.changeExplorerToVolunteer();
      } else if (currentRole == newRole) {
        // Same role, no change needed
        success = true;
      } else {
        print('Invalid role transition from $currentRole to $newRole');
        return false;
      }

      if (success) {
        print('User role updated from $currentRole to $newRole');
        // Clear user-specific preferences to ensure clean state
        await clearUserSpecificPreferences();
      }

      return success;
    } catch (e) {
      print('Error updating user role: $e');
      return false;
    }
  }

  /// Get waiting explorers at a site (for volunteers)
  Stream<QuerySnapshot> getWaitingExplorers(String siteId) {
    return _firestore
        .collection('sites')
        .doc(siteId)
        .collection('checkInQueue')
        .where('status', isEqualTo: 'waiting')
        .orderBy('timestamp')
        .snapshots();
  }

  /// Get volunteers at a site (for explorers)
  Stream<QuerySnapshot> getVolunteersAtSite(String siteId) {
    return _firestore
        .collection('sites')
        .doc(siteId)
        .collection('checkInQueue')
        .where('status', isEqualTo: 'waiting')
        .snapshots();
  }

  /// Check in an explorer (for volunteers)
  Future<bool> checkInExplorer({
    required String explorerId,
    required String siteId,
    required int partySize,
    required String siteName,
  }) async {
    try {
      final volunteer = _auth.currentUser;
      if (volunteer == null) return false;

      // Get the explorer's next sequence number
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

      // Get volunteer's greeting name and random color
      final volunteerDoc = await _firestore.collection('users').doc(volunteer.uid).get();
      String? volunteerGreetingName;
      String? volunteerRandomColor;
      
      if (volunteerDoc.exists) {
        final volunteerData = volunteerDoc.data() as Map<String, dynamic>;
        volunteerGreetingName = volunteerData['greetingName'] as String?;
        volunteerRandomColor = volunteerData['randomColor'] as String?;
        
      }

      // Create permanent check-in record
      final checkInData = {
        'explorerId': explorerId,
        'isAppUser': true,
        'volunteerId': volunteer.uid,
        'volunteerGreetingName': volunteerGreetingName, // Store volunteer's greeting name
        'volunteerRandomColor': volunteerRandomColor, // Store volunteer's random color
        'siteId': siteId,
        'siteName': siteName, // Add site name to the record
        'timestamp': FieldValue.serverTimestamp(),
        'partySize': partySize,
        'sequence': nextSequence,
      };
      
      await _firestore.collection('checkIns').add(checkInData);

      // Update user's denormalized data
      await _firestore.collection('users').doc(explorerId).update({
        'lastCheckInSiteId': siteId,
        'lastCheckInSiteName': siteName,
        'totalCheckIns_2025': FieldValue.increment(1),
      });

      // Remove from check-in queue
      await _firestore
          .collection('sites')
          .doc(siteId)
          .collection('checkInQueue')
          .doc(explorerId)
          .delete();

      return true;
    } catch (e) {
      print('Error checking in explorer: $e');
      return false;
    }
  }

  /// Get total check-ins for a volunteer
  Stream<QuerySnapshot> getVolunteerCheckIns() {
    final user = _auth.currentUser;
    if (user == null) {
      return Stream.empty();
    }

    return _firestore
        .collection('checkIns')
        .where('volunteerId', isEqualTo: user.uid)
        .snapshots();
  }

  /// Check if volunteer is currently locked (has an active "I'm here" state)
  Future<bool> isVolunteerLocked() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      // Check if user is a volunteer or admin
      final isVolunteerOrAdminUser = await isVolunteerOrAdmin();
      if (!isVolunteerOrAdminUser) return false;

      // Check if they have a current "here" location
      final currentHere = await getCurrentHereLocation();
      return currentHere != null;
    } catch (e) {
      print('Error checking volunteer lock status: $e');
      return false;
    }
  }

  /// Lock volunteer to a specific site (volunteer-specific behavior)
  Future<bool> lockVolunteerToSite(String siteId) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      // Check if user is a volunteer or admin
      final isVolunteerOrAdminUser = await isVolunteerOrAdmin();
      if (!isVolunteerOrAdminUser) return false;

      // Check if volunteer/admin is already locked to another site
      final currentHere = await getCurrentHereLocation();
      if (currentHere != null && currentHere != siteId) {
        print('Volunteer is already locked to site $currentHere');
        return false;
      }

      // Set the current here location (this locks the volunteer)
      await setCurrentHereLocation(siteId);
      return true;
    } catch (e) {
      print('Error locking volunteer to site: $e');
      return false;
    }
  }

  /// Unlock volunteer (clear their "I'm here" state)
  Future<void> unlockVolunteer() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return;

      // Check if user is a volunteer or admin
      final isVolunteerOrAdminUser = await isVolunteerOrAdmin();
      if (!isVolunteerOrAdminUser) return;

      // Get current location to remove from queue
      final currentHere = await getCurrentHereLocation();
      if (currentHere != null) {
        // Remove from check-in queue
        await removeFromQueue(currentHere);
      }

      // Clear the "here" location
      await setCurrentHereLocation(null);
    } catch (e) {
      print('Error unlocking volunteer: $e');
    }
  }
  
  // Defensive phone number method removed - conversion process is now robust
}
