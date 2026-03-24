import 'dart:math';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/site.dart';

class LocationService {
  static const double _earthRadiusKm = 6371.0;
  static const double _resortThresholdMeters = 100.0;
  static const int _resortIntervalSeconds = 60;
  
  Position? _lastKnownPosition;
  Position? _lastSortPosition;
  DateTime? _lastSortTime;

  /// Request location permissions from the user
  Future<bool> requestLocationPermission() async {
    // Check if location services are enabled
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return false;
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        return false;
      }
    }
    
    if (permission == LocationPermission.deniedForever) {
      return false;
    }

    return true;
  }

  /// Get the current position of the user
  Future<Position?> getCurrentPosition() async {
    try {
      bool hasPermission = await requestLocationPermission();
      if (!hasPermission) {
        return null;
      }

      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      
      _lastKnownPosition = position;
      return position;
    } catch (e) {
      print('Error getting location: $e');
      return _lastKnownPosition;
    }
  }

  /// Calculate the great-circle distance between two points using the Haversine formula
  double calculateDistance(double lat1, double lon1, double lat2, double lon2) {
    double dLat = _degreesToRadians(lat2 - lat1);
    double dLon = _degreesToRadians(lon2 - lon1);
    
    double a = sin(dLat / 2) * sin(dLat / 2) +
        cos(_degreesToRadians(lat1)) * cos(_degreesToRadians(lat2)) *
        sin(dLon / 2) * sin(dLon / 2);
    
    double c = 2 * atan2(sqrt(a), sqrt(1 - a));
    
    return _earthRadiusKm * c;
  }

  /// Calculate the initial bearing from one point to another
  double calculateBearing(double lat1, double lon1, double lat2, double lon2) {
    double dLon = _degreesToRadians(lon2 - lon1);
    double lat1Rad = _degreesToRadians(lat1);
    double lat2Rad = _degreesToRadians(lat2);
    
    double y = sin(dLon) * cos(lat2Rad);
    double x = cos(lat1Rad) * sin(lat2Rad) - sin(lat1Rad) * cos(lat2Rad) * cos(dLon);
    
    double bearing = atan2(y, x);
    
    // Convert to degrees and normalize to 0-360
    bearing = _radiansToDegrees(bearing);
    return (bearing + 360) % 360;
  }

  /// Sort sites by proximity to user location with performance optimization
  Future<List<Site>> sortSitesByProximity(List<Site> sites, Position? userPosition) async {
    if (userPosition == null) {
      return sites;
    }

    // Always calculate distances and bearings when we have a position
    List<Site> sitesWithDistance = sites.map((site) {
      double distance = calculateDistance(
        userPosition.latitude,
        userPosition.longitude,
        site.coordinates.latitude,
        site.coordinates.longitude,
      );
      
      double bearing = calculateBearing(
        userPosition.latitude,
        userPosition.longitude,
        site.coordinates.latitude,
        site.coordinates.longitude,
      );

      return site.copyWith(
        distanceFromUser: distance,
        bearingFromUser: bearing,
      );
    }).toList();

    // Check if we should re-sort based on performance optimization rules
    if (!_shouldResort(userPosition)) {
      return sitesWithDistance; // Return sites with distance info but don't re-sort
    }

    // Sort by distance (nearest first)
    sitesWithDistance.sort((a, b) {
      if (a.distanceFromUser == null || b.distanceFromUser == null) return 0;
      return a.distanceFromUser!.compareTo(b.distanceFromUser!);
    });

    // Update tracking variables
    _lastSortPosition = userPosition;
    _lastSortTime = DateTime.now();

    return sitesWithDistance;
  }

  /// Force sort sites by proximity, bypassing performance optimization
  /// Use this for initial load or when you need to ensure proper sorting
  Future<List<Site>> forceSortSitesByProximity(List<Site> sites, Position? userPosition) async {
    if (userPosition == null) {
      return sites;
    }

    // Always calculate distances and bearings when we have a position
    List<Site> sitesWithDistance = sites.map((site) {
      double distance = calculateDistance(
        userPosition.latitude,
        userPosition.longitude,
        site.coordinates.latitude,
        site.coordinates.longitude,
      );
      
      double bearing = calculateBearing(
        userPosition.latitude,
        userPosition.longitude,
        site.coordinates.latitude,
        site.coordinates.longitude,
      );

      return site.copyWith(
        distanceFromUser: distance,
        bearingFromUser: bearing,
      );
    }).toList();

    // Always sort by distance (nearest first) - no performance optimization
    sitesWithDistance.sort((a, b) {
      if (a.distanceFromUser == null || b.distanceFromUser == null) return 0;
      return a.distanceFromUser!.compareTo(b.distanceFromUser!);
    });

    // Update tracking variables
    _lastSortPosition = userPosition;
    _lastSortTime = DateTime.now();

    return sitesWithDistance;
  }

  /// Check if we should re-sort the list based on performance optimization rules
  bool _shouldResort(Position currentPosition) {
    // Always sort on first run
    if (_lastSortPosition == null || _lastSortTime == null) {
      return true;
    }

    // Check if user has moved significantly
    double distanceMoved = calculateDistance(
      _lastSortPosition!.latitude,
      _lastSortPosition!.longitude,
      currentPosition.latitude,
      currentPosition.longitude,
    ) * 1000; // Convert to meters

    if (distanceMoved > _resortThresholdMeters) {
      return true;
    }

    // Check if enough time has passed and location has changed at all
    DateTime now = DateTime.now();
    int secondsSinceLastSort = now.difference(_lastSortTime!).inSeconds;
    
    if (secondsSinceLastSort >= _resortIntervalSeconds && distanceMoved > 0) {
      return true;
    }

    return false;
  }

  /// Format distance for display in British units (miles and yards)
  String formatDistance(double distanceKm) {
    // Convert kilometers to miles
    double distanceMiles = distanceKm * 0.621371;
    
    if (distanceMiles < 0.1) {
      // For distances less than 0.1 miles, show in yards
      int yards = (distanceMiles * 1760).round();
      return '$yards yd';
    } else {
      // For distances 0.1 miles or more, show in miles
      return '${distanceMiles.toStringAsFixed(1)} mi';
    }
  }

  /// Convert degrees to radians
  double _degreesToRadians(double degrees) {
    return degrees * pi / 180;
  }

  /// Convert radians to degrees
  double _radiansToDegrees(double radians) {
    return radians * 180 / pi;
  }
}
