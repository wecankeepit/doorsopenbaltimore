import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Service to cache Firebase data and reduce listener creation
class FirebaseCacheService {
  static final FirebaseCacheService _instance = FirebaseCacheService._internal();
  factory FirebaseCacheService() => _instance;
  FirebaseCacheService._internal();

  final Map<String, dynamic> _memoryCache = {};
  final Map<String, DateTime> _cacheTimestamps = {};
  final Map<String, StreamSubscription> _activeListeners = {};
  
  // Cache expiration times
  static const Duration userDataCacheDuration = Duration(minutes: 5);
  static const Duration volunteersCacheDuration = Duration(minutes: 2);
  static const Duration checkInsCacheDuration = Duration(minutes: 1);
  static const Duration statusCacheDuration = Duration(seconds: 30);
  
  /// Get cached data or fetch from Firebase if not cached or expired
  Future<T?> getCachedData<T>({
    required String cacheKey,
    required Future<T> Function() fetchFunction,
    Duration cacheDuration = const Duration(minutes: 2),
    bool forceRefresh = false,
  }) async {
    // Check memory cache first
    if (!forceRefresh && _memoryCache.containsKey(cacheKey)) {
      final timestamp = _cacheTimestamps[cacheKey];
      if (timestamp != null && DateTime.now().difference(timestamp) < cacheDuration) {
        return _memoryCache[cacheKey] as T;
      }
    }
    
    // Check persistent cache for user data
    if (!forceRefresh && cacheKey.startsWith('user_')) {
      final cachedData = await _getPersistentCache(cacheKey);
      if (cachedData != null) {
        _memoryCache[cacheKey] = cachedData;
        _cacheTimestamps[cacheKey] = DateTime.now();
        return cachedData as T;
      }
    }
    
    try {
      // Fetch fresh data
      final data = await fetchFunction();
      
      // Cache the data
      _memoryCache[cacheKey] = data;
      _cacheTimestamps[cacheKey] = DateTime.now();
      
      // Persist user data
      if (cacheKey.startsWith('user_')) {
        await _setPersistentCache(cacheKey, data);
      }
      
      return data;
    } catch (e) {
      print('Error fetching data for cache key $cacheKey: $e');
      // Return stale cached data if available
      return _memoryCache[cacheKey] as T?;
    }
  }
  
  /// Get cached volunteers data with optimized listener management
  Future<List<Map<String, dynamic>>> getCachedVolunteers({
    required String siteId,
    required FirebaseFirestore firestore,
    void Function(List<Map<String, dynamic>>)? onUpdate,
  }) async {
    final cacheKey = 'volunteers_$siteId';
    
    // Return cached data immediately if available
    final cachedData = _memoryCache[cacheKey] as List<Map<String, dynamic>>?;
    if (cachedData != null) {
      final timestamp = _cacheTimestamps[cacheKey];
      if (timestamp != null && DateTime.now().difference(timestamp) < volunteersCacheDuration) {
        return cachedData;
      }
    }
    
    // Create listener only if one doesn't exist
    if (!_activeListeners.containsKey(cacheKey)) {
      final stream = firestore
          .collection('sites')
          .doc(siteId)
          .collection('checkInQueue')
          .where('status', isEqualTo: 'waiting')
          .where('isVolunteer', isEqualTo: true)
          .snapshots();
      
      _activeListeners[cacheKey] = stream.listen((snapshot) {
        print('🔍 getCachedVolunteers: Received snapshot for site $siteId with ${snapshot.docs.length} documents');
        
        final volunteers = <Map<String, dynamic>>[];
        
        for (var doc in snapshot.docs) {
          final data = doc.data();
          print('🔍 getCachedVolunteers: Processing doc ${doc.id} with data: $data');
          
          // Validate required fields
          if (data['status'] == 'waiting' && data['isVolunteer'] == true) {
            volunteers.add({
              'userId': data['userId'],
              'greetingName': data['greetingName'] ?? 'Volunteer',
              'assignedColor': data['assignedColor'] ?? '#000000',
            });
            print('✅ getCachedVolunteers: Added volunteer ${data['userId']} to list');
          } else {
            print('❌ getCachedVolunteers: Skipped doc ${doc.id} - status: ${data['status']}, isVolunteer: ${data['isVolunteer']}');
          }
        }
        
        print('🔍 getCachedVolunteers: Final volunteers list for site $siteId: $volunteers');
        
        // Update cache
        _memoryCache[cacheKey] = volunteers;
        _cacheTimestamps[cacheKey] = DateTime.now();
        
        // Notify callback
        onUpdate?.call(volunteers);
      });
      
      // Auto-cleanup listener after 5 minutes
      Timer(const Duration(minutes: 5), () {
        _activeListeners[cacheKey]?.cancel();
        _activeListeners.remove(cacheKey);
      });
    }
    
    // Return cached data or empty list
    return cachedData ?? <Map<String, dynamic>>[];
  }
  
