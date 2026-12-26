import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../services/user_color_service.dart';

class AnonymousExplorerModal extends StatefulWidget {
  final String siteId;
  final String siteName;
  final Function() onCheckInComplete;
  final int initialPartySize;

  const AnonymousExplorerModal({
    super.key,
    required this.siteId,
    required this.siteName,
    required this.onCheckInComplete,
    this.initialPartySize = 1,
  });

  @override
  State<AnonymousExplorerModal> createState() => _AnonymousExplorerModalState();
}

class _AnonymousExplorerModalState extends State<AnonymousExplorerModal> {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final UserColorService _userColorService = UserColorService();
  
  String _anonNumber = '';
  List<Map<String, dynamic>> _searchResults = [];
  bool _isLoading = false;
  bool _showResults = false;
  bool _isAlreadyCheckedIn = false;
  String? _lastSiteName; // Store the last site name for verification
  bool _siteVerified = false; // Track if user confirmed their last site
  int _partySize = 1; // Default party size
  bool _partySizeDisabled = false; // Track if party size should be disabled
  int? _existingPartySize; // Store existing party size from database
  
  // User color variables
  Color _userBackgroundColor = const Color(0xFFFFD700); // Default yellow
  Color _userTextColor = Colors.black;

  @override
  void initState() {
    super.initState();
    _partySize = widget.initialPartySize;
    _loadUserColors();
  }

  Future<void> _loadUserColors() async {
    final userColors = await _userColorService.getUserColors();
    setState(() {
      _userBackgroundColor = userColors['background']!;
      _userTextColor = userColors['text']!;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: _userBackgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
      ),
      child: Container(
        width: MediaQuery.of(context).size.width * 0.9,
        height: MediaQuery.of(context).size.height * 0.9,
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Instructions OR anonymous number display
            _anonNumber.isEmpty
                ? Text(
                    '"MAY I PLEASE HAVE THE 6-DIGIT NUMBER YOU\'LL USE FOR CHECKING IN TO DOORS OPEN SITES TODAY?"',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: _userTextColor,
                      letterSpacing: 0.3,
                    ),
                    textAlign: TextAlign.center,
                  )
                : Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.black, width: 2),
                      color: Colors.grey[100],
                    ),
                    child: Text(
                      _formatAnonDisplay(_anonNumber),
                      style: const TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w900,
                        color: Colors.black,
                        fontFamily: 'Archivo Black',
                        letterSpacing: 4,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),

