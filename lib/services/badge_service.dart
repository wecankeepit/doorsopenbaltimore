import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class BadgeService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  /// Get check-in count for explorer (total sites they've been checked in to)
  /// This searches BOTH checkIns and volunteerCheckIn collections to handle role changes
  /// Also includes phone-based check-ins for converted no-app users
  Future<int> getExplorerCheckInCount() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return 0;


      // Count unique sites from ALL collections
      final uniqueSites = <String>{};

      // 1. Get sites from checkIns collection (when user was/is an explorer)
      final explorerQuerySnapshot = await _firestore
          .collection('checkIns')
          .where('explorerId', isEqualTo: user.uid)
          .where('isAppUser', isEqualTo: true)
          .get();

      for (var doc in explorerQuerySnapshot.docs) {
        final data = doc.data();
        final siteId = data['siteId'] as String;
        uniqueSites.add(siteId);
      }

      // 2. Get sites from volunteerCheckIn collection (when user was a volunteer)
      final volunteerQuerySnapshot = await _firestore
          .collection('volunteerCheckIn')
          .where('volunteerId', isEqualTo: user.uid)
          .get();

      for (var doc in volunteerQuerySnapshot.docs) {
        final data = doc.data();
        final siteId = data['siteId'] as String;
        uniqueSites.add(siteId);
      }

      // 3. Get sites from phone-based check-ins (for converted no-app users)
      final userDoc = await _firestore.collection('users').doc(user.uid).get();
      if (userDoc.exists) {
        final userData = userDoc.data() as Map<String, dynamic>;
        final convertedFromNonApp = userData['convertedFromNonApp'] as bool?;
        final phoneNumber = userData['phoneNumber'] as String?;
        
        if (convertedFromNonApp == true && phoneNumber != null) {
          
          // Generate multiple phone number formats to search (same logic as CheckInService)
          final phoneFormats = <String>[];
          phoneFormats.add(phoneNumber); // Original format (e.g., +17539512580)
          
          // Add 10-digit format (e.g., 7539512580)
          final digitsOnly = phoneNumber.replaceAll(RegExp(r'[^\d]'), '');
          if (digitsOnly.length >= 10) {
            phoneFormats.add(digitsOnly.substring(digitsOnly.length - 10));
          }
          
          // Add 11-digit format (e.g., 17539512580)
          if (digitsOnly.length == 11) {
            phoneFormats.add(digitsOnly);
          }
          
          
          // Search for check-ins with each phone number format
          for (String phoneFormat in phoneFormats) {
            try {
              final phoneCheckInsSnapshot = await _firestore
                  .collection('checkIns')
                  .where('phoneNumber', isEqualTo: phoneFormat)
                  .where('noAppUser', isEqualTo: true)
                  .get();

              print('BadgeService: Found ${phoneCheckInsSnapshot.docs.length} phone-based check-ins for format: $phoneFormat');
              for (var doc in phoneCheckInsSnapshot.docs) {
                final data = doc.data();
                final siteId = data['siteId'] as String;
                uniqueSites.add(siteId);
              }
            } catch (e) {
              print('BadgeService: Error querying checkIns for phone "$phoneFormat": $e');
              // Continue with other formats if one fails
            }
          }
        } else {
          print('BadgeService: User is not converted from no-app or has no phone number');
        }
      } else {
        print('BadgeService: User document does not exist');
      }

      print('BadgeService: Total unique sites found: ${uniqueSites.length}');
      return uniqueSites.length;
    } catch (e) {
      print('BadgeService: Error getting explorer check-in count: $e');
      print('BadgeService: Error type: ${e.runtimeType}');
      return 0;
    }
  }

  /// Get check-in count for volunteer (total explorers they've checked in)
  Future<int> getVolunteerCheckInCount() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return 0;

      final querySnapshot = await _firestore
          .collection('checkIns')
          .where('volunteerId', isEqualTo: user.uid)
          .get();

      // Sum up party sizes to get total number of explorers checked in
      int total = 0;
      for (var doc in querySnapshot.docs) {
        final data = doc.data();
        final partySize = data['partySize'] as int? ?? 1;
        total += partySize;
      }

      return total;
    } catch (e) {
      print('Error getting volunteer check-in count: $e');
      return 0;
    }
  }

  /// Get star rating count (total sites user has rated)
  Future<int> getStarRatingCount() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return 0;

      print('BadgeService: Getting star rating count for user: ${user.uid}');
      print('BadgeService: User email: ${user.email}');

      final querySnapshot = await _firestore
          .collection('ratings')
          .where('userId', isEqualTo: user.uid)
          .get();

      print('BadgeService: Found ${querySnapshot.docs.length} ratings for user');
      
      // Filter out invalid ratings and count only valid ones
      int validRatingCount = 0;
      
      for (var doc in querySnapshot.docs) {
        final data = doc.data();
        print('BadgeService: Rating doc ${doc.id}: $data');
        
        // Validate rating document
        final rating = data['rating'] as int?;
        final siteId = data['siteId'] as String?;
        final userId = data['userId'] as String?;
        
        // Only count ratings that have valid data and are from the current user
        if (rating != null && rating > 0 && siteId != null && userId == user.uid) {
          validRatingCount++;
          print('BadgeService: Valid rating found - siteId: $siteId, rating: $rating');
        } else {
          print('BadgeService: Invalid rating found - rating: $rating, siteId: $siteId, userId: $userId');
        }
      }

      print('BadgeService: Valid rating count: $validRatingCount');
      return validRatingCount;
    } catch (e) {
      print('BadgeService: Error getting star rating count: $e');
      return 0;
    }
  }

  /// Check if volunteer has any waiting explorers in their queue
  Future<bool> hasWaitingExplorers() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      // Get the volunteer's current site
      final volunteerCheckInQuery = await _firestore
          .collection('volunteerCheckIn')
          .where('volunteerId', isEqualTo: user.uid)
          .orderBy('timestamp', descending: true)
          .limit(1)
          .get();

      if (volunteerCheckInQuery.docs.isEmpty) return false;

      final volunteerSiteId = volunteerCheckInQuery.docs.first.data()['siteId'] as String;

      // Check if there are any explorers waiting at this site
      final waitingQueueQuery = await _firestore
          .collection('sites')
          .doc(volunteerSiteId)
          .collection('checkInQueue')
          .get();

      return waitingQueueQuery.docs.isNotEmpty;
    } catch (e) {
      print('Error checking waiting explorers: $e');
      return false;
    }
  }

  /// Stream for explorer check-in count (real-time updates)
  /// This combines streams from BOTH checkIns and volunteerCheckIn collections
  /// Also includes phone-based check-ins for converted no-app users
  Stream<int> getExplorerCheckInCountStream() {
    final user = _auth.currentUser;
    if (user == null) {
      return Stream.value(0);
    }

    // Use explorer stream as primary stream and fetch volunteer data as needed
    final explorerStream = _firestore
        .collection('checkIns')
        .where('explorerId', isEqualTo: user.uid)
        .where('isAppUser', isEqualTo: true)
        .snapshots();

    // Combine both streams and count unique sites
    return explorerStream.asyncMap((explorerSnapshot) async {
      final volunteerSnapshot = await _firestore
          .collection('volunteerCheckIn')
          .where('volunteerId', isEqualTo: user.uid)
          .get();

      final uniqueSites = <String>{};

      // Add sites from explorer collection
      for (var doc in explorerSnapshot.docs) {
        final data = doc.data();
        final siteId = data['siteId'] as String;
        uniqueSites.add(siteId);
      }

      // Add sites from volunteer collection
      for (var doc in volunteerSnapshot.docs) {
        final data = doc.data();
        final siteId = data['siteId'] as String;
        uniqueSites.add(siteId);
      }

      // Add sites from phone-based check-ins (for converted no-app users)
      final userDoc = await _firestore.collection('users').doc(user.uid).get();
      if (userDoc.exists) {
        final userData = userDoc.data() as Map<String, dynamic>;
        final convertedFromNonApp = userData['convertedFromNonApp'] as bool?;
        final phoneNumber = userData['phoneNumber'] as String?;
        
        if (convertedFromNonApp == true && phoneNumber != null) {
          // Generate multiple phone number formats to search (same logic as CheckInService)
          final phoneFormats = <String>[];
          phoneFormats.add(phoneNumber); // Original format (e.g., +17539512580)
          
          // Add 10-digit format (e.g., 7539512580)
          final digitsOnly = phoneNumber.replaceAll(RegExp(r'[^\d]'), '');
          if (digitsOnly.length >= 10) {
            phoneFormats.add(digitsOnly.substring(digitsOnly.length - 10));
          }
          
          // Add 11-digit format (e.g., 17539512580)
          if (digitsOnly.length == 11) {
            phoneFormats.add(digitsOnly);
          }
          
          // Search for check-ins with each phone number format
          for (String phoneFormat in phoneFormats) {
            try {
              final phoneCheckInsSnapshot = await _firestore
                  .collection('checkIns')
                  .where('phoneNumber', isEqualTo: phoneFormat)
                  .where('noAppUser', isEqualTo: true)
                  .get();

              for (var doc in phoneCheckInsSnapshot.docs) {
                final data = doc.data();
                final siteId = data['siteId'] as String;
                uniqueSites.add(siteId);
              }
            } catch (e) {
              // Continue with other formats if one fails
            }
          }
        }
      }

      return uniqueSites.length;
    });
  }

  /// Stream for volunteer check-in count (real-time updates)
  Stream<int> getVolunteerCheckInCountStream() {
    final user = _auth.currentUser;
    if (user == null) {
      return Stream.value(0);
    }

    return _firestore
        .collection('checkIns')
        .where('volunteerId', isEqualTo: user.uid)
        .snapshots()
        .map((querySnapshot) {
      int total = 0;
      for (var doc in querySnapshot.docs) {
        final data = doc.data();
        final partySize = data['partySize'] as int? ?? 1;
        total += partySize;
      }
      return total;
    });
  }

  /// Stream for star rating count (real-time updates)
  Stream<int> getStarRatingCountStream() {
    final user = _auth.currentUser;
    if (user == null) {
      return Stream.value(0);
    }

    print('BadgeService: Setting up star rating count stream for user: ${user.uid}');

    return _firestore
        .collection('ratings')
        .where('userId', isEqualTo: user.uid)
        .snapshots()
        .map((querySnapshot) {
      print('BadgeService: Star rating stream update - found ${querySnapshot.docs.length} ratings');
      
      // Filter out invalid ratings and count only valid ones
      int validRatingCount = 0;
      
      for (var doc in querySnapshot.docs) {
        final data = doc.data();
        print('BadgeService: Stream rating doc ${doc.id}: $data');
        
        // Validate rating document
        final rating = data['rating'] as int?;
        final siteId = data['siteId'] as String?;
        final userId = data['userId'] as String?;
        
        // Only count ratings that have valid data and are from the current user
        if (rating != null && rating > 0 && siteId != null && userId == user.uid) {
          validRatingCount++;
          print('BadgeService: Valid stream rating found - siteId: $siteId, rating: $rating');
        } else {
          print('BadgeService: Invalid stream rating found - rating: $rating, siteId: $siteId, userId: $userId');
        }
      }
      
      print('BadgeService: Valid stream rating count: $validRatingCount');
      return validRatingCount;
    });
  }


  /// Stream for chat message count (real-time updates)
  Stream<int> getChatMessageCountStream() {
    final user = _auth.currentUser;
    if (user == null) {
      return Stream.value(0);
    }

    // First get user info to determine admin status
    return _firestore
        .collection('users')
        .doc(user.uid)
        .get()
        .asStream()
        .asyncExpand((userDoc) {
      if (!userDoc.exists) {
        return Stream.value(0);
      }
      
      final userData = userDoc.data() as Map<String, dynamic>;
      final roles = userData['roles'] as Map<String, dynamic>? ?? {};
      final currentYear = DateTime.now().year;
      final isAdmin = roles['admin_$currentYear'] == true;
      
      // Listen to groupChat collection for real-time updates
      return _firestore
          .collection('groupChat')
          .snapshots()
          .asyncMap((chatSnapshot) async {
        // Check if SOS is enabled
        final adminSettings = await _firestore
            .collection('adminSettings')
            .doc('groupChat')
            .get();
        final sosEnabled = adminSettings.data()?['sosEnabled'] ?? false;
        
        if (sosEnabled) {
          return 0;
        }
        
        int count;
        if (isAdmin) {
          // Admin sees all messages
          count = chatSnapshot.docs.length;
        } else {
          // Regular users see only visible and non-pending messages
          count = chatSnapshot.docs.where((doc) {
            final data = doc.data() as Map<String, dynamic>;
            return data['isVisible'] == true && data['isPendingModeration'] == false;
          }).length;
        }
        
        return count;
      });
    });
  }

  /// Get total count of sites for the current event year
  Future<int> getTotalSitesCount({int? eventYear}) async {
    try {
      eventYear ??= DateTime.now().year;
      
      final querySnapshot = await _firestore
          .collection('sites')
          .where('eventYear', isEqualTo: eventYear)
          .get();

      return querySnapshot.docs.length;
    } catch (e) {
      print('Error getting total sites count: $e');
      return 0;
    }
  }

  /// Get user-specific chat message count (messages posted by the current user)
  Future<int> getUserChatMessageCount() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return 0;

      final querySnapshot = await _firestore
          .collection('groupChat')
          .where('userId', isEqualTo: user.uid)
          .where('isVisible', isEqualTo: true)
          .where('isPendingModeration', isEqualTo: false)
          .get();

      return querySnapshot.docs.length;
    } catch (e) {
      print('Error getting user chat message count: $e');
      return 0;
    }
  }

  /// Stream for user-specific chat message count (real-time updates)
  Stream<int> getUserChatMessageCountStream() {
    final user = _auth.currentUser;
    if (user == null) {
      return Stream.value(0);
    }

    return _firestore
        .collection('groupChat')
        .where('userId', isEqualTo: user.uid)
        .where('isVisible', isEqualTo: true)
        .where('isPendingModeration', isEqualTo: false)
        .snapshots()
        .map((querySnapshot) => querySnapshot.docs.length);
  }

  /// Stream for waiting queue status (real-time updates for volunteers)
  Stream<bool> getWaitingQueueStatusStream() {
    final user = _auth.currentUser;
    if (user == null) {
      return Stream.value(false);
    }


    // Use a periodic timer to check queue status since asyncExpand might not work reliably
    return Stream.periodic(const Duration(seconds: 2))
        .asyncMap((_) async {
          try {
            // Get the volunteer's current site
            final volunteerQuery = await _firestore
                .collection('volunteerCheckIn')
                .where('volunteerId', isEqualTo: user.uid)
                .orderBy('timestamp', descending: true)
                .limit(1)
                .get();

            if (volunteerQuery.docs.isEmpty) {
              return false;
            }

            final volunteerSiteId = volunteerQuery.docs.first.data()['siteId'] as String;

            // Check if there are any explorers waiting at this site (excluding current user)
            final queueQuery = await _firestore
                .collection('sites')
                .doc(volunteerSiteId)
                .collection('checkInQueue')
                .get();

            // Filter out the current user from the queue count
            final otherUsersInQueue = queueQuery.docs.where((doc) => doc.id != user.uid).toList();
            final hasWaiting = otherUsersInQueue.isNotEmpty;
            
            return hasWaiting;
          } catch (e) {
            return false;
          }
        });
  }

  /// Clean up invalid rating documents for the current user
  /// This helps fix issues with phantom ratings for converted no-app users
  Future<int> cleanupInvalidRatings() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return 0;

      print('BadgeService: Cleaning up invalid ratings for user: ${user.uid}');

      final querySnapshot = await _firestore
          .collection('ratings')
          .where('userId', isEqualTo: user.uid)
          .get();

      int deletedCount = 0;
      
      for (var doc in querySnapshot.docs) {
        final data = doc.data();
        final rating = data['rating'] as int?;
        final siteId = data['siteId'] as String?;
        final userId = data['userId'] as String?;
        
        // Delete invalid ratings
        if (rating == null || rating <= 0 || siteId == null || userId != user.uid) {
          print('BadgeService: Deleting invalid rating doc ${doc.id}: $data');
          await doc.reference.delete();
          deletedCount++;
        }
      }

      print('BadgeService: Cleaned up $deletedCount invalid rating documents');
      return deletedCount;
    } catch (e) {
      print('BadgeService: Error cleaning up invalid ratings: $e');
      return 0;
    }
  }
}