  /// Get cached user data with persistent storage
  Future<Map<String, dynamic>?> getCachedUserData({
    required String userId,
    required FirebaseFirestore firestore,
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'user_$userId';
    
    return getCachedData<Map<String, dynamic>>(
      cacheKey: cacheKey,
      cacheDuration: userDataCacheDuration,
      forceRefresh: forceRefresh,
      fetchFunction: () async {
        final doc = await firestore.collection('users').doc(userId).get();
        return doc.exists ? doc.data()! : <String, dynamic>{};
      },
    );
  }
  
  /// Cache check-in status with short expiration
  Future<bool> getCachedCheckInStatus({
    required String userId,
    required String siteId,
    required FirebaseFirestore firestore,
    void Function(bool)? onUpdate,
  }) async {
    final cacheKey = 'status_${userId}_$siteId';
    
    // Check cache first
    final cachedData = _memoryCache[cacheKey] as bool?;
    if (cachedData != null) {
      final timestamp = _cacheTimestamps[cacheKey];
      if (timestamp != null && DateTime.now().difference(timestamp) < statusCacheDuration) {
        return cachedData;
      }
    }
    
    // Create listener for real-time updates
    if (!_activeListeners.containsKey(cacheKey)) {
      final stream = firestore
          .collection('sites')
          .doc(siteId)
          .collection('checkInQueue')
          .doc(userId)
          .snapshots();
      
      _activeListeners[cacheKey] = stream.listen((snapshot) {
        final exists = snapshot.exists;
        
        // Update cache
        _memoryCache[cacheKey] = exists;
        _cacheTimestamps[cacheKey] = DateTime.now();
        
        // Notify callback
        onUpdate?.call(exists);
      });
      
      // Auto-cleanup after 2 minutes
      Timer(const Duration(minutes: 2), () {
        _activeListeners[cacheKey]?.cancel();
        _activeListeners.remove(cacheKey);
      });
    }
    
    return cachedData ?? false;
  }
  
  /// Invalidate cache for specific key
  void invalidateCache(String cacheKey) {
    _memoryCache.remove(cacheKey);
    _cacheTimestamps.remove(cacheKey);
    _activeListeners[cacheKey]?.cancel();
    _activeListeners.remove(cacheKey);
  }
  
  /// Clear all caches
  void clearAllCaches() {
    _memoryCache.clear();
    _cacheTimestamps.clear();
    for (final listener in _activeListeners.values) {
      listener.cancel();
    }
    _activeListeners.clear();
  }
  
  /// Get persistent cache from SharedPreferences
  Future<dynamic> _getPersistentCache(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = prefs.getString('cache_$key');
      final timestamp = prefs.getInt('cache_timestamp_$key');
      
      if (data != null && timestamp != null) {
        final cacheTime = DateTime.fromMillisecondsSinceEpoch(timestamp);
        if (DateTime.now().difference(cacheTime) < userDataCacheDuration) {
          return jsonDecode(data);
        }
      }
    } catch (e) {
      print('Error reading persistent cache for $key: $e');
    }
    return null;
  }
  
  /// Set persistent cache in SharedPreferences
  Future<void> _setPersistentCache(String key, dynamic data) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('cache_$key', jsonEncode(data));
      await prefs.setInt('cache_timestamp_$key', DateTime.now().millisecondsSinceEpoch);
    } catch (e) {
      print('Error writing persistent cache for $key: $e');
    }
  }
}
