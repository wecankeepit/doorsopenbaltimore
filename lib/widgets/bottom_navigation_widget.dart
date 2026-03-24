import 'package:flutter/material.dart';
import '../features/sites/site_list_screen.dart';
import '../features/checkin/volunteer_checkin_screen.dart';
import '../features/checkin/explorer_checkin_screen.dart';
import '../features/chat/group_chat_screen.dart';
import '../features/logs/logs_screen.dart';
import '../services/user_color_service.dart';
import '../services/checkin_service.dart';
import '../services/site_service.dart';
import '../services/badge_service.dart';
import '../services/badge_manager.dart';
import '../models/site.dart';
import 'number_badge_widget.dart';
import '../main.dart';

class BottomNavigationWidget extends StatefulWidget {
  final String activeTab;

  const BottomNavigationWidget({
    super.key,
    required this.activeTab,
  });

  @override
  State<BottomNavigationWidget> createState() => _BottomNavigationWidgetState();
}

class _BottomNavigationWidgetState extends State<BottomNavigationWidget> {
  final UserColorService _userColorService = UserColorService();
  final CheckInService _checkInService = CheckInService();
  final SiteService _siteService = SiteService();
  final BadgeService _badgeService = BadgeService();
  final BadgeManager _badgeManager = BadgeManager();
  Color _userBackgroundColor = const Color(0xFFFFD700); // Default yellow
  Color _userTextColor = Colors.black;
  bool _isVolunteer = false;
  bool _isAdmin = false;
  bool _isVolunteerOrAdmin = false;
  bool _isLoading = true;
  int _filteredSitesCount = 0;
  Map<String, int> _userCheckIns = {};
  String? _currentHereLocation;
  bool _hasUserEverCheckedIn = false;

  @override
  void initState() {
super.initState();
    _checkDeletedUserOnInit();
    _loadUserColors();
    _loadUserType();
    _loadUserData();
    _initializeBadgeManager();
    
    // Listen to badge manager changes
    _badgeManager.addListener(_onBadgeManagerChanged);
  }

  Future<void> _initializeBadgeManager() async {
    // Initialize the badge manager
    await _badgeManager.initialize();
  }

  @override
  void dispose() {
    _badgeManager.removeListener(_onBadgeManagerChanged);
    super.dispose();
  }

  @override
  void didUpdateWidget(BottomNavigationWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Only reload data if the active tab changed
    if (oldWidget.activeTab != widget.activeTab) {
      // Small delay to prevent rapid listener recreation when switching tabs
      Future.delayed(const Duration(milliseconds: 200), () {
        if (mounted) {
          _loadUserData();
        }
      });
    }
  }

  void _onBadgeManagerChanged() {
    print('BottomNav: _onBadgeManagerChanged called, hasWaitingExplorers: ${_badgeManager.hasWaitingExplorers}');
    if (mounted) {
      print('BottomNav: Calling setState() to rebuild navbar');
      setState(() {
        // Badge counts are automatically updated through the BadgeManager
      });
      
      // Also refresh user data to check if OPENED tab should now be shown
      _loadUserData();
      
      print('BottomNav: setState() completed');
    } else {
      print('BottomNav: Widget not mounted, cannot call setState()');
    }
  }
  