            // Search results for matching anonymous numbers
            if (_showResults && _searchResults.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'MATCHING ANONYMOUS NUMBERS:',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: _userTextColor,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                height: 120,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.black, width: 1),
                  color: Colors.grey[50],
                ),
                child: ListView.builder(
                  itemCount: _searchResults.length,
                  itemBuilder: (context, index) {
                    final result = _searchResults[index];
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: () => _selectAnonNumber(result['anonID']),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.grey,
                            foregroundColor: Colors.black,
                            side: const BorderSide(color: Colors.black, width: 2),
                            shape: const RoundedRectangleBorder(
                              borderRadius: BorderRadius.zero,
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                          ),
                          child: Text(
                            _formatAnonDisplay(result['anonID']),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],

            const SizedBox(height: 24),

            // Numeric keypad with DELETE button
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    // Main keypad grid with delete button
                    GridView.count(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisCount: 3,
                      childAspectRatio: 1.2,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      children: [
                        for (int i = 1; i <= 9; i++)
                          _buildNumberButton(i.toString()),
                        const SizedBox(), // Empty space
                        _buildNumberButton('0'),
                        _buildDeleteButton(), // Delete button to the right of 0
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            
            // Site verification section (when last site found)
            if (_lastSiteName != null && !_siteVerified) ...[
              Text(
                '"WHAT SITE ARE YOU COMING FROM?"',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: _userTextColor,
                  letterSpacing: 0.3,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              GestureDetector(
                onTap: () => _verifySite(),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: Colors.black, width: 2),
                    borderRadius: BorderRadius.zero,
                  ),
                  child: Text(
                    _lastSiteName!.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: Colors.black,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ] else if (_lastSiteName == null) ...[
              // NO PHONE? button (disabled) - only show if no last site
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: null, // Disabled
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.grey[300],
                    foregroundColor: Colors.grey[600],
                    side: BorderSide(color: Colors.grey[400]!, width: 2),
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.zero,
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: const Text(
                    'WITHHOLDS PHONE NUMBER?',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            
            // Footer with party size and action buttons
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: Colors.black, width: 2),
              ),
              child: Column(
                children: [
                  // Party size selector
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'PARTY SIZE',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Colors.black,
                            ),
                          ),
                          if (_partySizeDisabled) ...[
                            const SizedBox(height: 4),
                            Center(
                              child: GestureDetector(
                                onTap: () {
                                  setState(() {
                                    _partySizeDisabled = false;
                                  });
                                },
                                child: Icon(
                                  Icons.edit,
                                  size: 20,
                                  color: Colors.grey[600],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      Row(
                        children: [
                          // Decrease button
                          SizedBox(
                            width: 40,
                            height: 40,
                            child: ElevatedButton(
                              onPressed: (!_partySizeDisabled && _partySize > 1) ? () => setState(() => _partySize--) : null,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _partySizeDisabled ? Colors.grey[300] : Colors.grey,
                                foregroundColor: Colors.black,
                                side: const BorderSide(color: Colors.black, width: 2),
                                shape: const RoundedRectangleBorder(
                                  borderRadius: BorderRadius.zero,
                                ),
                                padding: EdgeInsets.zero,
                              ),
                              child: const Text(
                                '−',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          // Party size display
                          Container(
                            width: 50,
                            height: 40,
                            decoration: BoxDecoration(
                              color: _partySizeDisabled ? Colors.grey[200] : Colors.grey[100],
                              border: Border.all(color: Colors.black, width: 2),
                            ),
                            child: Center(
                              child: Text(
                                _partySize.toString(),
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.black,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          // Increase button
                          SizedBox(
                            width: 40,
                            height: 40,
                            child: ElevatedButton(
                              onPressed: (!_partySizeDisabled && _partySize < 10) ? () => setState(() => _partySize++) : null,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _partySizeDisabled ? Colors.grey[300] : Colors.grey,
                                foregroundColor: Colors.black,
                                side: const BorderSide(color: Colors.black, width: 2),
                                shape: const RoundedRectangleBorder(
                                  borderRadius: BorderRadius.zero,
                                ),
                                padding: EdgeInsets.zero,
                              ),
                              child: const Text(
                                '+',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  
                  // Action buttons (EXIT and CHECK IN)
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () {
                            // Close both modals (anonymous modal and phone modal)
                            Navigator.of(context).pop(); // Close anonymous modal
                            Navigator.of(context).pop(); // Close phone modal
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.grey,
                            foregroundColor: Colors.black,
                            side: const BorderSide(color: Colors.black, width: 2),
                            shape: const RoundedRectangleBorder(
                              borderRadius: BorderRadius.zero,
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 16),
                          ),
                          child: const Text(
                            'EXIT',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton(
                          onPressed: (_anonNumber.length == 6 && !_isAlreadyCheckedIn && (_lastSiteName == null || _siteVerified)) ? _registerOrCheckIn : null,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _isAlreadyCheckedIn 
                                ? Colors.grey[300]
                                : (_anonNumber.length == 6 && (_lastSiteName == null || _siteVerified) ? Colors.grey : Colors.grey[300]),
                            foregroundColor: Colors.black,
                            side: const BorderSide(color: Colors.black, width: 2),
                            shape: const RoundedRectangleBorder(
                              borderRadius: BorderRadius.zero,
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 16),
                          ),
                          child: _isLoading
                              ? const SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    valueColor: AlwaysStoppedAnimation<Color>(Colors.black),
                                  ),
                                )
                              : Text(
                                  _isAlreadyCheckedIn ? 'DUPLICATE' : 'CHECK IN',
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNumberButton(String number) {
    return ElevatedButton(
      onPressed: () => _addDigit(number),
      style: ElevatedButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        side: const BorderSide(color: Colors.black, width: 2),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.zero,
        ),
      ),
      child: Text(
        number,
        style: const TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w900,
          fontFamily: 'Archivo Black',
        ),
      ),
    );
  }

  Widget _buildDeleteButton() {
    return ElevatedButton(
      onPressed: _anonNumber.isNotEmpty ? _clearLastDigit : null,
      style: ElevatedButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        side: const BorderSide(color: Colors.black, width: 2),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.zero,
        ),
      ),
      child: const Icon(
        Icons.backspace_outlined,
        size: 24,
      ),
    );
  }

  void _addDigit(String digit) {
    if (_anonNumber.length < 6 && RegExp(r'^[0-9]$').hasMatch(digit)) {
      setState(() {
        _anonNumber += digit;
        _showResults = false;
        _searchResults.clear();
        _isAlreadyCheckedIn = false;
        _lastSiteName = null;
        _siteVerified = false;
        
        // Reset party size state when starting to enter a new number
        if (_anonNumber.length < 6) {
          _partySizeDisabled = false;
          _existingPartySize = null;
          _partySize = widget.initialPartySize;
        }
      });

      // Search for matching numbers after 4 digits
      if (_anonNumber.length == 4) {
        _searchForExistingUsers();
      }
      
      // Check if already checked in when we have 6 digits
      if (_anonNumber.length == 6) {
        _checkIfAlreadyCheckedIn();
        _checkLastSite();
        _checkExistingPartySize();
      }
    }
  }

  void _clearLastDigit() {
    if (_anonNumber.isNotEmpty) {
      setState(() {
        _anonNumber = _anonNumber.substring(0, _anonNumber.length - 1);
        _showResults = false;
        _searchResults.clear();
        _isAlreadyCheckedIn = false;
        _lastSiteName = null;
        _siteVerified = false;
        
        // Reset party size state if we go below 6 digits
        if (_anonNumber.length < 6) {
          _partySizeDisabled = false;
          _existingPartySize = null;
          _partySize = widget.initialPartySize;
        }
      });
      
      // Re-check if already checked in when we have 6 digits
      if (_anonNumber.length == 6) {
        _checkIfAlreadyCheckedIn();
        _checkLastSite();
        _checkExistingPartySize();
      }
    }
  }

  String _formatAnonDisplay(String anon) {
    return anon; // No formatting, return as-is
  }

  void _verifySite() {
    setState(() {
      _siteVerified = true;
    });
  }

  Future<void> _checkLastSite() async {
    if (_anonNumber.length != 6) return;

    try {
      // Find the most recent check-in for this anonID at a different site
      final querySnapshot = await _firestore
          .collection('checkIns')
          .where('anonID', isEqualTo: _anonNumber)
          .where('noAppUser', isEqualTo: true)
          .where('eventYear', isEqualTo: DateTime.now().year)
          .orderBy('timestamp', descending: true)
          .limit(10) // Get recent check-ins to find non-current site
          .get();

      String? lastSiteName;
      for (var doc in querySnapshot.docs) {
        final data = doc.data();
        final siteId = data['siteId'] as String;
        
        // Skip if it's the current site (that would be a duplicate)
        if (siteId != widget.siteId) {
          lastSiteName = data['siteName'] as String?;
          break; // Found the most recent non-current site
        }
      }

      setState(() {
        _lastSiteName = lastSiteName;
        _siteVerified = lastSiteName == null; // Auto-verify if no last site found
      });
    } catch (e) {
      print('Error checking last site: $e');
      setState(() {
        _lastSiteName = null;
        _siteVerified = true; // Allow check-in on error
      });
    }
  }

  Future<void> _checkExistingPartySize() async {
    if (_anonNumber.length != 6) return;

    try {
      // Check if this anonymous number has any existing check-ins to get party size
      final querySnapshot = await _firestore
          .collection('checkIns')
          .where('anonID', isEqualTo: _anonNumber)
          .where('noAppUser', isEqualTo: true)
          .where('eventYear', isEqualTo: DateTime.now().year)
          .orderBy('timestamp', descending: true)
          .limit(1)
          .get();

      if (querySnapshot.docs.isNotEmpty) {
        final data = querySnapshot.docs.first.data();
        final existingPartySize = data['partySize'] as int?;
        
        if (existingPartySize != null) {
          setState(() {
            _existingPartySize = existingPartySize;
            _partySize = existingPartySize;
            _partySizeDisabled = true;
          });
        }
      } else {
        setState(() {
          _existingPartySize = null;
          _partySizeDisabled = false;
        });
      }
    } catch (e) {
      print('Error checking existing party size: $e');
      setState(() {
        _existingPartySize = null;
        _partySizeDisabled = false;
      });
    }
  }

  Future<void> _checkIfAlreadyCheckedIn() async {
    if (_anonNumber.length != 6) return;

    try {
      // Check if this anonymous number has already been checked in at this site
      final querySnapshot = await _firestore
          .collection('checkIns')
          .where('anonID', isEqualTo: _anonNumber)
          .where('siteId', isEqualTo: widget.siteId)
          .where('noAppUser', isEqualTo: true)
          .where('eventYear', isEqualTo: DateTime.now().year)
          .limit(1)
          .get();

      setState(() {
        _isAlreadyCheckedIn = querySnapshot.docs.isNotEmpty;
      });
    } catch (e) {
      print('Error checking if already checked in: $e');
      setState(() {
        _isAlreadyCheckedIn = false;
      });
    }
  }

  Future<void> _searchForExistingUsers() async {
    if (_anonNumber.length < 4) return;

    setState(() {
      _isLoading = true;
    });

    try {
      // Search for users with matching anonymous number prefix and noAppUser=true
      final querySnapshot = await _firestore
          .collection('users')
          .where('noAppUser', isEqualTo: true)
          .where('anonID', isGreaterThanOrEqualTo: _anonNumber)
          .where('anonID', isLessThan: _anonNumber + 'z') // Prefix search
          .limit(10)
          .get();

      final results = <Map<String, dynamic>>[];
      for (var doc in querySnapshot.docs) {
        final data = doc.data();
        final anonID = data['anonID'] as String?;
        if (anonID != null && anonID.startsWith(_anonNumber)) {
          results.add({
            'id': doc.id,
            'anonID': anonID,
            'greetingName': data['greetingName'],
          });
        }
      }

      setState(() {
        _searchResults = results;
        _showResults = results.isNotEmpty;
        _isLoading = false;
      });
    } catch (e) {
      print('Error searching for existing users: $e');
      setState(() {
        _isLoading = false;
      });
    }
  }

  void _selectAnonNumber(String anonID) {
    setState(() {
      _anonNumber = anonID;
      _showResults = false;
      _searchResults.clear();
      _isAlreadyCheckedIn = false;
      _lastSiteName = null;
      _siteVerified = false;
    });
    
      // Check if already checked in and get last site
      if (_anonNumber.length == 6) {
        _checkIfAlreadyCheckedIn();
        _checkLastSite();
        _checkExistingPartySize();
      }
  }

  Future<void> _registerOrCheckIn() async {
    if (_anonNumber.length != 6) return;

    setState(() {
      _isLoading = true;
    });

    try {
      // Check if user already exists
      final existingUserQuery = await _firestore
          .collection('users')
          .where('anonID', isEqualTo: _anonNumber)
          .where('noAppUser', isEqualTo: true)
          .limit(1)
          .get();

      String userId;
      String greetingName = 'Anonymous Explorer';

      if (existingUserQuery.docs.isNotEmpty) {
        // User exists, use existing ID
        final existingUser = existingUserQuery.docs.first;
        userId = existingUser.id;
        final userData = existingUser.data();
        greetingName = userData['greetingName'] ?? greetingName;
      } else {
        // Create new user
        final newUserRef = await _firestore.collection('users').add({
          'anonID': _anonNumber,
          'noAppUser': true,
          'greetingName': 'Anonymous Explorer',
          'createdAt': FieldValue.serverTimestamp(),
          'eventYear': DateTime.now().year,
        });
        userId = newUserRef.id;
      }

      // Create check-in
      await _createCheckIn(userId, _anonNumber, greetingName);

      if (mounted) {
        // Close both modals (anonymous modal and phone modal)
        Navigator.of(context).pop(); // Close anonymous modal
        Navigator.of(context).pop(); // Close phone modal
        widget.onCheckInComplete();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('CHECKED IN ANONYMOUS EXPLORER: $_anonNumber'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      print('Error registering/checking in anonymous user: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('ERROR REGISTERING ANONYMOUS EXPLORER'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _createCheckIn(String userId, String anonID, String greetingName) async {
    final volunteer = _auth.currentUser;
    if (volunteer == null) throw Exception('No volunteer user found');

    // Get next sequence number for this user
    final existingCheckIns = await _firestore
        .collection('checkIns')
        .where('explorerId', isEqualTo: userId)
        .orderBy('sequence', descending: true)
        .limit(1)
        .get();

    int nextSequence = 1;
    if (existingCheckIns.docs.isNotEmpty) {
      final lastCheckIn = existingCheckIns.docs.first.data();
      nextSequence = (lastCheckIn['sequence'] as int) + 1;
    }

    // Create check-in record
    await _firestore.collection('checkIns').add({
      'explorerId': userId,
      'siteId': widget.siteId,
      'siteName': widget.siteName,
      'sequence': nextSequence,
      'timestamp': FieldValue.serverTimestamp(),
      'volunteerId': volunteer.uid,
      'isAppUser': false,
      'noAppUser': true,
      'anonID': anonID, // Use anonID instead of phoneNumber
      'greetingName': greetingName,
      'partySize': _partySize, // Use current party size
      'eventYear': DateTime.now().year,
    });
  }
}
