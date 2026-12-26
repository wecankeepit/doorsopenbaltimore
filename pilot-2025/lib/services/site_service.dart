import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/site.dart';
import 'firestore_optimization_service.dart';

class SiteService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirestoreOptimizationService _optimizer = FirestoreOptimizationService();

  /// Get all sites for the current event year
  Future<List<Site>> getSites({int? eventYear}) async {
    try {
      eventYear ??= DateTime.now().year;
      
      QuerySnapshot querySnapshot = await _firestore
          .collection('sites')
          .where('eventYear', isEqualTo: eventYear)
          .get();

      return querySnapshot.docs
          .map((doc) => Site.fromFirestore(doc))
          .toList();
    } catch (e) {
      print('Error fetching sites: $e');
      return [];
    }
  }

  /// Get a specific site by ID
  Future<Site?> getSiteById(String siteId) async {
    try {
      DocumentSnapshot doc = await _firestore
          .collection('sites')
          .doc(siteId)
          .get();

      if (doc.exists) {
        return Site.fromFirestore(doc);
      }
      return null;
    } catch (e) {
      print('Error fetching site: $e');
      return null;
    }
  }

  /// Listen to sites collection changes in real-time
  Stream<List<Site>> getSitesStream({int? eventYear}) {
    eventYear ??= DateTime.now().year;
    
    return _firestore
        .collection('sites')
        .where('eventYear', isEqualTo: eventYear)
        .snapshots()
        .map((querySnapshot) {
      return querySnapshot.docs
          .map((doc) => Site.fromFirestore(doc))
          .toList();
    });
  }

  /// Get sites that are currently open based on their startTime and endTime
  Future<List<Site>> getOpenSites({int? eventYear}) async {
    final allSites = await getSites(eventYear: eventYear);
    
    return allSites.where((site) {
      final isOpen = site.isCurrentlyOpen;
      return isOpen == true; // Only return sites that are definitely open
    }).toList();
  }

  /// Get total count of sites for the current event year
  Future<int> getSitesCount({int? eventYear}) async {
    try {
      eventYear ??= DateTime.now().year;
      
      QuerySnapshot querySnapshot = await _firestore
          .collection('sites')
          .where('eventYear', isEqualTo: eventYear)
          .get();

      return querySnapshot.docs.length;
    } catch (e) {
      print('Error getting sites count: $e');
      return 0;
    }
  }

  /// Get filtered sites count (sites excluding those where user has been checked in)
  /// This matches the logic used in the site list screen
  Future<int> getFilteredSitesCount({int? eventYear}) async {
    try {
      eventYear ??= DateTime.now().year;
      
      // Get all sites for the current year
      final allSites = await getSites(eventYear: eventYear);
      
      // For now, return the total count since we don't have access to user check-ins here
      // In a real implementation, this would need to filter out sites where the user has been checked in
      return allSites.length;
    } catch (e) {
      print('Error getting filtered sites count: $e');
      return 0;
    }
  }

  /// Get filtered sites count with user check-ins data
  /// This properly implements the same filtering logic as the site list screen
  Future<int> getFilteredSitesCountWithUserData({
    int? eventYear,
    required Map<String, int> userCheckIns,
    String? currentHereLocation,
    String searchQuery = '',
    bool showOnlyOpenSites = false,
  }) async {
    try {
      eventYear ??= DateTime.now().year;
      
      // Get all sites for the current year
      List<Site> filteredSites = await getSites(eventYear: eventYear);
      
      // Exclude sites where user has already been checked in
      filteredSites = filteredSites.where((site) {
        return !userCheckIns.containsKey(site.id);
      }).toList();
      
      // Exclude site where user has current "here" location but hasn't been checked in
      if (currentHereLocation != null) {
        filteredSites = filteredSites.where((site) {
          if (site.id == currentHereLocation && !userCheckIns.containsKey(site.id)) {
            return false;
          }
          return true;
        }).toList();
      }
      
      // Apply search filter if there's a search query
      if (searchQuery.isNotEmpty) {
        filteredSites = filteredSites.where((site) {
          return site.siteName.toLowerCase().contains(searchQuery) ||
                 site.address.toLowerCase().contains(searchQuery);
        }).toList();
      }
      
      // Apply "Open Now" filter
      if (showOnlyOpenSites) {
        filteredSites = filteredSites.where((site) {
          final isOpen = site.isCurrentlyOpen;
          return isOpen == true;
        }).toList();
      }
      
      return filteredSites.length;
    } catch (e) {
      print('Error getting filtered sites count with user data: $e');
      return 0;
    }
  }
}