  /// Check if user was deleted by admin when bottom navigation initializes
  void _checkDeletedUserOnInit() async {
    // Small delay to ensure context is available
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final isValidUser = await AuthWrapper.checkForDeletedAccount(context);
      if (!isValidUser) {
        print('User account was deleted by admin during bottom navigation init, signed out automatically');
        // User will be signed out automatically by checkForDeletedAccount
      }
    });
  }

  Future<void> _loadUserColors() async {
    final userColors = await _userColorService.getUserColors();
    setState(() {
      _userBackgroundColor = userColors['background']!;
      _userTextColor = userColors['text']!;
    });
  }

  Future<void> _loadUserType() async {
    try {
      final isVolunteer = await _checkInService.isVolunteer();
      final isAdmin = await _checkInService.isAdmin();
      final isVolunteerOrAdmin = isVolunteer || isAdmin;
      setState(() {
        _isVolunteer = isVolunteer;
        _isAdmin = isAdmin;
        _isVolunteerOrAdmin = isVolunteerOrAdmin;
        _isLoading = false;
      });
      
      // Initialize check-in badge with the correct user type
      await _badgeManager.initializeCheckInBadge(isVolunteerOrAdmin);
    } catch (e) {
      print('Error loading user type: $e');
      setState(() {
        _isVolunteer = false;
        _isAdmin = false;
        _isVolunteerOrAdmin = false;
        _isLoading = false;
      });
    }
  }


  /// Determine if the background color is light (for badge color logic)
  bool _isLightBackground() {
    // Calculate relative luminance
    final luminance = (0.299 * _userBackgroundColor.red + 0.587 * _userBackgroundColor.green + 0.114 * _userBackgroundColor.blue) / 255;
    return luminance > 0.5;
  }

  /// Load user data including check-ins and current here location
  Future<void> _loadUserData() async {
    try {
      // Load user check-ins, current here location, and check-in history in parallel
      final futures = await Future.wait([
        _checkInService.getUserCheckIns(),
        _checkInService.getCurrentHereLocation(),
        _checkInService.hasUserEverCheckedIn(),
      ]);
      
      final userCheckIns = futures[0] as Map<String, int>;
      final currentHereLocation = futures[1] as String?;
      final hasUserEverCheckedIn = futures[2] as bool;
      
      // Load filtered sites count with proper filtering logic
      final count = await _siteService.getFilteredSitesCountWithUserData(
        userCheckIns: userCheckIns,
        currentHereLocation: currentHereLocation,
      );
      
      if (mounted) {
        setState(() {
          _userCheckIns = userCheckIns;
          _currentHereLocation = currentHereLocation;
          _filteredSitesCount = count;
          _hasUserEverCheckedIn = hasUserEverCheckedIn;
        });
      }
    } catch (e) {
      print('Error loading user data: $e');
    }
  }

  /// Get the count of filtered sites (same logic as in site list screen)
  int _getFilteredSitesCount() {
    return _filteredSitesCount;
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Container(
        color: _userBackgroundColor,
        height: 80,
        child: const Center(
          child: CircularProgressIndicator(),
        ),
      );
    }

    return Container(
      color: _userBackgroundColor,
      child: Container(
        height: 80,
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: _userTextColor, width: 2),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: _buildNavigationItems(),
        ),
      ),
    );
  }

  List<Widget> _buildNavigationItems() {
    final List<Widget> navItems = [
      _buildNavItemWithNumber(
        context,
        'DOORS', 
        isActive: widget.activeTab == 'sites',
        onTap: () => _navigateToSites(context),
        number: _getFilteredSitesCount(),
      ),
    ];

    // Only show OPENED tab if user has ever checked in or hit "I'M HERE"
    if (_hasUserEverCheckedIn) {
      if (_isVolunteerOrAdmin) {
        // If user is volunteer or admin, show OPENED with number format
        navItems.add(
          _buildNavItemWithNumber(
            context,
            'OPENED', 
            isActive: widget.activeTab == 'volunteer',
            onTap: () => _navigateToVolunteerCheckIn(context),
            number: '${_badgeManager.starRatingBadgeCount}|${_badgeManager.checkInBadgeCount}',
          ),
        );
      } else {
        // If user is explorer, show OPENED with number format
        navItems.add(
          _buildNavItemWithNumber(
            context,
            'OPENED', 
            isActive: widget.activeTab == 'explorer',
            onTap: () => _navigateToExplorerCheckIn(context),
            number: '${_badgeManager.starRatingBadgeCount}|${_badgeManager.checkInBadgeCount}',
          ),
        );
      }
    }

    // Add group chat for ALL users
    navItems.add(
      _buildNavItemWithNumber(
        context,
        'BALT', 
        isActive: widget.activeTab == 'chat',
        onTap: () => _navigateToGroupChat(context),
        number: '${_badgeManager.userChatMessageCount}|${_badgeManager.chatMessageBadgeCount}',
      ),
    );

    // Add LOGS tab for admin users only
    if (_isAdmin) {
      navItems.add(
        _buildNavItem(
          context,
          Icons.admin_panel_settings, 
          'LOGS', 
          isActive: widget.activeTab == 'logs',
          onTap: () => _navigateToLogs(context),
        ),
      );
    }

    return navItems;
  }

  void _navigateToSites(BuildContext context) async {
    // Check if user was deleted by admin before navigation
    final isValidUser = await AuthWrapper.checkForDeletedAccount(context);
    if (!isValidUser) {
      print('User account was deleted by admin, signed out automatically');
      return; // Stop navigation immediately
    }
    
    if (widget.activeTab != 'sites') {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (context) => const SiteListScreen()),
        (route) => false,
      );
    }
  }


  void _navigateToVolunteerCheckIn(BuildContext context) async {
    // Check if user was deleted by admin before navigation
    final isValidUser = await AuthWrapper.checkForDeletedAccount(context);
    if (!isValidUser) {
      print('User account was deleted by admin, signed out automatically');
      return; // Stop navigation immediately
    }
    
    if (widget.activeTab != 'volunteer') {
      try {
        // Check if user is currently "here" at a site
        final currentHereLocation = await _checkInService.getCurrentHereLocation();
        final lastVolunteerSiteId = await _checkInService.getLastVolunteerCheckInSiteId();
        
        // Allow access if user is currently at a site OR has volunteered before
        if (currentHereLocation != null) {
          // User is currently at a site - normal flow
          final site = await _getSiteById(currentHereLocation);
          if (site != null) {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (context) => VolunteerCheckInScreen(site: site),
              ),
            );
            return;
          }
        } else {
          // User is not currently at a site - allow access to any site they've been to
          String? siteIdToUse = lastVolunteerSiteId;
          
          // If no volunteer site, get any check-in site
          if (siteIdToUse == null) {
            final lastCheckedInSiteId = await _checkInService.getLastCheckedInSiteId();
            siteIdToUse = lastCheckedInSiteId;
          }
          
          // If still no site, use any site from user check-ins
          if (siteIdToUse == null && _userCheckIns.isNotEmpty) {
            siteIdToUse = _userCheckIns.keys.first;
          }
          
          // If we have a site, navigate to it
          if (siteIdToUse != null) {
            final site = await _getSiteById(siteIdToUse);
            
            if (site != null) {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (context) => VolunteerCheckInScreen(site: site),
                ),
              );
              return;
            }
          }
          
          // Fallback: if no specific site found, use the first available site
          // This ensures volunteers can always access the OPENED tab
          final allSites = await _siteService.getSites();
          if (allSites.isNotEmpty) {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (context) => VolunteerCheckInScreen(site: allSites.first),
              ),
            );
            return;
          }
        }
      } catch (e) {
        print('Error navigating to volunteer check-in: $e');
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('ERROR ACCESSING VOLUNTEER CHECK-IN'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  void _navigateToExplorerCheckIn(BuildContext context) async {
    // Check if user was deleted by admin before navigation
    final isValidUser = await AuthWrapper.checkForDeletedAccount(context);
    if (!isValidUser) {
      print('User account was deleted by admin, signed out automatically');
      return; // Stop navigation immediately
    }
    
    if (widget.activeTab != 'explorer') {
      try {
        // Check if user is currently "here" at a site
        final currentHereLocation = await _checkInService.getCurrentHereLocation();
        
        // Allow access if user is currently at a site
        if (currentHereLocation != null) {
          print('BottomNav: User is currently at site: $currentHereLocation');
          // User is currently at a site - normal flow
          final site = await _getSiteById(currentHereLocation);
          final assignedColor = await _checkInService.getAssignedColor(currentHereLocation);
          
          print('BottomNav: Site found: ${site != null}, Assigned color: $assignedColor');
          
          if (site != null) {
            // Use assigned color if available, otherwise use default color for history view
            final colorToUse = assignedColor ?? '#000000';
            print('BottomNav: Navigating to ExplorerCheckInScreen for site: ${site.siteName} with color: $colorToUse');
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (context) => ExplorerCheckInScreen(
                  site: site,
                  assignedColor: colorToUse,
                ),
              ),
            );
            return;
          } else {
            print('BottomNav: Navigation failed - site not found');
          }
        } else {
          // User is not currently at a site - allow access to any site they've been to
          final lastCheckedInSiteId = await _checkInService.getLastCheckedInSiteId();
          
          if (lastCheckedInSiteId != null) {
            final site = await _getSiteById(lastCheckedInSiteId);
            
            if (site != null) {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (context) => ExplorerCheckInScreen(
                    site: site,
                    assignedColor: '#000000', // Default color for history view
                  ),
                ),
              );
              return;
            }
          }
          
          // If we can't find a specific site, but user has check-ins, use any site from _userCheckIns
          if (_userCheckIns.isNotEmpty) {
            final anySiteId = _userCheckIns.keys.first;
            final site = await _getSiteById(anySiteId);
            
            if (site != null) {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (context) => ExplorerCheckInScreen(
                    site: site,
                    assignedColor: '#000000', // Default color for history view
                  ),
                ),
              );
              return;
            }
          }
          
          // Fallback: if no specific site found, use the first available site
          // This ensures explorers can always access the OPENED tab
          final allSites = await _siteService.getSites();
          if (allSites.isNotEmpty) {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (context) => ExplorerCheckInScreen(
                  site: allSites.first,
                  assignedColor: '#000000', // Default color for history view
                ),
              ),
            );
            return;
          }
        }
      } catch (e) {
        print('Error navigating to explorer check-in: $e');
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('ERROR ACCESSING EXPLORER CHECK-IN'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  void _navigateToGroupChat(BuildContext context) async {
    // Check if user was deleted by admin before navigation
    final isValidUser = await AuthWrapper.checkForDeletedAccount(context);
    if (!isValidUser) {
      print('User account was deleted by admin, signed out automatically');
      return; // Stop navigation immediately
    }
    
    if (widget.activeTab != 'chat') {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) => const GroupChatScreen(),
        ),
      );
    }
  }

  void _navigateToLogs(BuildContext context) async {
    // Check if user was deleted by admin before navigation
    final isValidUser = await AuthWrapper.checkForDeletedAccount(context);
    if (!isValidUser) {
      print('User account was deleted by admin, signed out automatically');
      return; // Stop navigation immediately
    }
    
    if (widget.activeTab != 'logs') {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (context) => const LogsScreen()),
        (route) => false,
      );
    }
  }

  Future<Site?> _getSiteById(String siteId) async {
    try {
      // This is a simplified approach - in a real app you might want to cache sites
      // or pass them through the navigation context
      final siteService = SiteService();
      final sites = await siteService.getSites();
      return sites.firstWhere((site) => site.id == siteId);
    } catch (e) {
      print('Error getting site by ID: $e');
      return null;
    }
  }

  Widget _buildNavItem(
    BuildContext context,
    IconData icon, 
    String label, 
    {bool isActive = false, required VoidCallback onTap}
  ) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 80,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                border: Border.all(color: _userTextColor, width: 2),
                color: isActive ? _userTextColor : Colors.transparent,
              ),
              child: Icon(
                icon,
                color: isActive ? _userBackgroundColor : _userTextColor,
                size: 24,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isActive ? _userTextColor : _userTextColor.withOpacity(0.5),
                letterSpacing: 1.2,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNavItemWithBadges(
    BuildContext context,
    IconData icon, 
    String label, 
    {bool isActive = false, required VoidCallback onTap, int? checkInCount, int? starRatingCount}
  ) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 80,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Stack the icon with badges
            StarBadgeWidget(
              count: starRatingCount,
              badgeColor: _isLightBackground() ? Colors.white : Colors.black,
              textColor: _isLightBackground() ? Colors.black : Colors.white,
              child: NumberBadgeWidget(
                count: checkInCount,
                badgeColor: _isLightBackground() ? Colors.white : Colors.black,
                textColor: _isLightBackground() ? Colors.black : Colors.white,
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    border: Border.all(color: _userTextColor, width: 2),
                    color: isActive ? _userTextColor : Colors.transparent,
                  ),
                  child: Icon(
                    icon,
                    color: isActive ? _userBackgroundColor : _userTextColor,
                    size: 24,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isActive ? _userTextColor : _userTextColor.withOpacity(0.5),
                letterSpacing: 1.2,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNavItemWithNumber(
    BuildContext context,
    String label, 
    {bool isActive = false, required VoidCallback onTap, required dynamic number}
  ) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 80,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _buildNumberDisplay(label, number, isActive),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isActive ? _userTextColor : _userTextColor.withOpacity(0.5),
                letterSpacing: 1.2,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNumberDisplay(String label, dynamic number, bool isActive) {
    // Use high contrast colors for brutalist aesthetic
    final textColor = isActive ? _userTextColor : _userTextColor.withOpacity(0.7);
    final numberStyle = TextStyle(
      fontSize: 24,
      fontWeight: FontWeight.w900,
      color: textColor,
      letterSpacing: -1.0,
      height: 1.0,
    );

    switch (label) {
      case 'DOORS':
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('🏢', style: TextStyle(fontSize: 20, color: textColor)),
            const SizedBox(width: 4),
            Text(number.toString(), style: numberStyle),
          ],
        );
      
      case 'OPENED':
        // Debug logging for timer icon
        if (_isVolunteerOrAdmin) {
          print('BottomNav: isVolunteerOrAdmin: $_isVolunteerOrAdmin, hasWaitingExplorers: ${_badgeManager.hasWaitingExplorers}');
        }
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('★', style: TextStyle(fontSize: 20, color: textColor)),
            const SizedBox(width: 4),
            Text(number.toString(), style: numberStyle),
            // Add timer icon for volunteers when there are waiting explorers
            if (_isVolunteerOrAdmin && _badgeManager.hasWaitingExplorers) ...[
              const SizedBox(width: 4),
              Icon(
                Icons.timer,
                size: 20,
                color: textColor,
              ),
            ],
          ],
        );
      
      case 'BALT':
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('💬', style: TextStyle(fontSize: 20, color: textColor)),
            const SizedBox(width: 4),
            Text(number.toString(), style: numberStyle),
          ],
        );
      
      default:
        return Text(number.toString(), style: numberStyle);
    }
  }
}
