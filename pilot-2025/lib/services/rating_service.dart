import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class RatingService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  /// Get the current user's rating for a specific site
  Future<int?> getUserRating(String siteId) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return null;

      final docId = '${user.uid}_$siteId';
      final doc = await _firestore.collection('ratings').doc(docId).get();
      
      if (doc.exists) {
        final data = doc.data() as Map<String, dynamic>;
        return data['rating'] as int?;
      }
      
      return null;
    } catch (e) {
      print('Error getting user rating: $e');
      return null;
    }
  }

  /// Set or update the current user's rating for a specific site
  Future<bool> setUserRating(String siteId, int rating) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      // Validate rating is between 1-5
      if (rating < 1 || rating > 5) {
        print('Invalid rating: $rating. Must be between 1-5');
        return false;
      }

      final docId = '${user.uid}_$siteId';
      await _firestore.collection('ratings').doc(docId).set({
        'userId': user.uid,
        'siteId': siteId,
        'rating': rating,
        'timestamp': FieldValue.serverTimestamp(),
      });
      
      print('Rating saved: User ${user.uid} rated site $siteId with $rating stars');
      return true;
    } catch (e) {
      print('Error setting user rating: $e');
      return false;
    }
  }

  /// Get all ratings for the current user
  Future<Map<String, int>> getAllUserRatings() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return {};

      final querySnapshot = await _firestore
          .collection('ratings')
          .where('userId', isEqualTo: user.uid)
          .get();

      final ratings = <String, int>{};
      for (var doc in querySnapshot.docs) {
        final data = doc.data() as Map<String, dynamic>;
        final siteId = data['siteId'] as String;
        final rating = data['rating'] as int;
        ratings[siteId] = rating;
      }

      return ratings;
    } catch (e) {
      print('Error getting all user ratings: $e');
      return {};
    }
  }

  /// Get average rating for a specific site (optional feature for future use)
  Future<double?> getSiteAverageRating(String siteId) async {
    try {
      final querySnapshot = await _firestore
          .collection('ratings')
          .where('siteId', isEqualTo: siteId)
          .get();

      if (querySnapshot.docs.isEmpty) return null;

      int totalRating = 0;
      int count = 0;

      for (var doc in querySnapshot.docs) {
        final data = doc.data() as Map<String, dynamic>;
        final rating = data['rating'] as int;
        totalRating += rating;
        count++;
      }

      return totalRating / count;
    } catch (e) {
      print('Error getting site average rating: $e');
      return null;
    }
  }

  /// Remove a rating for the current user at a specific site
  Future<bool> removeUserRating(String siteId) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return false;

      final docId = '${user.uid}_$siteId';
      await _firestore.collection('ratings').doc(docId).delete();
      
      print('Rating removed: User ${user.uid} removed rating for site $siteId');
      return true;
    } catch (e) {
      print('Error removing user rating: $e');
      return false;
    }
  }
}
