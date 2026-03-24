import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:math' as math;
import 'dart:async';
import 'dart:io';
import 'dart:convert';

import '../../models/site.dart';
import '../../services/location_service.dart';
import '../../services/site_service.dart';
import '../../services/checkin_service.dart';
import '../../services/user_color_service.dart';
import '../../services/button_logging_service.dart';
import '../../widgets/bottom_navigation_widget.dart';
import '../../widgets/swipe_to_right_animation.dart';
import '../auth/auth_screen.dart';
import '../../main.dart';
import '../checkin/volunteer_checkin_screen.dart';
import '../checkin/explorer_checkin_screen.dart';
import '../../services/input_validation_service.dart';

class SiteListScreen extends StatefulWidget {
  const SiteListScreen({super.key});

  @override
  State<SiteListScreen> createState() => _SiteListScreenState();
}

class _SiteListScreenState extends State<SiteListScreen> with WidgetsBindingObserver {
  final LocationService _locationService = LocationService();
  final SiteService _siteService = SiteService();
  final CheckInService _checkInService = CheckInService();
  final UserColorService _userColorService = UserColorService();
  final ButtonLoggingService _buttonLoggingService = ButtonLoggingService();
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

  List<Site> _sites = [];
  List<Site> _originalSites = []; // Store original sites for proper re-sorting
  Position? _userPosition;
  Map<String, int> _userCheckIns = {};
  Map<String, DateTime> _checkInTimestamps = {}; // Store check-in timestamps
  bool _isLoading = true;
  bool _hasLocationPermission = false;
  String? _greetingName;
  final ScrollController _scrollController = ScrollController();
  bool _showOnlyOpenSites = false;
  bool _isVolunteer = false; // Track if current user is a volunteer
  
  // Animation state
  bool _isAnimating = false;
  String? _animatingSiteId;
  bool _preventDataReload = false; // Prevent data reload during animation
  
  // User color variables
  Color _userBackgroundColor = const Color(0xFFFFD700); // Default yellow
  Color _userTextColor = Colors.black;
  
  // Search functionality
  bool _isSearching = false;
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  
  // Current "here" location state
  String? _currentHereLocation;
  
  // Volunteer checked-in state
  bool _volunteerCheckedInState = false;
  
  // Volunteer I'M HERE button disabling state (based on new reassignment logic)
  bool _shouldDisableVolunteerImHere = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    
    // Add listener to search controller to update UI when text changes
    _searchController.addListener(() {
      setState(() {
        // This will trigger a rebuild to show/hide the clear button
      });
    });
    
    // Load cached data first for instant display
    _loadCachedData();
    
