import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import '../../services/user_color_service.dart';
import '../../services/checkin_service.dart';
import '../../services/emulator_sync_service.dart';
import '../../models/site.dart';
import '../../widgets/bottom_navigation_widget.dart';

class LogsScreen extends StatefulWidget {
  const LogsScreen({super.key});

  @override
  State<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends State<LogsScreen> {
  final UserColorService _userColorService = UserColorService();
  final CheckInService _checkInService = CheckInService();
  
  // User color variables
  Color _userBackgroundColor = const Color(0xFFFFD700); // Default yellow
  Color _userTextColor = Colors.black;
  
  // Loading states
  bool _isLoading = true;
  bool _isAdmin = false;
  
  // Sites data
  List<Map<String, dynamic>> _sitesWithCounts = [];
  String _sitesSortBy = 'alphabetical'; // 'alphabetical' or 'checkins'
  bool _isSitesExpanded = true; // Controls sites section visibility
  
  // Users data
  List<Map<String, dynamic>> _users = [];
  String _usersSortBy = 'date'; // 'date', 'alphabetical', 'ratings', 'checkins', 'messages'
  bool _isUsersExpanded = true; // Controls users section visibility

  @override
  void initState() {
    super.initState();
    _initializeScreen();
  }

  Future<void> _initializeScreen() async {
    await _loadUserColors();
    await _checkAdminStatus();
    if (_isAdmin) {
      await _loadSitesData();
      await _loadUsersData();
    }
    setState(() {
      _isLoading = false;
    });
  }

  Future<void> _loadUserColors() async {
    final userColors = await _userColorService.getUserColors();
    setState(() {
      _userBackgroundColor = userColors['background']!;
      _userTextColor = userColors['text']!;
    });
  }

  Future<void> _checkAdminStatus() async {
    try {
      final isAdmin = await _checkInService.isAdmin();
      setState(() {
        _isAdmin = isAdmin;
      });
    } catch (e) {
      print('Error checking admin status: $e');
      setState(() {
        _isAdmin = false;
      });
    }
  }

  Future<void> _loadSitesData() async {
    try {
      // Load sites
      final sitesQuery = await FirebaseFirestore.instance.collection('sites').get();
      final sites = sitesQuery.docs.map((doc) {
        return Site.fromFirestore(doc);
      }).toList();

      // Get check-in counts for each site
      final sitesWithCounts = <Map<String, dynamic>>[];
      for (final site in sites) {
        final checkInsQuery = await FirebaseFirestore.instance
            .collection('checkIns')
            .where('siteId', isEqualTo: site.id)
            .get();
        
        // Sum up party sizes from all check-ins
        int totalPartySize = 0;
        for (var doc in checkInsQuery.docs) {
          final data = doc.data();
          final partySize = data['partySize'] as int? ?? 1; // Default to 1 if partySize is missing
          totalPartySize += partySize;
        }
        
        sitesWithCounts.add({
          'site': site,
          'checkInCount': totalPartySize,
        });
      }

      setState(() {
        _sitesWithCounts = sitesWithCounts;
      });
      
      _sortSites();
    } catch (e) {
      print('Error loading sites data: $e');
    }
  }

  Future<void> _loadUsersData() async {
    try {
      final usersQuery = await FirebaseFirestore.instance.collection('users').get();
      final users = <Map<String, dynamic>>[];

      for (final userDoc in usersQuery.docs) {
        try {
          final userData = userDoc.data();
          final userId = userDoc.id;

          // Determine user type first to use correct check-in calculation
          String userType = 'EXPLORER';
          bool isVolunteerOrAdmin = false;
          if (userData['roles'] != null) {
            final roles = userData['roles'] as Map<String, dynamic>;
            // Check both admin_2025 and admin fields for backward compatibility
            if (roles['admin_2025'] == true || roles['admin'] == true) {
              userType = 'ADMIN';
              isVolunteerOrAdmin = true;
            } else if (roles['volunteer_2025'] == true || roles['volunteer'] == true) {
              userType = 'VOLUNTEER';
              isVolunteerOrAdmin = true;
            }
          }

          // Get check-in count using appropriate logic based on user type
          int checkInCount = 0;
          try {
            if (isVolunteerOrAdmin) {
              // For volunteers/admins: sum partySize from check-ins where volunteerId equals userId
              final checkInsQuery = await FirebaseFirestore.instance
                  .collection('checkIns')
                  .where('volunteerId', isEqualTo: userId)
                  .get();
              
              for (var doc in checkInsQuery.docs) {
                final data = doc.data();
                final partySize = data['partySize'] as int? ?? 1;
                checkInCount += partySize;
              }
            } else {
              // For explorers: count unique sites from check-ins where explorerId equals userId
              // (matching getExplorerCheckInCountStream logic exactly)
              final checkInsQuery = await FirebaseFirestore.instance
                  .collection('checkIns')
                  .where('explorerId', isEqualTo: userId)
                  .where('isAppUser', isEqualTo: true)
                  .get();
              
              final uniqueSites = <String>{};
              
              // Add sites from explorer collection
              for (var doc in checkInsQuery.docs) {
                final data = doc.data();
                final siteId = data['siteId'] as String;
                uniqueSites.add(siteId);
              }
              
              // Add sites from volunteer collection
              final volunteerCheckInsQuery = await FirebaseFirestore.instance
                  .collection('volunteerCheckIn')
                  .where('volunteerId', isEqualTo: userId)
                  .get();
              
              for (var doc in volunteerCheckInsQuery.docs) {
                final data = doc.data();
                final siteId = data['siteId'] as String;
                uniqueSites.add(siteId);
              }
              
              // Add sites from phone-based check-ins (for converted no-app users)
              final convertedFromNonApp = userData['convertedFromNonApp'] as bool?;
              final phoneNumber = userData['phoneNumber'] as String?;
              
              if (convertedFromNonApp == true && phoneNumber != null) {
                // Generate multiple phone number formats to search (same logic as BadgeService)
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
                    final phoneCheckInsSnapshot = await FirebaseFirestore.instance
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
              
              checkInCount = uniqueSites.length;
            }
          } catch (e) {
            print('Error getting check-ins for user $userId: $e');
          }

          // Get ratings count
          int ratingsCount = 0;
          try {
            final ratingsQuery = await FirebaseFirestore.instance
                .collection('ratings')
                .where('userId', isEqualTo: userId)
                .get();
            ratingsCount = ratingsQuery.docs.length;
          } catch (e) {
            print('Error getting ratings for user $userId: $e');
          }

          // Get visible messages count (matching BALT navbar logic)
          int messagesCount = 0;
          try {
            final messagesQuery = await FirebaseFirestore.instance
                .collection('groupChat')
                .where('userId', isEqualTo: userId)
                .get();
            
            // Count only visible and non-pending messages (matching BALT navbar logic)
            for (var doc in messagesQuery.docs) {
              final data = doc.data();
              if (data['isVisible'] == true && data['isPendingModeration'] == false) {
                messagesCount++;
              }
            }
          } catch (e) {
            print('Error getting messages for user $userId: $e');
          }


        // Use greetingName if it exists and is not empty, otherwise use email prefix
        String greetingName = userData['greetingName'] ?? '';
        if (greetingName.isEmpty) {
          final email = userData['email'] ?? '';
          if (email.isNotEmpty) {
            greetingName = email.split('@')[0].toUpperCase(); // Use email prefix
          } else {
            greetingName = 'NO NAME';
          }
        }
        
        // Handle special cases for display names
        String displayName = greetingName;
        if (greetingName == 'Anonymous Explorer') {
          displayName = userData['anonID'] ?? 'Anonymous Explorer';
        } else if (greetingName == 'Non-App Explorer') {
          displayName = userData['phoneNumber'] ?? 'Non-App Explorer';
        }
          users.add({
            'id': userId,
            'greetingName': greetingName,
            'displayName': displayName,
            'email': userData['email'] ?? '',
            'userType': userType,
            'createdAt': userData['createdAt'] ?? Timestamp.now(),
            'checkInCount': checkInCount,
            'ratingsCount': ratingsCount,
            'messagesCount': messagesCount,
          });
          
        } catch (e) {
          print('Error processing user ${userDoc.id}: $e');
        }
      }

      if (mounted) {
        setState(() {
          _users = users;
        });
        _sortUsers();
      }
    } catch (e) {
      print('Error loading users data: $e');
    }
  }

  void _sortSites() {
    setState(() {
      if (_sitesSortBy == 'alphabetical') {
        _sitesWithCounts.sort((a, b) => (a['site'] as Site).siteName.compareTo((b['site'] as Site).siteName));
      } else if (_sitesSortBy == 'checkins') {
        _sitesWithCounts.sort((a, b) => (b['checkInCount'] as int).compareTo(a['checkInCount'] as int));
      }
    });
  }

  void _sortUsers() {
    setState(() {
      if (_usersSortBy == 'date') {
        _users.sort((a, b) => (b['createdAt'] as Timestamp).compareTo(a['createdAt'] as Timestamp));
      } else if (_usersSortBy == 'alphabetical') {
        _users.sort((a, b) => (a['displayName'] as String).compareTo(b['displayName'] as String));
      } else if (_usersSortBy == 'ratings') {
        _users.sort((a, b) => (b['ratingsCount'] as int).compareTo(a['ratingsCount'] as int));
      } else if (_usersSortBy == 'checkins') {
        _users.sort((a, b) => (b['checkInCount'] as int).compareTo(a['checkInCount'] as int));
      } else if (_usersSortBy == 'messages') {
        _users.sort((a, b) => (b['messagesCount'] as int).compareTo(a['messagesCount'] as int));
      }
    });
  }

  Future<void> _deleteSite(Site site, int checkInCount) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          backgroundColor: Colors.white,
          title: Text(
            'DELETE SITE',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: Colors.black,
            ),
          ),
          content: Text(
            'ARE YOU SURE YOU WANT TO DELETE "${site.siteName.toUpperCase()}"?\n\nThis will remove the site from the DOORS list but will preserve all historical data (check-ins, ratings, etc.) for $checkInCount total visitors.\n\nTHIS ACTION CANNOT BE UNDONE.',
            style: TextStyle(
              fontSize: 16,
              color: Colors.black,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(
                'CANCEL',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Colors.grey[600],
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(
                'DELETE',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Colors.red,
                ),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed == true) {
      try {
        // Only delete the site document - preserve all historical data
        await FirebaseFirestore.instance.collection('sites').doc(site.id).delete();

        // Reload data
        await _loadSitesData();

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('SITE "${site.siteName.toUpperCase()}" REMOVED FROM SITES LIST'),
              backgroundColor: Colors.green,
              duration: const Duration(seconds: 2),
            ),
          );
        }
      } catch (e) {
        print('Error deleting site: $e');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('ERROR DELETING SITE'),
              backgroundColor: Colors.red,
              duration: Duration(seconds: 2),
            ),
          );
        }
      }
    }
  }

  Future<void> _deleteUser(Map<String, dynamic> user) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          backgroundColor: Colors.white,
          title: Text(
            'DELETE USER',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: Colors.black,
            ),
          ),
          content: Text(
            'ARE YOU SURE YOU WANT TO DELETE "${(user['displayName'] as String).toUpperCase()}"?\n\nThis will delete:\n• ${user['ratingsCount']} ratings\n• ${user['checkInCount']} check-ins\n• ${user['messagesCount']} messages\n• Firebase Authentication account\n• All user sessions\n\nThis is equivalent to the user deleting their own account.\n\nTHIS ACTION CANNOT BE UNDONE.',
            style: TextStyle(
              fontSize: 16,
              color: Colors.black,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(
                'CANCEL',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Colors.grey[600],
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(
                'DELETE',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Colors.red,
                ),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed == true) {
      try {
        final userId = user['id'] as String;
        
        // Show loading indicator
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Deleting user account...'),
              backgroundColor: Colors.orange,
              duration: Duration(seconds: 5),
            ),
          );
        }

        // Try Cloud Function for comprehensive user deletion (equivalent to self-deletion)
        try {
          final functions = FirebaseFunctions.instance;
          final callable = functions.httpsCallable('adminDeleteUser');
          
          final result = await callable.call({
            'userId': userId,
          });

          print('Admin delete user result: ${result.data}');
        } catch (functionError) {
          print('Cloud Function not available, falling back to direct deletion: $functionError');
          
          // Fallback: Direct Firestore deletion (original method)
          await _deleteUserDirectly(userId);
        }

        // Reload data
        await _loadUsersData();

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('USER "${(user['displayName'] as String).toUpperCase()}" DELETED'),
              backgroundColor: Colors.green,
              duration: const Duration(seconds: 3),
            ),
          );
        }
      } catch (e) {
        print('Error deleting user: $e');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('ERROR DELETING USER: ${e.toString()}'),
              backgroundColor: Colors.red,
              duration: const Duration(seconds: 4),
            ),
          );
        }
      }
    }
  }

  // Fallback method for direct Firestore deletion (original admin deletion logic)
  Future<void> _deleteUserDirectly(String userId) async {
    print('Using direct Firestore deletion for user: $userId');
    
    // Delete user's check-ins
    final checkInsQuery = await FirebaseFirestore.instance
        .collection('checkIns')
        .where('explorerId', isEqualTo: userId)
        .get();
    
    for (final checkInDoc in checkInsQuery.docs) {
      await checkInDoc.reference.delete();
    }

    // Delete user's ratings
    final ratingsQuery = await FirebaseFirestore.instance
        .collection('ratings')
        .where('userId', isEqualTo: userId)
        .get();
    
    for (final ratingDoc in ratingsQuery.docs) {
      await ratingDoc.reference.delete();
    }

    // Delete user's messages
    final messagesQuery = await FirebaseFirestore.instance
        .collection('groupChat')
        .where('userId', isEqualTo: userId)
        .get();
    
    for (final messageDoc in messagesQuery.docs) {
      await messageDoc.reference.delete();
    }

    // Delete user's check-in queue entries
    final sitesQuery = await FirebaseFirestore.instance.collection('sites').get();
    for (final siteDoc in sitesQuery.docs) {
      try {
        await FirebaseFirestore.instance
            .collection('sites')
            .doc(siteDoc.id)
            .collection('checkInQueue')
            .doc(userId)
            .delete();
      } catch (e) {
        // Document may not exist, continue
      }
    }

    // Delete the user document
    await FirebaseFirestore.instance.collection('users').doc(userId).delete();
    
    print('Direct Firestore deletion completed for user: $userId');
  }

  String _formatHours(String startTime, String endTime) {
    String formatTime(String time) {
      try {
        final parts = time.split(':');
        if (parts.length != 2) return time;
        
        final hour = int.parse(parts[0]);
        final minute = int.parse(parts[1]);
        final period = hour >= 12 ? 'PM' : 'AM';
        final displayHour = hour > 12 ? hour - 12 : (hour == 0 ? 12 : hour);
        final minuteStr = minute.toString().padLeft(2, '0');
        return '$displayHour:$minuteStr$period';
      } catch (e) {
        return time; // Return original if parsing fails
      }
    }
    
    return '${formatTime(startTime)} - ${formatTime(endTime)}';
  }

  String _formatDate(Timestamp timestamp) {
    final date = timestamp.toDate();
    
    // Format: MM/DD/YYYY HH:MM AM/PM
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    final year = date.year.toString();
    
    int hour = date.hour;
    final minute = date.minute.toString().padLeft(2, '0');
    String period = 'AM';
    
    if (hour == 0) {
      hour = 12;
    } else if (hour == 12) {
      period = 'PM';
    } else if (hour > 12) {
      hour -= 12;
      period = 'PM';
    }
    
    return '$month/$day/$year $hour:$minute $period';
  }

  Future<void> _refreshData() async {
    if (!_isAdmin) return;
    
    setState(() {
      _isLoading = true;
    });

    try {
      await _loadSitesData();
      await _loadUsersData();
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('DATA REFRESHED'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      print('Error refreshing data: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('ERROR REFRESHING DATA'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  void _showConfigOptions() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          backgroundColor: Colors.white,
          title: const Text(
            'LOGS CONFIG',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: Colors.black,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'CURRENT SETTINGS:',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Colors.black,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '• Sites sorted by: ${_sitesSortBy.toUpperCase()}',
                style: const TextStyle(
                  fontSize: 16,
                  color: Colors.black,
                ),
              ),
              Text(
                '• Users sorted by: ${_usersSortBy.toUpperCase()}',
                style: const TextStyle(
                  fontSize: 16,
                  color: Colors.black,
                ),
              ),
              Text(
                '• Sites section: ${_isSitesExpanded ? "EXPANDED" : "COLLAPSED"}',
                style: const TextStyle(
                  fontSize: 16,
                  color: Colors.black,
                ),
              ),
              Text(
                '• Users section: ${_isUsersExpanded ? "EXPANDED" : "COLLAPSED"}',
                style: const TextStyle(
                  fontSize: 16,
                  color: Colors.black,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Use the dropdown menus in each section to change sorting options, or tap section headers to expand/collapse.',
                style: TextStyle(
                  fontSize: 16,
                  color: Colors.grey[600],
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text(
                'CLOSE',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Colors.blue,
                ),
              ),
            ),
          ],
        );
      },
    );
  }


  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        backgroundColor: _userBackgroundColor,
        body: const Center(
          child: CircularProgressIndicator(),
        ),
      );
    }

    if (!_isAdmin) {
      return Scaffold(
        backgroundColor: _userBackgroundColor,
        body: Center(
          child: Text(
            'ACCESS DENIED\nADMIN ONLY',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w900,
              color: _userTextColor,
            ),
          ),
        ),
        bottomNavigationBar: const BottomNavigationWidget(activeTab: 'logs'),
      );
    }

    return Scaffold(
      backgroundColor: _userBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            // Header
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16.0),
              child: Row(
                children: [
                  // Left-justified LOGS title
                  Text(
                    'LOGS',
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w900,
                      color: _userTextColor,
                      letterSpacing: 2,
                    ),
                  ),
                  
                  const Spacer(),
                  
                  // Right-justified icons
                  Row(
                    children: [
                      // Refresh icon
                      GestureDetector(
                        onTap: _refreshData,
                        child: Container(
                          padding: const EdgeInsets.all(8.0),
                          child: Icon(
                            Icons.refresh,
                            size: 28,
                            color: _userTextColor,
                          ),
                        ),
                      ),
                      
                      const SizedBox(width: 8),
                      
                      // Config icon
                      GestureDetector(
                        onTap: _showConfigOptions,
                        child: Container(
                          padding: const EdgeInsets.all(8.0),
                          child: Icon(
                            Icons.settings,
                            size: 28,
                            color: _userTextColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            
            // Content
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  children: [
                    // Sites section
                    _buildSitesSection(),
                    
                    const SizedBox(height: 32),
                    
                    // Users section
                    _buildUsersSection(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: const BottomNavigationWidget(activeTab: 'logs'),
    );
  }

  Widget _buildSitesSection() {
    final totalCheckIns = _sitesWithCounts.fold<int>(0, (total, item) => total + (item['checkInCount'] as int));
    
    return Column(
      children: [
        // Section header with collapse/expand functionality
        GestureDetector(
          onTap: () {
            setState(() {
              _isSitesExpanded = !_isSitesExpanded;
            });
          },
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Expanded(
                  child:                       Text(
                        'WHICH DOORS ARE OPEN TODAY?\n(CENSUS $totalCheckIns)',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: _userTextColor,
                          letterSpacing: 0.3,
                        ),
                      ),
                ),
                const SizedBox(width: 8),
                Icon(
                  _isSitesExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                  color: _userTextColor,
                  size: 24,
                ),
              ],
            ),
          ),
        ),
        
        // Collapsible content
        if (_isSitesExpanded) ...[
          const SizedBox(height: 16),
          
          // Sort dropdown
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              border: Border.all(color: _userTextColor, width: 2),
              color: Colors.white,
            ),
            child: DropdownButton<String>(
              value: _sitesSortBy,
              onChanged: (String? newValue) {
                if (newValue != null) {
                  setState(() {
                    _sitesSortBy = newValue;
                  });
                  _sortSites();
                }
              },
              underline: Container(),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: Colors.black,
              ),
              items: const [
                DropdownMenuItem(value: 'alphabetical', child: Text('SORTED BY: ALPHABETICAL (A->Z)')),
                DropdownMenuItem(value: 'checkins', child: Text('SORTED BY: CENSUS (highest first)')),
              ],
            ),
          ),
          
          const SizedBox(height: 16),
          
          // Sites list
          ...(_sitesWithCounts.map((item) => _buildSiteCard(item['site'] as Site, item['checkInCount'] as int))),
        ],
      ],
    );
  }

  Widget _buildSiteCard(Site site, int checkInCount) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      child: Column(
        children: [
          // Hours indicator (top right)
          Row(
            children: [
              const Spacer(),
              if (site.startTime != null && site.endTime != null)
                Text(
                  _formatHours(site.startTime!, site.endTime!),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _userTextColor,
                  ),
                ),
            ],
          ),
          
          const SizedBox(height: 4),
          
          // Site card
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: Colors.grey[400]!, width: 2),
            ),
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Delete button (no site name display outside button)
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => _deleteSite(site, checkInCount),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.grey[400],
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.all(12),
                      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
                    ),
                    child: Text(
                      'DELETE ${site.siteName.toUpperCase()} (CENSUS $checkInCount)',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUsersSection() {
    final totalUsers = _users.length;
    
    return Column(
      children: [
        // Section header with collapse/expand functionality
        GestureDetector(
          onTap: () {
            setState(() {
              _isUsersExpanded = !_isUsersExpanded;
            });
          },
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        'WHO ARE KNOWN USERS? ($totalUsers)',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: _userTextColor,
                          letterSpacing: 0.3,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'KEY: SitesRated|CheckIns|ChatMessages',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: _userTextColor,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  _isUsersExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                  color: _userTextColor,
                  size: 24,
                ),
              ],
            ),
          ),
        ),
        
        // Collapsible content
        if (_isUsersExpanded) ...[
          const SizedBox(height: 16),
          
          // Sort dropdown
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              border: Border.all(color: _userTextColor, width: 2),
              color: Colors.white,
            ),
            child: DropdownButton<String>(
              value: _usersSortBy,
              onChanged: (String? newValue) {
                if (newValue != null) {
                  setState(() {
                    _usersSortBy = newValue;
                  });
                  _sortUsers();
                }
              },
              underline: Container(),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: Colors.black,
              ),
              items: const [
                DropdownMenuItem(value: 'date', child: Text('SORTED BY: DATE (most recent first)')),
                DropdownMenuItem(value: 'alphabetical', child: Text('SORTED BY: ALPHABETICAL (A->Z)')),
                DropdownMenuItem(value: 'ratings', child: Text('SORTED BY: RATINGS (highest first)')),
                DropdownMenuItem(value: 'checkins', child: Text('SORTED BY: CENSUS (highest first)')),
                DropdownMenuItem(value: 'messages', child: Text('SORTED BY: MESSAGES (highest first)')),
              ],
            ),
          ),
          
          const SizedBox(height: 16),
          
          // Users list
          if (_isLoading)
            Container(
              padding: const EdgeInsets.all(16),
              child: CircularProgressIndicator(
                color: _userTextColor,
              ),
            )
          else if (_users.isEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              child: Text(
                'NO USERS FOUND (${_users.length} users loaded)',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: _userTextColor,
                ),
                textAlign: TextAlign.center,
              ),
            )
          else
            ...(_users.map((user) => _buildUserCard(user))),
        ],
      ],
    );
  }

  Widget _buildUserCard(Map<String, dynamic> user) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      child: Column(
        children: [
          // User type and creation date (top)
          Row(
            children: [
              Text(
                user['userType'] as String,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: _userTextColor,
                ),
              ),
              const Spacer(),
              Text(
                _formatDate(user['createdAt'] as Timestamp),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: _userTextColor,
                ),
              ),
            ],
          ),
          
          const SizedBox(height: 4),
          
          // User card
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: Colors.grey[400]!, width: 2),
            ),
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Delete button (no greeting name display outside button)
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => _deleteUser(user),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.grey[400],
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.all(12),
                      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
                    ),
                    child: Text(
                      'DELETE ${(user['displayName'] as String).toUpperCase()} (${user['ratingsCount']} | ${user['checkInCount']} | ${user['messagesCount']})',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
