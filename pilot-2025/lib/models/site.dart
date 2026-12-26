import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

class Site {
  final String id;
  final String siteName;
  final GeoPoint coordinates;
  final String siteInfoURL;
  final int eventYear;
  final String address;
  final String? startTime; // Format: "HH:MM" (24-hour format)
  final String? endTime;   // Format: "HH:MM" (24-hour format)
  
  // Computed properties for display
  double? distanceFromUser;
  double? bearingFromUser;

  Site({
    required this.id,
    required this.siteName,
    required this.coordinates,
    required this.siteInfoURL,
    required this.eventYear,
    required this.address,
    this.startTime,
    this.endTime,
    this.distanceFromUser,
    this.bearingFromUser,
  });

  factory Site.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    // Check for both 'name' and 'siteName' fields to handle different data structures
    final siteName = data['name'] ?? data['siteName'] ?? '';
    
    // Handle startTime and endTime - they could be String, Timestamp, or null
    String? startTime;
    String? endTime;
    
    if (data['startTime'] != null) {
      if (data['startTime'] is String) {
        startTime = data['startTime'] as String;
      } else if (data['startTime'] is Timestamp) {
        final timestamp = data['startTime'] as Timestamp;
        final dateTime = timestamp.toDate();
        startTime = '${dateTime.hour.toString().padLeft(2, '0')}:${dateTime.minute.toString().padLeft(2, '0')}';
      }
    }
    
    if (data['endTime'] != null) {
      if (data['endTime'] is String) {
        endTime = data['endTime'] as String;
      } else if (data['endTime'] is Timestamp) {
        final timestamp = data['endTime'] as Timestamp;
        final dateTime = timestamp.toDate();
        endTime = '${dateTime.hour.toString().padLeft(2, '0')}:${dateTime.minute.toString().padLeft(2, '0')}';
      }
    }
    
    return Site(
      id: doc.id,
      siteName: siteName,
      coordinates: data['location'] ?? data['coordinates'] ?? const GeoPoint(0, 0),
      siteInfoURL: data['websiteURL'] ?? data['siteInfoURL'] ?? '',
      eventYear: data['eventYear'] ?? DateTime.now().year,
      address: data['address'] ?? '',
      startTime: startTime,
      endTime: endTime,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'siteName': siteName,
      'coordinates': coordinates,
      'siteInfoURL': siteInfoURL,
      'eventYear': eventYear,
      'address': address,
      'startTime': startTime,
      'endTime': endTime,
    };
  }

  Site copyWith({
    String? id,
    String? siteName,
    GeoPoint? coordinates,
    String? siteInfoURL,
    int? eventYear,
    String? address,
    String? startTime,
    String? endTime,
    double? distanceFromUser,
    double? bearingFromUser,
  }) {
    return Site(
      id: id ?? this.id,
      siteName: siteName ?? this.siteName,
      coordinates: coordinates ?? this.coordinates,
      siteInfoURL: siteInfoURL ?? this.siteInfoURL,
      eventYear: eventYear ?? this.eventYear,
      address: address ?? this.address,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      distanceFromUser: distanceFromUser ?? this.distanceFromUser,
      bearingFromUser: bearingFromUser ?? this.bearingFromUser,
    );
  }

  /// Extracts the zip code from an address string
  /// Expected format: "Street Address, City, State ZipCode"
  /// Returns the zip code or empty string if not found
  String get zipCode {
    if (address.isEmpty) return '';
    
    // Use regex to find 5-digit zip code (with optional +4 extension)
    final zipRegex = RegExp(r'\b\d{5}(?:-\d{4})?\b');
    final match = zipRegex.firstMatch(address);
    return match?.group(0) ?? '';
  }

  /// Checks if the site is currently open based on current time
  /// Returns true if the site is open, false if closed, or null if no time data available
  bool? get isCurrentlyOpen {
    if (startTime == null || endTime == null) return null;
    
    try {
      final now = DateTime.now();
      final currentTime = TimeOfDay(hour: now.hour, minute: now.minute);
      
      // Parse start and end times
      final startParts = startTime!.split(':');
      final endParts = endTime!.split(':');
      
      if (startParts.length != 2 || endParts.length != 2) return null;
      
      final startHour = int.parse(startParts[0]);
      final startMinute = int.parse(startParts[1]);
      final endHour = int.parse(endParts[0]);
      final endMinute = int.parse(endParts[1]);
      
      final startTimeOfDay = TimeOfDay(hour: startHour, minute: startMinute);
      final endTimeOfDay = TimeOfDay(hour: endHour, minute: endMinute);
      
      // Convert to minutes for easier comparison
      final currentMinutes = currentTime.hour * 60 + currentTime.minute;
      final startMinutes = startTimeOfDay.hour * 60 + startTimeOfDay.minute;
      final endMinutes = endTimeOfDay.hour * 60 + endTimeOfDay.minute;
      
      // Handle case where end time is next day (e.g., 22:00 to 02:00)
      if (endMinutes < startMinutes) {
        return currentMinutes >= startMinutes || currentMinutes <= endMinutes;
      } else {
        return currentMinutes >= startMinutes && currentMinutes <= endMinutes;
      }
    } catch (e) {
      return null;
    }
  }
}