    // Then load fresh data in background
    _initializeData();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      // App came back to foreground, refresh check-in data
      _refreshCheckInData();
    }
  }


  /// Refresh only the check-in data without reloading everything
  Future<void> _refreshCheckInData() async {
    try {
      final checkIns = await _checkInService.getUserCheckIns();
      final checkInTimestamps = await _getCheckInTimestamps();
      final currentHere = await _checkInService.getCurrentHereLocation();
      final isVolunteerLocked = await _checkInService.isVolunteerLocked();
      final isVolunteer = await _checkInService.isVolunteerOrAdmin(); // Include admins
      final volunteerCheckedInState = await _checkInService.getVolunteerCheckedInState();
      final shouldDisableVolunteerImHere = await _checkInService.shouldDisableImHereForVolunteer();
      final lastCheckedInSiteId = await _checkInService.getLastCheckedInSiteId();
      
      
      // Load assigned color if there's a current "here" location
      String? assignedColor;
      if (currentHere != null) {
        assignedColor = await _checkInService.getAssignedColor(currentHere);
      }

      setState(() {
        _userCheckIns = checkIns;
        _checkInTimestamps = checkInTimestamps;
        _currentHereLocation = currentHere; // Update current here location
        _isVolunteer = isVolunteer;
        _volunteerCheckedInState = volunteerCheckedInState;
        _shouldDisableVolunteerImHere = shouldDisableVolunteerImHere;
      });


    } catch (e) {
      print('Error refreshing check-in data: $e');
    }
  }

  Future<void> _initializeData() async {
    // Prevent data reload during animation to avoid restoring removed sites
    if (_preventDataReload) {
      print('Data reload prevented during animation');
      return;
    }

    try {
      // Run ALL operations in parallel for maximum speed
      print('=== Loading data in _initializeData ===');
      print('🔧 HYBRID MODE: Loading sites from LOCAL emulator');
      
      final futures = await Future.wait([
        _siteService.getSites(), // 0
        _checkInService.getUserCheckIns(), // 1
        _getCheckInTimestamps(), // 2
        _checkInService.getCurrentHereLocation(), // 3
        _checkInService.isVolunteerLocked(), // 4
        _checkInService.isVolunteerOrAdmin(), // 5
        _userColorService.getUserColors(), // 6
        _loadUserGreetingName(), // 7
        _checkInService.getVolunteerCheckedInState(), // 8
        _checkInService.shouldDisableImHereForVolunteer(), // 9
        _checkInService.getLastCheckedInSiteId(), // 10
        _locationService.requestLocationPermission(), // 11 - parallel with everything else
        _checkInService.ensureFirstCheckedInSiteId(), // 12 - parallel with everything else
      ]);

      final sites = futures[0] as List<Site>;
      final checkIns = futures[1] as Map<String, int>;
      final checkInTimestamps = futures[2] as Map<String, DateTime>;
      final currentHere = futures[3] as String?;
      final isVolunteerLocked = futures[4] as bool;
      final isVolunteer = futures[5] as bool;
      final userColors = futures[6] as Map<String, Color>;
      _greetingName = futures[7] as String?;
      final volunteerCheckedInState = futures[8] as bool;
      final shouldDisableVolunteerImHere = futures[9] as bool;
      final lastCheckedInSiteId = futures[10] as String?;
      _hasLocationPermission = futures[11] as bool;
      // futures[12] is ensureFirstCheckedInSiteId (no return value)
      
      // Get current position if we have permission
      if (_hasLocationPermission) {
        _userPosition = await _locationService.getCurrentPosition();
      }
      
      print('🔧 HYBRID MODE: Sites loaded from LOCAL emulator: ${sites.length} sites');
      if (sites.isEmpty) {
        print('⚠️  WARNING: No sites found in local emulator! Run: node download-firestore-data.js');
      } else {
        print('✅ Sites found: ${sites.map((s) => s.siteName).take(3).join(", ")}${sites.length > 3 ? "..." : ""}');
      }
      
      print('Initial check-ins found: $checkIns');
      print('Initial current here location: $currentHere');
      print('Initial volunteer locked: $isVolunteerLocked');
      print('Is volunteer: $isVolunteer');

      // Load assigned color if there's a current "here" location (this can be done after)
      String? assignedColor;
      if (currentHere != null) {
        assignedColor = await _checkInService.getAssignedColor(currentHere);
      }

      // Sort sites by proximity if we have location
      List<Site> sortedSites = sites;
      if (_userPosition != null && sites.isNotEmpty) {
        try {
          print('🔧 HYBRID MODE: Sorting ${sites.length} sites by proximity');
          // Force a proper sort on initial load to ensure sites are always sorted by proximity
          // when the page loads/refreshes, bypassing performance optimization
          sortedSites = await _locationService.forceSortSitesByProximity(sites, _userPosition);
          print('✅ Sites sorted successfully');
        } catch (e) {
          print('⚠️  Error sorting sites by proximity: $e');
          // Use unsorted sites if sorting fails
          sortedSites = sites;
        }
      } else if (sites.isEmpty) {
        print('⚠️  No sites to sort - sites list is empty');
      } else {
        print('🔧 HYBRID MODE: No location permission, using unsorted sites');
      }

      setState(() {
        _sites = sortedSites;
        _originalSites = List.from(sortedSites); // Store original sorted order
        _userCheckIns = checkIns;
        _checkInTimestamps = checkInTimestamps;
        _currentHereLocation = currentHere; // Store current here location
        _isVolunteer = isVolunteer;
        _volunteerCheckedInState = volunteerCheckedInState;
        _shouldDisableVolunteerImHere = shouldDisableVolunteerImHere;
        _userBackgroundColor = userColors['background']!;
        _userTextColor = userColors['text']!;
        _isLoading = false;
      });
      
      // Save to cache for next time
      await _saveSiteDataToCache(sortedSites, checkIns, checkInTimestamps, currentHere, isVolunteer, 
                                   volunteerCheckedInState, shouldDisableVolunteerImHere, userColors);
      
      print('✅ SiteListScreen initialization completed successfully with ${sortedSites.length} sites');

    } catch (e, stackTrace) {
      print('❌ ERROR initializing SiteListScreen data: $e');
      print('Stack trace: $stackTrace');
      
      // Show user-friendly error message
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error loading sites: ${e.toString()}'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 5),
          ),
        );
      }
      
      setState(() {
        _isLoading = false;
      });
    }
  }

  /// Load cached site data for instant display
  Future<void> _loadCachedData() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      
      final prefs = await SharedPreferences.getInstance();
      final cacheKey = 'site_list_cache_${user.uid}';
      final cachedJson = prefs.getString(cacheKey);
      
      if (cachedJson == null) {
        print('SiteList: No cached data found');
        return;
      }
      
      final cached = Map<String, dynamic>.from(jsonDecode(cachedJson) as Map);
      
      // Check cache age (invalidate after 5 minutes)
      final cacheTime = DateTime.parse(cached['cacheTime'] as String);
      if (DateTime.now().difference(cacheTime).inMinutes > 5) {
        print('SiteList: Cache expired, will refresh');
        return;
      }
      
      // Reconstruct Site objects from cached data
      final siteService = SiteService();
      final allSites = await siteService.getSites();
      final cachedSites = <Site>[];
      
      for (final siteId in (cached['siteIds'] as List)) {
        try {
          final site = allSites.firstWhere((s) => s.id == siteId);
          cachedSites.add(site);
        } catch (e) {
          // Site not found, skip
        }
      }
      
      if (mounted && cachedSites.isNotEmpty) {
        setState(() {
          _sites = cachedSites;
          _originalSites = List.from(cachedSites);
          _userCheckIns = Map<String, int>.from(cached['userCheckIns'] as Map);
          _checkInTimestamps = (cached['checkInTimestamps'] as Map).map(
            (key, value) => MapEntry(key as String, DateTime.parse(value as String))
          );
          _currentHereLocation = cached['currentHereLocation'] as String?;
          _isVolunteer = cached['isVolunteer'] as bool;
          _volunteerCheckedInState = cached['volunteerCheckedInState'] as bool;
          _shouldDisableVolunteerImHere = cached['shouldDisableVolunteerImHere'] as bool;
          _userBackgroundColor = Color(cached['backgroundColor'] as int);
          _userTextColor = Color(cached['textColor'] as int);
          _greetingName = cached['greetingName'] as String?;
          _isLoading = false; // Show UI immediately
        });
        print('SiteList: Loaded ${cachedSites.length} sites from cache instantly');
      }
    } catch (e) {
      print('SiteList: Error loading cached data: $e');
    }
  }

  /// Save site data to cache
  Future<void> _saveSiteDataToCache(
    List<Site> sites,
    Map<String, int> checkIns,
    Map<String, DateTime> checkInTimestamps,
    String? currentHereLocation,
    bool isVolunteer,
    bool volunteerCheckedInState,
    bool shouldDisableVolunteerImHere,
    Map<String, Color> userColors,
  ) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      
      final prefs = await SharedPreferences.getInstance();
      final cacheKey = 'site_list_cache_${user.uid}';
      
      final cacheData = {
        'cacheTime': DateTime.now().toIso8601String(),
        'siteIds': sites.map((s) => s.id).toList(),
        'userCheckIns': checkIns,
        'checkInTimestamps': checkInTimestamps.map(
          (key, value) => MapEntry(key, value.toIso8601String())
        ),
        'currentHereLocation': currentHereLocation,
        'isVolunteer': isVolunteer,
        'volunteerCheckedInState': volunteerCheckedInState,
        'shouldDisableVolunteerImHere': shouldDisableVolunteerImHere,
        'backgroundColor': userColors['background']!.value,
        'textColor': userColors['text']!.value,
        'greetingName': _greetingName,
      };
      
      await prefs.setString(cacheKey, jsonEncode(cacheData));
      print('SiteList: Saved ${sites.length} sites to cache');
    } catch (e) {
      print('SiteList: Error saving cache: $e');
    }
  }

  Future<void> _onNavigateToSite(Site site) async {
    try {
      // Check if user was deleted by admin (NO NAME SET state)
      final isValidUser = await AuthWrapper.checkForDeletedAccount(context);
      if (!isValidUser) {
        print('User account was deleted by admin, signed out automatically');
        return; // Stop all processing immediately
      }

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
        // Apple Maps (iOS)
        'maps://maps.apple.com/?q=$encodedQuery',
        // Google Maps app intent (Android)
        'geo:0,0?q=$encodedQuery',
        // Google Maps web search  
        'https://www.google.com/maps/search/?api=1&query=$encodedQuery',
        // Generic web search as fallback
        'https://www.google.com/search?q=$encodedQuery',
      ];
      
      print('Navigation: Generated URLs for "$searchQuery":');
      for (int i = 0; i < urls.length; i++) {
        print('  ${i + 1}. ${urls[i]}');
      }
      
      bool launched = false;
      for (int i = 0; i < urls.length; i++) {
        final urlString = urls[i];
        try {
          print('Navigation: Attempting to launch URL ${i + 1}: $urlString');
          final uri = Uri.parse(urlString);
          await launchUrl(uri, mode: LaunchMode.externalApplication);
          print('Navigation: Successfully launched URL ${i + 1}');
          launched = true;
          break;
        } catch (e) {
          print('Navigation: Failed to launch URL ${i + 1}: $e');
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

  Future<void> _onImHere(Site site) async {
    try {
      print('=== _onImHere called for site: ${site.siteName} (${site.id}) ===');
      
      // Check if user was deleted by admin (NO NAME SET state)
      final isValidUser = await AuthWrapper.checkForDeletedAccount(context);
      if (!isValidUser) {
        print('User account was deleted by admin, signed out automatically');
        return; // Stop all processing immediately
      }

      // Log the I'M HERE button press
      await _buttonLoggingService.logImHerePress(
        siteId: site.id,
        siteName: site.siteName,
      );
      
      // Check if user has already been checked in at this site
      final alreadyCheckedIn = await _checkInService.hasBeenCheckedInAtSite(site.id);
      print('Already checked in: $alreadyCheckedIn');
      
      if (alreadyCheckedIn) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('You have already been checked in at ${site.siteName}'),
              backgroundColor: Colors.orange,
              duration: const Duration(seconds: 3),
            ),
          );
        }
        return;
      }

      // Mark as here in the check-in queue
      print('Calling markAsHere for site: ${site.id}');
      final success = await _checkInService.markAsHere(site.id);
      print('markAsHere result: $success');
      
      if (success) {
        print('Setting animation state - _isAnimating: true, _animatingSiteId: ${site.id}');
        setState(() {
          _isAnimating = true;
          _animatingSiteId = site.id;
          _preventDataReload = true; // Prevent data reload during animation
        });
        
        // Start the swipe animation
        // The animation will complete and remove the card from the list
        print('Animation state set, waiting for animation to complete...');
      } else {
        print('markAsHere failed, showing error message');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('FAILED TO MARK AS HERE')),
          );
        }
      }
    } catch (e) {
      print('Error marking as here: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ERROR MARKING AS HERE')),
        );
      }
    }
  }

  Future<void> _onMoreInfo(Site site) async {
    try {
      // Check if user was deleted by admin (NO NAME SET state)
      final isValidUser = await AuthWrapper.checkForDeletedAccount(context);
      if (!isValidUser) {
        print('User account was deleted by admin, signed out automatically');
        return; // Stop all processing immediately
      }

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
            }
          }
        }
        
        if (!launched) {
          throw 'Could not launch URL with any available method';
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('NO INFORMATION URL AVAILABLE')),
          );
        }
      }
    } catch (e) {
      print('Error launching info URL: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('COULD NOT OPEN SITE INFORMATION')),
        );
      }
    }
  }


  void _showSettings() async {
    // Check if user was deleted by admin before showing settings
    final isValidUser = await AuthWrapper.checkForDeletedAccount(context);
    if (!isValidUser) {
      print('User account was deleted by admin, signed out automatically');
      return; // User will be signed out automatically
    }
    
    // Check if user is volunteer or explorer (not admin-only)
    final isVolunteer = await _checkInService.isVolunteer();
    final isAdmin = await _checkInService.isAdmin();
    final showGreetingNameSection = isVolunteer || !isAdmin; // Show for volunteers and explorers (non-admin-only users)
    
    // Get current greeting name if applicable
    String? currentGreetingName;
    if (showGreetingNameSection && _greetingName != null) {
      currentGreetingName = _greetingName;
    }

    // Get current delay time if user is admin
    int? currentDelayTime;
    if (isAdmin) {
      try {
        final doc = await FirebaseFirestore.instance
            .collection('adminSettings')
            .doc('groupChat')
            .get();
        if (doc.exists) {
          currentDelayTime = doc.data()?['delayTime'] ?? 2;
        } else {
          currentDelayTime = 2; // Default
        }
      } catch (e) {
        print('Error loading delay time: $e');
        currentDelayTime = 2; // Default
      }
    }

    // Get current user role
    final currentRole = await _checkInService.getCurrentUserRole();

    // Get user's phone number, email, and secondary contact info
    String? userPhoneNumber;
    String? userEmail;
    String? secondaryContactInfo;
    
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        // Get user document from Firestore first
        final userDoc = await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .get();
        
        if (userDoc.exists) {
          final userData = userDoc.data() as Map<String, dynamic>?;
          
          // Get phone number from Firestore first, then Firebase Auth as fallback
          userPhoneNumber = userData?['phoneNumber'] as String? ?? user.phoneNumber;
          
          // Get email from Firebase Auth first, then Firestore as fallback
          userEmail = user.email ?? userData?['email'] as String?;
          
          // Get secondary contact info
          secondaryContactInfo = userData?['secondaryContactInfo'] as String?;
        } else {
          // Fallback to Firebase Auth if no Firestore document
          userPhoneNumber = user.phoneNumber;
          userEmail = user.email;
        }
      }
    } catch (e) {
      print('Error loading user contact info: $e');
    }

    showDialog(
      context: context,
      builder: (context) => _SettingsDialog(
        userBackgroundColor: _userBackgroundColor,
        userTextColor: _userTextColor,
        showGreetingNameSection: showGreetingNameSection,
        currentGreetingName: currentGreetingName,
        isAdmin: isAdmin,
        currentDelayTime: currentDelayTime,
        currentRole: currentRole,
        onSignOut: () async {
          Navigator.pop(context);
          
          // Note: We don't check for deleted accounts here because:
          // 1. If user is deleted, they should be able to sign out
          // 2. Sign-out works locally and doesn't require server validation
          // 3. This helps deleted users get out of broken states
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
          // Close the dialog and refresh the UI
          Navigator.pop(context);
          await _initializeData();
        },
        onDeleteAccount: () {
          Navigator.pop(context);
          _showDeleteAccountConfirmation();
        },
        onRefresh: () {
          _initializeData();
        },
        userPhoneNumber: userPhoneNumber,
        userEmail: userEmail,
        secondaryContactInfo: secondaryContactInfo,
        onUpdateSecondaryContactInfo: (newContactInfo) async {
          await _updateSecondaryContactInfo(newContactInfo);
        },
      ),
    );
  }

  Future<void> _updateGreetingName(String newName) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;

      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .update({'greetingName': newName});

      if (mounted) {
        setState(() {
          _greetingName = newName;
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
      await FirebaseFirestore.instance
          .collection('adminSettings')
          .doc('groupChat')
          .set({'delayTime': newDelayTime}, SetOptions(merge: true));

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('DELAY TIME UPDATED TO: ${newDelayTime} SECONDS'),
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

  Future<void> _updateSecondaryContactInfo(String newContactInfo) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;

      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .update({'secondaryContactInfo': newContactInfo});

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('SECONDARY CONTACT UPDATED TO: ${newContactInfo.toUpperCase()}'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      print('Error updating secondary contact info: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('ERROR UPDATING SECONDARY CONTACT'),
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
        await FirebaseAuth.instance.signOut();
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
      
      // Even if sign-out fails, force navigation to auth screen
      // This ensures deleted users can't get stuck in the app
      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(
            builder: (context) => const AuthScreen(),
          ),
          (route) => false,
        );
        
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('SIGN OUT ERROR: ${e.toString()}'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 3),
          ),
        );
      }
    }
  }

  Future<void> _showDeleteAccountConfirmation() async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => _DeleteAccountConfirmationDialog(
        userBackgroundColor: _userBackgroundColor,
        userTextColor: _userTextColor,
        greetingName: _greetingName ?? '',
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

      final user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        print('No current user found');
        return;
      }

      final userId = user.uid;
      print('Deleting account for user: $userId');

      // Delete user's Firestore documents first
      await _deleteUserFirestoreData(userId);
      
      // Try to delete Firebase Auth account with proper error handling
      bool authAccountDeleted = false;
      try {
        // Re-authenticate user before deleting Firebase Auth account
        await _reauthenticateUser(user);
        
        // Delete the Firebase Auth account
        await user.delete();
        print('Firebase Auth account deleted');
        authAccountDeleted = true;
      } catch (e) {
        print('Firebase Auth account deletion failed: $e');
        // Continue with the rest of the cleanup process
        // The user's data is already deleted from Firestore
      }
      
      // Sign out from Google Sign-In (if user signed in with Google)
      await _googleSignIn.signOut();
      print('Google Sign-In sign out completed');
      
      // Clear all local app storage
      await _clearAllAppStorage();
      print('All app storage cleared');
      
      print('Account deletion completed successfully');
      
      // Exit the app gracefully
      if (mounted) {
        // Show final message based on what was successfully deleted
        final message = authAccountDeleted 
            ? 'Account deleted successfully. App will restart.'
            : 'User data deleted successfully. Please sign out manually. App will restart.';
        
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 3),
          ),
        );
        
        // Wait a moment then exit the app completely
        await Future.delayed(const Duration(seconds: 3));
        
        // Force app termination for a clean restart
        exit(0);
      }
      
    } catch (e) {
      print('Account deletion error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('ACCOUNT DELETION ERROR: ${e.toString()}'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 5),
          ),
        );
      }
    }
  }

  Future<void> _deleteUserFirestoreData(String userId) async {
    try {
      print('Deleting Firestore data for user: $userId');
      
      // Delete user profile document
      await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .delete();
      print('User profile deleted');

      // Delete user's check-ins
      final checkInsQuery = await FirebaseFirestore.instance
          .collection('checkIns')
          .where('explorerId', isEqualTo: userId)
          .get();
      
      for (var doc in checkInsQuery.docs) {
        await doc.reference.delete();
      }
      print('User check-ins deleted: ${checkInsQuery.docs.length} documents');

      // Delete user's check-in queue entries from all sites
      // Since checkInQueue is a subcollection under sites, we need to query all sites first
      final sitesQuery = await FirebaseFirestore.instance
          .collection('sites')
          .get();
      
      int queueEntriesDeleted = 0;
      for (var siteDoc in sitesQuery.docs) {
        try {
          await FirebaseFirestore.instance
              .collection('sites')
              .doc(siteDoc.id)
              .collection('checkInQueue')
              .doc(userId)
              .delete();
          queueEntriesDeleted++;
        } catch (e) {
          // Document may not exist, continue with other sites
        }
      }
      print('User check-in queue entries deleted: $queueEntriesDeleted documents');

      // Delete user's chat messages
      final messagesQuery = await FirebaseFirestore.instance
          .collection('groupChat')
          .where('userId', isEqualTo: userId)
          .get();
      
      for (var doc in messagesQuery.docs) {
        await doc.reference.delete();
      }
      print('User chat messages deleted: ${messagesQuery.docs.length} documents');

      // Delete user's ratings
      final ratingsQuery = await FirebaseFirestore.instance
          .collection('ratings')
          .where('userId', isEqualTo: userId)
          .get();
      
      for (var doc in ratingsQuery.docs) {
        await doc.reference.delete();
      }
      print('User ratings deleted: ${ratingsQuery.docs.length} documents');

      print('All Firestore data deleted successfully');
    } catch (e) {
      print('Error deleting Firestore data: $e');
      throw e; // Re-throw to be handled by caller
    }
  }

  Future<void> _reauthenticateUser(User user) async {
    try {
      print('Re-authenticating user for account deletion...');
      
      // Check the user's provider data to determine how they signed in
      final providerData = user.providerData;
      print('User provider data: ${providerData.map((p) => p.providerId).toList()}');
      
      if (providerData.any((info) => info.providerId == 'google.com')) {
        // User signed in with Google - re-authenticate with Google
        await _reauthenticateWithGoogle(user);
      } else if (providerData.any((info) => info.providerId == 'password')) {
        // User signed in with email magic link (shows as 'password' provider)
        // For email magic link users, we'll use a simpler approach
        print('User signed in with email magic link, using token refresh');
        await user.getIdToken(true);
        print('Token refreshed successfully for email user');
      } else {
        // Fallback: try to refresh the token
        print('Unknown provider, attempting token refresh');
        await user.getIdToken(true);
        print('Token refreshed successfully');
      }
      
      print('Re-authentication completed successfully');
    } catch (e) {
      print('Re-authentication error: $e');
      // For account deletion, we'll be more lenient with re-authentication
      // If token refresh fails, we'll still attempt the account deletion
      print('Re-authentication failed, but continuing with account deletion...');
    }
  }

  Future<void> _reauthenticateWithGoogle(User user) async {
    try {
      print('Re-authenticating with Google...');
      
      // Trigger Google Sign-In
      final GoogleSignInAccount? googleUser = await _googleSignIn.signIn();
      
      if (googleUser == null) {
        throw Exception('Google sign-in was cancelled');
      }
      
      // Get authentication details
      final GoogleSignInAuthentication googleAuth = await googleUser.authentication;
      
      // Create credential
      final credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );
      
      // Re-authenticate the user
      await user.reauthenticateWithCredential(credential);
      print('Google re-authentication successful');
    } catch (e) {
      print('Google re-authentication error: $e');
      throw Exception('Google re-authentication failed: $e');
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
        // Clear contents but keep the directory structure
        final contents = appDir.listSync();
        for (var item in contents) {
          try {
            await item.delete(recursive: true);
          } catch (e) {
            print('Error deleting ${item.path}: $e');
          }
        }
        print('Application support directory cleared: ${appDir.path}');
      }
    } catch (e) {
      print('Error clearing application support directory: $e');
    }
  }

  Future<void> _clearFirestoreCache() async {
    try {
      // Clear Firestore offline persistence cache
      await FirebaseFirestore.instance.clearPersistence();
      print('Firestore offline cache cleared');
    } catch (e) {
      print('Error clearing Firestore cache: $e');
      // This is expected if there are active listeners, which is fine
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _userBackgroundColor, // User's random color background
      body: SafeArea(
        child: Column(
          children: [
            // Fixed Header with title and salutation
            Container(
              color: _userBackgroundColor,
              padding: const EdgeInsets.all(16.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          'DOORS (${_getFilteredSites().length})',
                          style: TextStyle(
                            fontSize: 36,
                            fontWeight: FontWeight.w900,
                            color: _userTextColor,
                            letterSpacing: -1,
                          ),
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!_hasLocationPermission)
                            IconButton(
                              onPressed: _initializeData,
                              icon: const Icon(
                                Icons.location_off,
                                color: Colors.red,
                                size: 28,
                              ),
                              tooltip: 'ENABLE LOCATION',
                              padding: const EdgeInsets.all(4),
                              constraints: const BoxConstraints(),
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
                    ],
                  ),
                  if (_greetingName != null && _greetingName!.isNotEmpty)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Salutation text - left justified with proper constraints
                        Row(
                          children: [
                            Expanded(
                              child: RichText(
                                text: TextSpan(
                                  text: '${_getTimeBasedGreeting()}, ${_greetingName?.toUpperCase()}',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: _userTextColor,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                                overflow: TextOverflow.ellipsis,
                                maxLines: 2,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                      ],
                    ),
                ],
              ),
            ),

            // Scrollable content below salutation
            Expanded(
              child: GestureDetector(
                onTap: () {
                  // Complete search when tapping outside search field (but keep search active if there's a query)
                  if (_isSearching) {
                    _completeSearch();
                  }
                },
                child: SingleChildScrollView(
                  controller: _scrollController,
                  child: Column(
                    children: [
                      // Instruction text - moved from fixed header to scrollable content
                      Container(
                        color: _userBackgroundColor,
                        padding: const EdgeInsets.fromLTRB(16.0, 0, 16.0, 16.0),
                        width: double.infinity,
                        child: RichText(
                          textAlign: TextAlign.center,
                          text: _getEventGreetingMessageSpan(),
                          overflow: TextOverflow.visible,
                          maxLines: 4,
                        ),
                      ),
                      // Search input field (appears when searching)
                      if (_isSearching)
                        Container(
                          color: _userBackgroundColor,
                          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                          child: TextField(
                            controller: _searchController,
                            focusNode: _searchFocusNode,
                            textInputAction: TextInputAction.search,
                            onChanged: _onSearchChanged,
                            onSubmitted: (_) => _completeSearch(),
                            decoration: InputDecoration(
                              hintText: 'Filter sites...',
                              hintStyle: const TextStyle(
                                color: Colors.black54,
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                              ),
                              filled: true,
                              fillColor: Colors.white,
                              border: OutlineInputBorder(
                                borderSide: const BorderSide(color: Colors.black, width: 2),
                                borderRadius: BorderRadius.circular(0),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderSide: const BorderSide(color: Colors.black, width: 2),
                                borderRadius: BorderRadius.circular(0),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderSide: const BorderSide(color: Colors.black, width: 2),
                                borderRadius: BorderRadius.circular(0),
                              ),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                              suffixIcon: _searchController.text.isNotEmpty
                                  ? IconButton(
                                      onPressed: () {
                                        _searchController.clear();
                                        _onSearchChanged('');
                                      },
                                      icon: const Icon(
                                        Icons.clear,
                                        color: Colors.black54,
                                        size: 20,
                                      ),
                                      tooltip: 'Clear search',
                                    )
                                  : null,
                            ),
                            style: const TextStyle(
                              color: Colors.black,
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),

                      // Open Now toggle
                      Container(
                          color: _userBackgroundColor,
                          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              // Search icon - show different icons based on state
                              IconButton(
                                onPressed: () {
                                  if (_searchQuery.isNotEmpty && !_isSearching) {
                                    // If there's a search query but input is hidden, clear the search
                                    _clearSearch();
                                  } else if (_isSearching) {
                                    // If actively searching, close the search input
                                    _completeSearch();
                                  } else {
                                    // If not searching, start search
                                    _toggleSearch();
                                  }
                                },
                                icon: Icon(
                                  _searchQuery.isNotEmpty && !_isSearching
                                      ? Icons.search_off
                                      : _isSearching
                                          ? Icons.search_off
                                          : Icons.search,
                                  color: _userTextColor,
                                  size: 28,
                                ),
                                tooltip: _searchQuery.isNotEmpty && !_isSearching
                                    ? 'CLEAR SEARCH'
                                    : _isSearching
                                        ? 'FILTER LIST'
                                        : 'FILTER LIST',
                                padding: const EdgeInsets.all(4),
                                constraints: const BoxConstraints(),
                              ),
                              const SizedBox(width: 8),
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  GestureDetector(
                                    onTap: () {
                                      setState(() {
                                        _showOnlyOpenSites = !_showOnlyOpenSites;
                                      });
                                    },
                                    child: Container(
                                      width: 50,
                                      height: 24,
                                      decoration: BoxDecoration(
                                        color: _showOnlyOpenSites ? _userTextColor : _userBackgroundColor,
                                        border: Border.all(color: _userTextColor, width: 2),
                                      ),
                                      child: Stack(
                                        children: [
                                          AnimatedPositioned(
                                            duration: const Duration(milliseconds: 200),
                                            curve: Curves.easeInOut,
                                            left: _showOnlyOpenSites ? 26 : 2,
                                            top: 2,
                                            child: Container(
                                              width: 18,
                                              height: 18,
                                              decoration: BoxDecoration(
                                                color: _showOnlyOpenSites ? _userBackgroundColor : _userTextColor,
                                                border: Border.all(color: _userTextColor, width: 1),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'FILTER BY OPEN NOW',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: _userTextColor,
                                      letterSpacing: 0.3,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),

                      // Site List or Loading/Empty state
                      if (_isLoading)
                        const SizedBox(
                          height: 200,
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      if (!_isLoading && _getFilteredSites().isEmpty)
                        SizedBox(
                          height: 200,
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.all(16.0),
                              child: Text(
                                _searchQuery.isNotEmpty
                                    ? 'NO SITES MATCH "$_searchQuery"'
                                    : _showOnlyOpenSites 
                                        ? 'NO SITES ARE CURRENTLY OPEN'
                                        : 'No sites available',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                  color: _userTextColor,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                        ),
                      if (!_isLoading && _getFilteredSites().isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16.0),
                          child: Column(
                            children: _getFilteredSites().map((site) {
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 16.0),
                                child: _buildSiteCard(site),
                              );
                            }).toList(),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      
      // Bottom Navigation
      bottomNavigationBar: const BottomNavigationWidget(activeTab: 'sites'),
    );
  }

  Widget _buildSiteCard(Site site) {
    final checkInNumber = _userCheckIns[site.id];
    final hasDistanceInfo = site.distanceFromUser != null && site.bearingFromUser != null;
    
    // Use white background for all cards
    Color backgroundColor = Colors.white;
    Color textColor = Colors.black;
    Color borderColor = Colors.black;

    final siteCard = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Distance and hours indicator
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
            // Hours indicator (right side) - always visible
            if (site.startTime != null && site.endTime != null)
              RichText(
                text: TextSpan(
                  text: _formatHours(site.startTime!, site.endTime!),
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
        
        // Site card
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: backgroundColor,
            border: Border.all(color: borderColor, width: 2),
          ),
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Site name and check-in number
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      site.siteName.toUpperCase(),
                      style: TextStyle(
                        fontSize: _siteTitleFontSize,
                        fontWeight: _siteTitleFontWeight,
                        color: textColor,
                        letterSpacing: -1,
                      ),
                    ),
                  ),
                  // Check-in badge (medal/reward)
                  if (checkInNumber != null)
                    Tooltip(
                      message: 'ACHIEVEMENT: CHECKED IN ${checkInNumber} TIME${checkInNumber > 1 ? 'S' : ''}',
                      child: Container(
                        width: 56,
                        height: 56,
                        child: Stack(
                          children: [
                            // Star shape with shadow
                            Positioned(
                              left: 2,
                              top: 2,
                              child: Icon(
                                Icons.star,
                                size: 52,
                                color: Colors.black.withOpacity(0.3),
                              ),
                            ),
                            // Main star
                            Icon(
                              Icons.star,
                              size: 56,
                              color: Colors.black,
                            ),
                            // Number overlay
                            Center(
                              child: Text(
                                checkInNumber.toString(),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              
              const SizedBox(height: 16),
              
              // Action buttons
              Column(
                children: [
                  _buildActionButton(
                    checkInNumber != null ? 'CHECKED IN @ ${_formatCheckInTime(site.id)}' : 'I\'M HERE!',
                    backgroundColor,
                    textColor,
                    borderColor,
                    isActive: false,
                    isDisabled: checkInNumber != null || (_isVolunteer && _shouldDisableVolunteerImHere), // Disable if already checked in OR if volunteer should be disabled based on reassignment logic
                    onPressed: checkInNumber != null || (_isVolunteer && _shouldDisableVolunteerImHere) ? null : () => _onImHere(site),
                  ),
                  const SizedBox(height: 8),
                  _buildActionButton(
                    'ABOUT',
                    backgroundColor,
                    textColor,
                    borderColor,
                    onPressed: () => _onMoreInfo(site),
                  ),
                  const SizedBox(height: 8),
                  _buildActionButton(
                    'NAVIGATE TO',
                    backgroundColor,
                    textColor,
                    borderColor,
                    onPressed: () => _onNavigateToSite(site),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );

    // Wrap with animation if this is the animating site
    if (_isAnimating && _animatingSiteId == site.id) {
      return SwipeToRightAnimation(
        onAnimationComplete: _onAnimationComplete,
        child: siteCard,
      );
    }

    // Wrap with custom swipe gesture for swipe right to check in
    // Only allow swipe if not already checked in AND not a volunteer that should be disabled based on reassignment logic
    if (checkInNumber == null && !(_isVolunteer && _shouldDisableVolunteerImHere)) {
      return _buildSwipeableSiteCard(site, siteCard);
    }

    return siteCard;
  }

  Widget _buildSwipeableSiteCard(Site site, Widget siteCard) {
    return _SwipeableSiteCard(
      site: site,
      onSwipeComplete: () async {
        // Trigger the same behavior as "I'M HERE!" button
        await _onImHere(site);
      },
      child: siteCard,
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


  /// Convert hex color string to Color object
  Color _hexToColor(String hex) {
    // Remove # if present
    hex = hex.replaceAll('#', '');
    // Add alpha if not present
    if (hex.length == 6) {
      hex = 'FF$hex';
    }
    return Color(int.parse(hex, radix: 16));
  }

  /// Determine if a color is light or dark for contrast
  bool _isLightColor(Color color) {
    // Calculate relative luminance
    final luminance = (0.299 * color.red + 0.587 * color.green + 0.114 * color.blue) / 255;
    return luminance > 0.5;
  }

  /// Filter sites based on the "Open Now" toggle and search query
  List<Site> _getFilteredSites() {
    List<Site> filteredSites = _sites;
    
    // Exclude sites where user has already been checked in
    // This prevents duplicate listings between check-in history and SITES tab
    filteredSites = filteredSites.where((site) {
      return !_userCheckIns.containsKey(site.id);
    }).toList();
    
    // Exclude site where user has current "here" location but hasn't been checked in
    // This prevents the "I'm here" card from reappearing when navigating back from check-in screens
    if (_currentHereLocation != null) {
      filteredSites = filteredSites.where((site) {
        // If this is the site where user is currently "here" and they haven't been checked in yet, exclude it
        if (site.id == _currentHereLocation && !_userCheckIns.containsKey(site.id)) {
          return false;
        }
        return true;
      }).toList();
    }
    
    // Apply search filter if there's a search query
    if (_searchQuery.isNotEmpty) {
      filteredSites = filteredSites.where((site) {
        return site.siteName.toLowerCase().contains(_searchQuery) ||
               site.address.toLowerCase().contains(_searchQuery);
      }).toList();
    }
    
    // Apply "Open Now" filter
    if (_showOnlyOpenSites) {
      filteredSites = filteredSites.where((site) {
        final isOpen = site.isCurrentlyOpen;
        return isOpen == true; // Only show sites that are definitely open
      }).toList();
    }
    
    return filteredSites;
  }

  /// Format hours from "HH:MM" format to minimalistic format like "1-5P" or "10A-2P"
  String _formatHours(String startTime, String endTime) {
    try {
      // Parse start time
      final startParts = startTime.split(':');
      final startHour = int.parse(startParts[0]);
      final startMinute = int.parse(startParts[1]);
      
      // Parse end time
      final endParts = endTime.split(':');
      final endHour = int.parse(endParts[0]);
      final endMinute = int.parse(endParts[1]);
      
      // Format start time
      String startFormatted;
      if (startHour == 0) {
        startFormatted = '12A';
      } else if (startHour < 12) {
        startFormatted = '${startHour}A';
      } else if (startHour == 12) {
        startFormatted = '12P';
      } else {
        startFormatted = '${startHour - 12}P';
      }
      
      // Format end time
      String endFormatted;
      if (endHour == 0) {
        endFormatted = '12A';
      } else if (endHour < 12) {
        endFormatted = '${endHour}A';
      } else if (endHour == 12) {
        endFormatted = '12P';
      } else {
        endFormatted = '${endHour - 12}P';
      }
      
      // Check if both times are in the same period (AM/PM)
      final startIsAM = startHour < 12;
      final endIsAM = endHour < 12;
      
      if (startIsAM == endIsAM) {
        // Same period - use minimalistic format
        final startHourOnly = startHour == 0 ? 12 : (startHour > 12 ? startHour - 12 : startHour);
        final endHourOnly = endHour == 0 ? 12 : (endHour > 12 ? endHour - 12 : endHour);
        final period = startIsAM ? 'A' : 'P';
        return '$startHourOnly-$endHourOnly$period';
      } else {
        // Different periods - show both
        return '$startFormatted-$endFormatted';
      }
    } catch (e) {
      return '$startTime-$endTime'; // Fallback to original format
    }
  }

  /// Get the appropriate time-based greeting (morning/afternoon/evening)
  String _getTimeBasedGreeting() {
    final hour = DateTime.now().hour;
    
    if (_isVolunteer) {
      // Volunteer greeting
      if (hour >= 5 && hour < 12) {
        return 'THANKS FOR SERVING AS A VOLUNTEER THIS MORNING';
      } else if (hour >= 12 && hour < 17) {
        return 'THANKS FOR SERVING AS A VOLUNTEER THIS AFTERNOON';
      } else {
        return 'THANKS FOR SERVING AS A VOLUNTEER THIS EVENING';
      }
    } else {
      // Explorer greeting
      if (hour >= 5 && hour < 12) {
        return 'GOOD MORNING';
      } else if (hour >= 12 && hour < 17) {
        return 'GOOD AFTERNOON';
      } else {
        return 'GOOD EVENING';
      }
    }
  }

  /// Get the appropriate emoji based on user type
  String _getUserEmoji() {
    if (_isVolunteer) {
      return '👋'; // Waving hand for volunteers
    } else {
      return '🧭'; // Compass for explorers
    }
  }

  /// Get the appropriate greeting message based on current date vs event date
  String _getEventGreetingMessage() {
    if (_isVolunteer) {
      // Volunteer instruction message
      return 'WHERE WILL YOU BE WELCOMING DOORS OPEN EXPLORERS? PLEASE PRESS [I\'M HERE] BUTTON WHEN YOU\'VE ARRIVED AT THIS SITE AND ARE READY TO USE THIS APP FOR CHECK-INS';
    } else {
      // Explorer instruction message
      return 'WHICH OPEN DOOR WILL YOU EXPLORE? PLEASE PRESS [I\'M HERE] BUTTON WHEN YOU\'VE ENTERED A SITE AND ARE READY FOR A VOLUNTEER TO WELCOME AND CHECK YOU IN';
    }
  }

  /// Get the appropriate greeting message with underlined "I'M HERE" text
  TextSpan _getEventGreetingMessageSpan() {
    if (_isVolunteer) {
      // Volunteer instruction message
      return TextSpan(
        children: [
          TextSpan(
            text: 'WHERE WILL YOU BE WELCOMING DOORS OPEN EXPLORERS? PLEASE PRESS ',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: _userTextColor,
              letterSpacing: 0.3,
            ),
          ),
          TextSpan(
            text: ' I\'M HERE ',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Colors.black,
              letterSpacing: 0.3,
              backgroundColor: Colors.grey[300],
            ),
          ),
          TextSpan(
            text: ' BUTTON WHEN YOU\'VE ARRIVED AT A SITE AND ARE READY TO USE THIS APP FOR CHECKING IN',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: _userTextColor,
              letterSpacing: 0.3,
            ),
          ),
        ],
      );
    } else {
      // Explorer instruction message
      return TextSpan(
        children: [
          TextSpan(
            text: 'WHICH OPEN DOOR WILL YOU EXPLORE? PLEASE PRESS ',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: _userTextColor,
              letterSpacing: 0.3,
            ),
          ),
          TextSpan(
            text: ' I\'M HERE ',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Colors.black,
              letterSpacing: 0.3,
              backgroundColor: Colors.grey[300],
            ),
          ),
          TextSpan(
            text: ' BUTTON WHEN YOU\'VE ARRIVED AT A SITE AND ARE READY TO USE THIS APP FOR CHECKING IN',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: _userTextColor,
              letterSpacing: 0.3,
            ),
          ),
        ],
      );
    }
  }

  /// Toggle search mode
  void _toggleSearch() {
    setState(() {
      _isSearching = !_isSearching;
      if (_isSearching) {
        _searchFocusNode.requestFocus();
      } else {
        _searchFocusNode.unfocus();
      }
    });
  }

  /// Clear search completely (hide input and clear query)
  void _clearSearch() {
    setState(() {
      _isSearching = false;
      _searchQuery = '';
      _searchController.clear();
      _searchFocusNode.unfocus();
    });
  }

  /// Handle search query changes
  void _onSearchChanged(String query) {
    setState(() {
      _searchQuery = query.toLowerCase();
    });
  }

  /// Complete search (hide search input but keep search active if there's a query)
  void _completeSearch() {
    setState(() {
      _isSearching = false;
      _searchFocusNode.unfocus();
    });
  }


  /// Handle animation completion and remove the card from the sites list
  void _onAnimationComplete() async {
    print('=== _onAnimationComplete called ===');
    print('_animatingSiteId: $_animatingSiteId');
    
    if (_animatingSiteId != null) {
      final siteId = _animatingSiteId!;
      print('Processing animation completion for site: $siteId');
      
      // Get the site information before removing it from the list
      final site = _originalSites.firstWhere((s) => s.id == siteId);
      print('Found site: ${site.siteName}');
      
      // Remove the site from both lists
      print('Removing site from lists...');
      setState(() {
        _sites.removeWhere((site) => site.id == siteId);
        _originalSites.removeWhere((site) => site.id == siteId);
        _isAnimating = false;
        _animatingSiteId = null;
        _preventDataReload = false; // Allow data reload again
      });
      print('Site removed from lists, _sites length: ${_sites.length}, _originalSites length: ${_originalSites.length}');
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('SITE MOVED TO CHECK-INS'),
            duration: Duration(seconds: 2),
          ),
        );
        
        // Add a small delay before navigation to ensure the card removal is complete
        // and prevent the sites list from being reloaded
        print('Waiting before navigation to prevent reload...');
        await Future.delayed(const Duration(milliseconds: 100));
        
        // Navigate to appropriate check-in screen based on user role
        print('Navigating to check-in screen...');
        await _navigateToCheckInScreen(siteId, site);
      }
    } else {
      print('No animating site ID found, animation completion ignored');
    }
  }

  /// Fallback method to remove site card if animation completion fails
  void _removeSiteCardFallback(String siteId) {
    print('=== _removeSiteCardFallback called for site: $siteId ===');
    
    // Get the site information before removing it from the list
    final site = _originalSites.firstWhere((s) => s.id == siteId);
    print('Found site: ${site.siteName}');
    
    // Remove the site from both lists
    print('Removing site from lists (fallback)...');
    setState(() {
      _sites.removeWhere((site) => site.id == siteId);
      _originalSites.removeWhere((site) => site.id == siteId);
      _isAnimating = false;
      _animatingSiteId = null;
      _preventDataReload = false; // Allow data reload again
    });
    print('Site removed from lists (fallback), _sites length: ${_sites.length}, _originalSites length: ${_originalSites.length}');
    
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('SITE MOVED TO CHECK-INS'),
          duration: Duration(seconds: 2),
        ),
      );
      
      // Navigate to appropriate check-in screen based on user role
      print('Navigating to check-in screen (fallback)...');
      _navigateToCheckInScreen(siteId, site);
    }
  }

  /// Navigate to the appropriate check-in screen based on user role
  Future<void> _navigateToCheckInScreen(String siteId, Site site) async {
    try {
      // Check if user is a volunteer or admin
      final isVolunteerUser = await _checkInService.isVolunteerOrAdmin();
      
      if (isVolunteerUser) {
        // Navigate to volunteer check-in screen
        if (mounted) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (context) => VolunteerCheckInScreen(site: site),
            ),
          );
        }
      } else {
        // Navigate to explorer check-in screen
        final assignedColor = await _checkInService.getAssignedColor(siteId);
        
        if (assignedColor != null && mounted) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (context) => ExplorerCheckInScreen(
                site: site,
                assignedColor: assignedColor,
              ),
            ),
          );
        } else {
          print('Error: Could not get assigned color for explorer check-in');
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('ERROR: COULD NOT GET ASSIGNED COLOR'),
                backgroundColor: Colors.red,
                duration: Duration(seconds: 2),
              ),
            );
          }
        }
      }
    } catch (e) {
      print('Error navigating to check-in screen: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('ERROR NAVIGATING TO CHECK-IN SCREEN'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  /// Load user's greeting name
  Future<String?> _loadUserGreetingName() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        final userDoc = await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .get();
        if (userDoc.exists) {
          final userData = userDoc.data() as Map<String, dynamic>;
          return userData['greetingName'] as String?;
        }
      }
      return null;
    } catch (e) {
      print('Error loading user greeting name: $e');
      return null;
    }
  }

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
          for (String phoneFormat in phoneFormats) {
            try {
              final phoneQuery = await FirebaseFirestore.instance
                  .collection('checkIns')
                  .where('phoneNumber', isEqualTo: phoneFormat)
                  .where('noAppUser', isEqualTo: true)
                  .where('eventYear', isEqualTo: DateTime.now().year)
                  .get();

              for (var doc in phoneQuery.docs) {
                final data = doc.data();
                final siteId = data['siteId'] as String;
                final timestamp = data['timestamp'];
                
                if (timestamp != null) {
                  final checkInTime = timestamp.toDate();
                  // Only use phone-based timestamp if we don't already have an app-based one
                  // or if the phone-based one is earlier (first check-in)
                  if (!timestamps.containsKey(siteId) || 
                      checkInTime.isBefore(timestamps[siteId]!)) {
                    timestamps[siteId] = checkInTime;
                    print('Using phone-based timestamp for site $siteId: $checkInTime');
                  }
                }
              }
            } catch (e) {
              print('Error querying phone format $phoneFormat: $e');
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

  /// Format check-in time for display
  String _formatCheckInTime(String siteId) {
    final timestamp = _checkInTimestamps[siteId];
    if (timestamp == null) return 'Unknown time';

    final now = DateTime.now();
    final difference = now.difference(timestamp);

    if (difference.inDays > 0) {
      return '${difference.inDays}d ago';
    } else if (difference.inHours > 0) {
      return '${difference.inHours}h ago';
    } else if (difference.inMinutes > 0) {
      return '${difference.inMinutes}m ago';
    } else {
      return 'JUST NOW';
    }
  }
}

class _SettingsDialog extends StatefulWidget {
  final Color userBackgroundColor;
  final Color userTextColor;
  final bool showGreetingNameSection;
  final String? currentGreetingName;
  final bool isAdmin;
  final int? currentDelayTime;
  final VoidCallback onSignOut;
  final Function(String) onUpdateGreetingName;
  final Function(int) onUpdateDelayTime;
  final VoidCallback onDeleteAccount;
  final Function(String) onUpdateRole;
  final String currentRole;
  final VoidCallback onRefresh;
  final String? userPhoneNumber;
  final String? userEmail;
  final String? secondaryContactInfo;
  final Function(String) onUpdateSecondaryContactInfo;

  const _SettingsDialog({
    required this.userBackgroundColor,
    required this.userTextColor,
    required this.showGreetingNameSection,
    this.currentGreetingName,
    required this.isAdmin,
    this.currentDelayTime,
    required this.onSignOut,
    required this.onUpdateGreetingName,
    required this.onUpdateDelayTime,
    required this.onDeleteAccount,
    required this.onUpdateRole,
    required this.currentRole,
    required this.onRefresh,
    this.userPhoneNumber,
    this.userEmail,
    this.secondaryContactInfo,
    required this.onUpdateSecondaryContactInfo,
  });

  @override
  State<_SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<_SettingsDialog> {
  bool _isEditingGreetingName = false;
  late TextEditingController _greetingNameController;
  late String? _currentDisplayedName;
  late int _currentDelayTime;
  bool _isEditingRole = false;
  late TextEditingController _roleController;
  late String _currentDisplayedRole;
  bool _isEditingSecondaryContact = false;
  late TextEditingController _secondaryContactController;
  late String? _currentSecondaryContact;

  @override
  void initState() {
    super.initState();
    _currentDisplayedName = widget.currentGreetingName;
    _greetingNameController = TextEditingController(
      text: _currentDisplayedName ?? '',
    );
    _currentDelayTime = widget.currentDelayTime ?? 2;
    _currentDisplayedRole = widget.currentRole;
    _roleController = TextEditingController();
    _currentSecondaryContact = widget.secondaryContactInfo;
    _secondaryContactController = TextEditingController(
      text: _currentSecondaryContact ?? '',
    );
  }

  @override
  void dispose() {
    _greetingNameController.dispose();
    _roleController.dispose();
    _secondaryContactController.dispose();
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

  // Helper method to determine if we should show email option (user has phone number)
  bool _shouldShowEmailOption() {
    if (widget.userPhoneNumber == null || widget.userPhoneNumber!.isEmpty) {
      return false;
    }
    
    // Check if it's a valid phone number format (10 or 11 digits)
    String digits = widget.userPhoneNumber!.replaceAll(RegExp(r'[^\d]'), '');
    return digits.length == 10 || digits.length == 11;
  }

  // Helper method to determine if we should show phone option (user has email but no phone)
  bool _shouldShowPhoneOption() {
    return widget.userEmail != null && 
           widget.userEmail!.isNotEmpty && 
           !widget.userEmail!.contains('@nonapp.doorsopenbaltimore.local') &&
           (widget.userPhoneNumber == null || widget.userPhoneNumber!.isEmpty);
  }

  // Helper method to get the instruction text
  String _getSecondaryContactInstruction() {
    if (_shouldShowEmailOption()) {
      return 'RECEIVE DOORS OPEN EMAILS?';
    } else if (_shouldShowPhoneOption()) {
      return 'RECEIVE DOORS OPEN TEXTS?';
    }
    return '';
  }

  // Helper method to get the button text
  String _getSecondaryContactButtonText() {
    if (_currentSecondaryContact != null && _currentSecondaryContact!.isNotEmpty) {
      // For phone numbers, format them nicely for display
      if (_shouldShowPhoneOption()) {
        final digits = _currentSecondaryContact!;
        if (digits.length == 10) {
          return '${digits.substring(0, 3)}-${digits.substring(3, 6)}-${digits.substring(6)}'.toUpperCase();
        } else if (digits.length == 11 && digits.startsWith('1')) {
          return '${digits.substring(0, 1)}-${digits.substring(1, 4)}-${digits.substring(4, 7)}-${digits.substring(7)}'.toUpperCase();
        }
      }
      return _currentSecondaryContact!.toUpperCase();
    }
    if (_shouldShowEmailOption()) {
      return 'NO EMAIL FOUND';
    } else if (_shouldShowPhoneOption()) {
      return 'NO PHONE FOUND';
    }
    return '';
  }

  // Helper method to get the input hint text
  String _getSecondaryContactHint() {
    if (_shouldShowEmailOption()) {
      return 'Enter email address (e.g., john@example.com)';
    } else if (_shouldShowPhoneOption()) {
      return 'Enter phone number (e.g., 410-555-1234 or 1-410-555-1234)';
    }
    return '';
  }

  // Helper method to format phone number as user types (using shared service)
  String _formatPhoneNumber(String input) {
    return InputValidationService.formatPhoneNumber(input);
  }

  // Helper method to validate phone number (using shared service)
  bool _isValidPhoneNumber(String phoneNumber) {
    return InputValidationService.isValidPhoneNumber(phoneNumber);
  }

  // Helper method to validate email (using shared service)
  bool _isValidEmail(String email) {
    return InputValidationService.isValidEmail(email);
  }

  // Helper method to get email validation feedback (using shared service)
  String _getEmailValidationFeedback(String email) {
    return InputValidationService.getEmailValidationFeedback(email);
  }

  // Helper method to check if the current input is valid
  bool _isCurrentInputValid() {
    final currentText = _secondaryContactController.text.trim();
    if (currentText.isEmpty) return false;
    
    if (_shouldShowEmailOption()) {
      return _isValidEmail(currentText);
    } else if (_shouldShowPhoneOption()) {
      return _isValidPhoneNumber(currentText);
    }
    return false;
  }

  // Helper method to get the save button text (using shared service)
  String _getSaveButtonText() {
    final currentText = _secondaryContactController.text.trim();
    if (currentText.isEmpty) return 'SAVE';
    
    if (_shouldShowPhoneOption()) {
      return InputValidationService.getPhoneSaveButtonText(currentText);
    } else if (_shouldShowEmailOption()) {
      return InputValidationService.getEmailSaveButtonText(currentText);
    }
    
    return 'SAVE';
  }

  void _handleSecondaryContactChange(String newContact) {
    if (newContact.trim().isNotEmpty && _isCurrentInputValid()) {
      String cleanedContact = newContact.trim();
      
      // For phone numbers, clean up the format (remove dashes, spaces, etc.)
      if (_shouldShowPhoneOption()) {
        cleanedContact = cleanedContact.replaceAll(RegExp(r'[^\d]'), '');
      }
      
      widget.onUpdateSecondaryContactInfo(cleanedContact);
      setState(() {
        _currentSecondaryContact = cleanedContact;
        _isEditingSecondaryContact = false;
      });
    } else {
      setState(() {
        _isEditingSecondaryContact = false;
      });
    }
    _secondaryContactController.clear();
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
          maxHeight: MediaQuery.of(context).size.height * 0.7, // Max 70% of screen height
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
              
              // Secondary contact section (for all user types)
              if (_shouldShowEmailOption() || _shouldShowPhoneOption()) ...[
                Text(
                  _getSecondaryContactInstruction(),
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
                            child: _isEditingSecondaryContact
                                ? TextField(
                                    controller: _secondaryContactController,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.black,
                                    ),
                                    keyboardType: _shouldShowPhoneOption() 
                                        ? TextInputType.phone 
                                        : TextInputType.emailAddress,
                                    textCapitalization: _shouldShowEmailOption() 
                                        ? TextCapitalization.none 
                                        : TextCapitalization.none,
                                    autocorrect: _shouldShowEmailOption() ? false : true,
                                    enableSuggestions: _shouldShowEmailOption() ? false : true,
                                    decoration: InputDecoration(
                                      hintText: _getSecondaryContactHint(),
                                      helperText: _shouldShowEmailOption() && _secondaryContactController.text.isNotEmpty
                                          ? _getEmailValidationFeedback(_secondaryContactController.text)
                                          : null,
                                      helperStyle: TextStyle(
                                        color: _shouldShowEmailOption() && _secondaryContactController.text.isNotEmpty
                                            ? (_isCurrentInputValid() ? Colors.green : Colors.red)
                                            : Colors.grey[600],
                                        fontSize: 12,
                                      ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.zero,
                                        borderSide: BorderSide(
                                          color: _shouldShowEmailOption() && _secondaryContactController.text.isNotEmpty
                                              ? (_isCurrentInputValid() ? Colors.green : Colors.red)
                                              : widget.userTextColor, 
                                          width: 2
                                        ),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.zero,
                                        borderSide: BorderSide(
                                          color: _shouldShowEmailOption() && _secondaryContactController.text.isNotEmpty
                                              ? (_isCurrentInputValid() ? Colors.green : Colors.red)
                                              : widget.userTextColor, 
                                          width: 2
                                        ),
                                      ),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    ),
                                    onChanged: (value) {
                                      if (_shouldShowPhoneOption()) {
                                        // Format phone number as user types
                                        final formatted = _formatPhoneNumber(value);
                                        if (formatted != value) {
                                          _secondaryContactController.value = TextEditingValue(
                                            text: formatted,
                                            selection: TextSelection.collapsed(offset: formatted.length),
                                          );
                                        }
                                      }
                                      // Trigger rebuild to update save button state
                                      setState(() {});
                                    },
                                    onSubmitted: (value) {
                                      if (_isCurrentInputValid()) {
                                        _handleSecondaryContactChange(value);
                                      }
                                    },
                                  )
                                : ElevatedButton(
                                    onPressed: () {
                                      setState(() {
                                        _isEditingSecondaryContact = true;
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
                                      _getSecondaryContactButtonText(),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 16,
                                      ),
                                    ),
                                  ),
                          ),
                          if (!_isEditingSecondaryContact) ...[
                            const SizedBox(width: 8),
                            GestureDetector(
                              onTap: () {
                                setState(() {
                                  _isEditingSecondaryContact = true;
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
                      if (_isEditingSecondaryContact) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton(
                                onPressed: _isCurrentInputValid() ? () {
                                  _handleSecondaryContactChange(_secondaryContactController.text);
                                } : null,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: _isCurrentInputValid() ? Colors.green : Colors.grey[300],
                                  foregroundColor: _isCurrentInputValid() ? Colors.white : Colors.grey[600],
                                  shape: const RoundedRectangleBorder(
                                    borderRadius: BorderRadius.zero,
                                  ),
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                ),
                                child: Text(
                                  _getSaveButtonText(),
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
                                  _secondaryContactController.text = _currentSecondaryContact ?? '';
                                  setState(() {
                                    _isEditingSecondaryContact = false;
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
          const SizedBox(height: 30),
          
          // Account deletion section
          Text(
            'DELETE YOUR ACCOUNT AND DATA FOREVER? DELETION IS IRREVERSIBLE.',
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

class _SwipeableSiteCard extends StatefulWidget {
  final Site site;
  final Future<void> Function() onSwipeComplete;
  final Widget child;

  const _SwipeableSiteCard({
    required this.site,
    required this.onSwipeComplete,
    required this.child,
  });

  @override
  State<_SwipeableSiteCard> createState() => _SwipeableSiteCardState();
}

class _SwipeableSiteCardState extends State<_SwipeableSiteCard> {
  double _dragDistance = 0.0;
  bool _isDragging = false;
  bool _showConfirmationButtons = false;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final threshold = screenWidth * 0.3; // Show buttons after 30% swipe
    
    return GestureDetector(
      onPanStart: (details) {
        setState(() {
          _isDragging = true;
          _dragDistance = 0.0;
          _showConfirmationButtons = false;
        });
      },
      onPanUpdate: (details) {
        if (_showConfirmationButtons) {
          // When buttons are showing, allow leftward swipes to cancel
          if (details.delta.dx < 0) {
            setState(() {
              _dragDistance += details.delta.dx;
              if (_dragDistance < threshold) {
                _showConfirmationButtons = false;
              }
            });
          }
        } else {
          // Only allow rightward swipes to show buttons
          if (details.delta.dx > 0) {
            setState(() {
              _dragDistance += details.delta.dx;
              _showConfirmationButtons = _dragDistance >= threshold;
            });
          }
        }
      },
      onPanEnd: (details) async {
        setState(() {
          _isDragging = false;
        });
        
        // If user didn't swipe far enough to show buttons, reset
        if (_dragDistance < threshold) {
          setState(() {
            _dragDistance = 0.0;
            _showConfirmationButtons = false;
          });
        }
        // If buttons are showing, keep them visible until user taps one
      },
      child: Stack(
        children: [
          // Background with confirmation buttons
          if (_showConfirmationButtons)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: _dragDistance.clamp(0.0, screenWidth * 0.6),
              child: Container(
                color: Colors.grey[100],
                child: Row(
                  children: [
                    // Green check button (left half of swiped space)
                    Expanded(
                      child: GestureDetector(
                        onTap: () async {
                          await widget.onSwipeComplete();
                          setState(() {
                            _dragDistance = 0.0;
                            _showConfirmationButtons = false;
                          });
                        },
                        child: Container(
                          color: Colors.green,
                          child: const Center(
                            child: Icon(
                              Icons.check,
                              color: Colors.white,
                              size: 40,
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Red X button (right half of swiped space)
                    Expanded(
                      child: GestureDetector(
                        onTap: () {
                          setState(() {
                            _dragDistance = 0.0;
                            _showConfirmationButtons = false;
                          });
                        },
                        child: Container(
                          color: Colors.red,
                          child: const Center(
                            child: Icon(
                              Icons.close,
                              color: Colors.white,
                              size: 40,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          // The actual site card with transform applied
          Transform.translate(
            offset: Offset(_dragDistance.clamp(0.0, screenWidth * 0.6), 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}
