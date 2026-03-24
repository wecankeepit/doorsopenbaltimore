import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'rating_service.dart';

class RoleChangeService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final RatingService _ratingService = RatingService();

  /// Handle role change from volunteer to explorer
  /// - Preserves starred count (unchanged)
  /// - Updates checked-in count to number of sites available for starring
  /// - Ensures checked-in sites remain hidden from DOORS tab
  /// - Triggers reassignment logic to prevent zombie volunteers
  Future<bool> changeVolunteerToExplorer() async {
    try {
      final user = _auth.currentUser;
      if (user == null) {
        return false;
      }

      final currentYear = DateTime.now().year;
      
      
      // IMPORTANT: Trigger reassignment logic BEFORE converting to prevent zombie volunteers
      print('RoleChangeService: Triggering reassignment logic to prevent zombie volunteer...');
      
      // 1. Set reassignment state to 1 (enables I'M HERE buttons even with check-ins)
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('volunteer_reassignment_state', 1);
      print('RoleChangeService: Set volunteer reassignment state to 1');
      
      // 2. Remove volunteer from any check-in queues they might be in
      print('RoleChangeService: Removing volunteer from all check-in queues...');
      final sitesSnapshot = await _firestore.collection('sites').get();
      for (var siteDoc in sitesSnapshot.docs) {
        try {
          final queueDoc = await _firestore
              .collection('sites')
              .doc(siteDoc.id)
              .collection('checkInQueue')
              .doc(user.uid)
              .get();
          
          if (queueDoc.exists) {
            await _firestore
                .collection('sites')
                .doc(siteDoc.id)
                .collection('checkInQueue')
                .doc(user.uid)
                .delete();
            print('RoleChangeService: Removed volunteer from queue at site ${siteDoc.id}');
          }
        } catch (e) {
          print('RoleChangeService: Error removing from queue at site ${siteDoc.id}: $e');
          // Continue with other sites
        }
      }
      
      // 3. Clear volunteer's "here" location
      await prefs.remove('current_here_location');
      print('RoleChangeService: Cleared volunteer current here location');
      
      // 4. Clear volunteer checked-in state
      await prefs.setBool('volunteer_checked_in_state', false);
      print('RoleChangeService: Cleared volunteer checked-in state');
      
      // Now proceed with the role conversion
      // First, check if the user document exists and has a roles field
      final userDoc = await _firestore.collection('users').doc(user.uid).get();
      if (!userDoc.exists) {
        print('RoleChangeService: User document does not exist');
        return false;
      }
      
      final userData = userDoc.data();
      if (userData == null) {
        print('RoleChangeService: User document has no data');
        return false;
      }
      
      // Ensure roles field exists
      Map<String, dynamic> roles = userData['roles'] as Map<String, dynamic>? ?? {};
      
      // Update roles
      roles['volunteer_$currentYear'] = false;
      roles['explorer_$currentYear'] = true;
      
      // Update user role in Firestore
      try {
        await _firestore.collection('users').doc(user.uid).update({
          'roles': roles,
        });
      } catch (updateError) {
        print('RoleChangeService: Update failed, trying set with merge: $updateError');
        // If update fails, try using set with merge
        await _firestore.collection('users').doc(user.uid).set({
          'roles': roles,
        }, SetOptions(merge: true));
      }

      print('RoleChangeService: Successfully changed volunteer to explorer with reassignment logic triggered');
      return true;
    } catch (e) {
      print('RoleChangeService: Error changing volunteer to explorer: $e');
      print('RoleChangeService: Error type: ${e.runtimeType}');
      print('RoleChangeService: Error details: ${e.toString()}');
      return false;
    }
  }

  /// Handle role change from explorer to volunteer
  /// - Preserves starred count (unchanged)
  /// - Preserves checked-in count (unchanged)
  /// - Ensures checked-in sites remain hidden from DOORS tab
  Future<bool> changeExplorerToVolunteer() async {
    try {
      final user = _auth.currentUser;
      if (user == null) {
        return false;
      }

      final currentYear = DateTime.now().year;
      
      print('RoleChangeService: Attempting to change explorer to volunteer for user ${user.uid}');
      print('RoleChangeService: Current year: $currentYear');
      print('RoleChangeService: Updating roles: explorer_$currentYear = false, volunteer_$currentYear = true');
      
      // Force token refresh to ensure we have a valid token
      try {
        await user.getIdToken(true);
        print('RoleChangeService: Token refreshed successfully');
      } catch (tokenError) {
        print('RoleChangeService: Token refresh failed: $tokenError');
        return false;
      }
      
      // First, check if the user document exists and has a roles field
      final userDoc = await _firestore.collection('users').doc(user.uid).get();
      if (!userDoc.exists) {
        print('RoleChangeService: User document does not exist');
        return false;
      }
      
      final userData = userDoc.data();
      if (userData == null) {
        print('RoleChangeService: User document has no data');
        return false;
      }
      
      print('RoleChangeService: Current user data: $userData');
      
      // Ensure roles field exists
      Map<String, dynamic> roles = userData['roles'] as Map<String, dynamic>? ?? {};
      print('RoleChangeService: Current roles: $roles');
      
      // Update roles
      roles['explorer_$currentYear'] = false;
      roles['volunteer_$currentYear'] = true;
      print('RoleChangeService: New roles: $roles');
      
      // Update user role in Firestore
      try {
        print('RoleChangeService: Attempting update operation...');
        await _firestore.collection('users').doc(user.uid).update({
          'roles': roles,
        });
        print('RoleChangeService: Update operation successful');
      } catch (updateError) {
        print('RoleChangeService: Update failed, trying set with merge: $updateError');
        print('RoleChangeService: Update error type: ${updateError.runtimeType}');
        // If update fails, try using set with merge
        try {
          await _firestore.collection('users').doc(user.uid).set({
            'roles': roles,
          }, SetOptions(merge: true));
          print('RoleChangeService: Set with merge successful');
        } catch (setError) {
          print('RoleChangeService: Set with merge also failed: $setError');
          print('RoleChangeService: Set error type: ${setError.runtimeType}');
          rethrow;
        }
      }

      print('RoleChangeService: Successfully changed explorer to volunteer');
      return true;
    } catch (e) {
      print('RoleChangeService: Error changing explorer to volunteer: $e');
      print('RoleChangeService: Error type: ${e.runtimeType}');
      print('RoleChangeService: Error details: ${e.toString()}');
      return false;
    }
  }

  /// Check if user can change roles (not admin)
  Future<bool> canChangeRole() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      final currentYear = DateTime.now().year;
      final doc = await _firestore.collection('users').doc(user.uid).get();
      
      if (!doc.exists) return false;
      
      final data = doc.data() as Map<String, dynamic>;
      final roles = data['roles'] as Map<String, dynamic>? ?? {};
      
      // Don't allow admins to change their role
      return roles['admin_$currentYear'] != true;
    } catch (e) {
      print('RoleChangeService: Error checking if user can change role: $e');
      return false;
    }
  }

  /// Get current user role
  Future<String?> getCurrentRole() async {
    try {
      final user = _auth.currentUser;
      if (user == null) {
        return null;
      }

      final currentYear = DateTime.now().year;
      final doc = await _firestore.collection('users').doc(user.uid).get();
      
      if (!doc.exists) {
        print('RoleChangeService: User document does not exist');
        return null;
      }
      
      final data = doc.data() as Map<String, dynamic>;
      print('RoleChangeService: User data: $data');
      
      final roles = data['roles'] as Map<String, dynamic>? ?? {};
      print('RoleChangeService: User roles: $roles');
      
      if (roles['admin_$currentYear'] == true) {
        print('RoleChangeService: User is admin');
        return 'admin';
      }
      if (roles['volunteer_$currentYear'] == true) {
        print('RoleChangeService: User is volunteer');
        return 'volunteer';
      }
      if (roles['explorer_$currentYear'] == true) {
        print('RoleChangeService: User is explorer');
        return 'explorer';
      }
      
      // If no role is set, check if this is a converted no-app user
      // and set them as explorer by default
      final isConvertedFromNonApp = data['convertedFromNonApp'] as bool? ?? false;
      if (isConvertedFromNonApp) {
        print('RoleChangeService: User is converted from no-app, setting as explorer');
        // Set default explorer role
        try {
          await _firestore.collection('users').doc(user.uid).update({
            'roles.explorer_$currentYear': true,
          });
          return 'explorer';
        } catch (updateError) {
          print('RoleChangeService: Update failed, trying set with merge: $updateError');
          // If update fails, try using set with merge
          await _firestore.collection('users').doc(user.uid).set({
            'roles': {'explorer_$currentYear': true},
          }, SetOptions(merge: true));
          return 'explorer';
        }
      }
      
      print('RoleChangeService: No role found and not converted from no-app - user needs to set initial role');
      return null;
    } catch (e) {
      print('RoleChangeService: Error getting current role: $e');
      return null;
    }
  }
}