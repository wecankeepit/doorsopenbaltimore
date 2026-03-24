import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../services/user_color_service.dart';
import '../services/sms_service.dart';
import 'anonymous_explorer_modal.dart';

class NonAppExplorerModal extends StatefulWidget {
  final String siteId;
  final String siteName;
  final Function() onCheckInComplete;

  const NonAppExplorerModal({
    super.key,
    required this.siteId,
    required this.siteName,
    required this.onCheckInComplete,
  });

  @override
  State<NonAppExplorerModal> createState() => _NonAppExplorerModalState();
}

class _NonAppExplorerModalState extends State<NonAppExplorerModal> {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final UserColorService _userColorService = UserColorService();
  final SmsService _smsService = SmsService();
  
  String _phoneNumber = '';
  List<Map<String, dynamic>> _searchResults = [];
  bool _isLoading = false;
  bool _showResults = false;
  bool _isAlreadyCheckedIn = false;
  int _partySize = 1; // Default party size
  bool _partySizeDisabled = false; // Track if party size should be disabled
  int? _existingPartySize; // Store existing party size from database
  
  // User color variables
  Color _userBackgroundColor = const Color(0xFFFFD700); // Default yellow
  Color _userTextColor = Colors.black;

  // Common Baltimore area codes
  final List<String> _commonAreaCodes = ['410', '443', '667'];

  @override
  void initState() {
    super.initState();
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
        height: MediaQuery.of(context).size.height * 0.85,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Instructions OR phone number display (no close button)
            _phoneNumber.isEmpty
                ? Text(
                    '"MAY I PLEASE HAVE THE PHONE NUMBER YOU\'LL USE FOR CHECKING IN TO DOORS OPEN SITES TODAY?"',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: _userTextColor,
                      letterSpacing: 0.3,
                    ),
                    textAlign: TextAlign.center,
                  )
                : Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.black, width: 2),
                      color: Colors.grey[100],
                    ),
                      child: Text(
                        _formatPhoneDisplay(_phoneNumber),
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                          color: Colors.black,
                          fontFamily: 'Archivo Black',
                          letterSpacing: 1.5,
                        ),
                      textAlign: TextAlign.center,
                    ),
                  ),

            // Search results (moved to top)
            if (_showResults && _searchResults.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'MATCHING PHONE NUMBERS:',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: _userTextColor,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                height: 80,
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
                          onPressed: () => _selectPhoneNumber(result['phoneNumber']),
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
                            _formatPhoneDisplay(result['phoneNumber']),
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

            const SizedBox(height: 16),

            // Numeric keypad with integrated area codes and DELETE button
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    // Main keypad grid
                    GridView.count(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisCount: 3,
                      childAspectRatio: 1.4,
                      crossAxisSpacing: 6,
                      mainAxisSpacing: 6,
                      children: [
                        for (int i = 1; i <= 9; i++)
                          _buildNumberButton(i.toString()),
                        _buildAreaCodeButton('410'),
                        _buildNumberButton('0'),
                        _buildAreaCodeButton('443'),
                      ],
                    ),
                    const SizedBox(height: 6),
                    // DELETE button beneath 443 - as white keypad button
                    Row(
                      children: [
                        const Expanded(child: SizedBox()), // Empty space
                        const Expanded(child: SizedBox()), // Empty space
                        Expanded(
                          child: _buildDeleteButton(),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            
            // WITHHOLDS PHONE NUMBER? button
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _phoneNumber.length == 10 ? null : () => _showAnonymousModal(),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _phoneNumber.length == 10 ? Colors.grey[300] : Colors.grey,
                  foregroundColor: _phoneNumber.length == 10 ? Colors.grey[600] : Colors.black,
                  side: BorderSide(color: _phoneNumber.length == 10 ? Colors.grey[400]! : Colors.black, width: 2),
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.zero,
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                child: const Text(
                  'WITHHOLDS PHONE NUMBER?',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            
            // Expanded footer with party size selector and action buttons
            Container(
              padding: const EdgeInsets.all(12),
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
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'PARTY SIZE',
                              style: TextStyle(
                                fontSize: 14,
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
                      ),
                      const SizedBox(width: 8),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Decrease button
                          SizedBox(
                            width: 36,
                            height: 36,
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
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          // Party size display
                          Container(
                            width: 45,
                            height: 36,
                            decoration: BoxDecoration(
                              color: _partySizeDisabled ? Colors.grey[200] : Colors.grey[100],
                              border: Border.all(color: Colors.black, width: 2),
                            ),
                            child: Center(
                              child: Text(
                                _partySize.toString(),
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.black,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          // Increase button
                          SizedBox(
                            width: 36,
                            height: 36,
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
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  
                  // Action buttons (EXIT and CHECK IN)
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () => Navigator.of(context).pop(),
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
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton(
                          onPressed: (_phoneNumber.length == 10 && !_isAlreadyCheckedIn) ? _registerOrCheckIn : null,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _isAlreadyCheckedIn 
                                ? Colors.grey[300]
                                : (_phoneNumber.length == 10 ? Colors.grey : Colors.grey[300]),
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
                                    fontSize: 14,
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
          fontSize: 20,
          fontWeight: FontWeight.w900,
          fontFamily: 'Archivo Black',
        ),
      ),
    );
  }

  Widget _buildAreaCodeButton(String areaCode) {
    return ElevatedButton(
      onPressed: () => _setAreaCode(areaCode),
      style: ElevatedButton.styleFrom(
        backgroundColor: Colors.grey[200],
        foregroundColor: Colors.black,
        side: const BorderSide(color: Colors.black, width: 2),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.zero,
        ),
      ),
      child: Text(
        areaCode,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _buildDeleteButton() {
    return ElevatedButton(
      onPressed: _phoneNumber.isNotEmpty ? _clearLastDigit : null,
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
        size: 20,
      ),
    );
  }

  void _setAreaCode(String areaCode) {
    setState(() {
      _phoneNumber = areaCode;
      _showResults = false;
      _searchResults.clear();
      _isAlreadyCheckedIn = false;
    });
  }

  void _addDigit(String digit) {
    if (_phoneNumber.length < 10 && RegExp(r'^[0-9]$').hasMatch(digit)) {
      setState(() {
        _phoneNumber += digit;
        _showResults = false;
        _searchResults.clear();
        _isAlreadyCheckedIn = false;
        
        // Reset party size state when starting to enter a new number
        if (_phoneNumber.length < 10) {
          _partySizeDisabled = false;
          _existingPartySize = null;
          _partySize = 1; // Reset to default
        }
      });

      // Search for matching numbers after 7 digits
      if (_phoneNumber.length == 7) {
        _searchForExistingUsers();
      }
      
      // Check if already checked in when we have 10 digits
      if (_phoneNumber.length == 10) {
        _checkIfAlreadyCheckedIn();
        _checkExistingPartySize();
      }
    }
  }

  void _clearLastDigit() {
    if (_phoneNumber.isNotEmpty) {
      setState(() {
        _phoneNumber = _phoneNumber.substring(0, _phoneNumber.length - 1);
        _showResults = false;
        _searchResults.clear();
        _isAlreadyCheckedIn = false;
        
        // Reset party size state if we go below 10 digits
        if (_phoneNumber.length < 10) {
          _partySizeDisabled = false;
          _existingPartySize = null;
          _partySize = 1; // Reset to default
        }
      });
      
      // Re-check if already checked in when we have 10 digits
      if (_phoneNumber.length == 10) {
        _checkIfAlreadyCheckedIn();
        _checkExistingPartySize();
      }
    }
  }

  String _formatPhoneDisplay(String phone) {
    if (phone.length <= 3) {
      return phone;
    } else if (phone.length <= 6) {
      return '${phone.substring(0, 3)}-${phone.substring(3)}';
    } else {
      return '${phone.substring(0, 3)}-${phone.substring(3, 6)}-${phone.substring(6)}';
    }
  }

  Future<void> _checkIfAlreadyCheckedIn() async {
    if (_phoneNumber.length != 10) return;

    try {
      // Generate all possible phone number formats to check for duplicates
      final phoneFormats = <String>[];
      phoneFormats.add(_phoneNumber); // 10-digit format (e.g., "7539512580") - no-app users
      phoneFormats.add('+1$_phoneNumber'); // +1 prefix format (e.g., "+17539512580") - SMS-authenticated users
      phoneFormats.add('1$_phoneNumber'); // 11-digit format (e.g., "17539512580") - converted users

      bool alreadyCheckedIn = false;
      final currentYear = DateTime.now().year;

      // Check each phone number format for existing check-ins at this site
      for (String phoneFormat in phoneFormats) {
        print('Checking for duplicate check-in with phone format: $phoneFormat at site: ${widget.siteId}');
        
        // Check for no-app users with this phone number
        final noAppQuery = await _firestore
            .collection('checkIns')
            .where('phoneNumber', isEqualTo: phoneFormat)
            .where('siteId', isEqualTo: widget.siteId)
            .where('noAppUser', isEqualTo: true)
            .where('eventYear', isEqualTo: currentYear)
            .limit(1)
            .get();

        if (noAppQuery.docs.isNotEmpty) {
          print('Found existing no-app check-in with phone: $phoneFormat');
          alreadyCheckedIn = true;
          break;
        }

        // Check for app users with this phone number (they might use no-app modal as backup)
        final appUserQuery = await _firestore
            .collection('checkIns')
            .where('phoneNumber', isEqualTo: phoneFormat)
            .where('siteId', isEqualTo: widget.siteId)
            .where('isAppUser', isEqualTo: true)
            .where('eventYear', isEqualTo: currentYear)
            .limit(1)
            .get();

        if (appUserQuery.docs.isNotEmpty) {
          print('Found existing app user check-in with phone: $phoneFormat');
          alreadyCheckedIn = true;
          break;
        }

        // Also check by explorerId for users who might have checked in through the app
        // First find users with this phone number
        final usersWithPhone = await _firestore
            .collection('users')
            .where('phoneNumber', isEqualTo: phoneFormat)
            .limit(5)
            .get();

        for (var userDoc in usersWithPhone.docs) {
          final explorerIdQuery = await _firestore
              .collection('checkIns')
              .where('explorerId', isEqualTo: userDoc.id)
              .where('siteId', isEqualTo: widget.siteId)
              .where('eventYear', isEqualTo: currentYear)
              .limit(1)
              .get();

          if (explorerIdQuery.docs.isNotEmpty) {
            print('Found existing check-in by explorerId: ${userDoc.id}');
            alreadyCheckedIn = true;
            break;
          }
        }

        if (alreadyCheckedIn) break;
      }

      setState(() {
        _isAlreadyCheckedIn = alreadyCheckedIn;
      });
    } catch (e) {
      print('Error checking if already checked in: $e');
      setState(() {
        _isAlreadyCheckedIn = false;
      });
    }
  }

  Future<void> _checkExistingPartySize() async {
    if (_phoneNumber.length != 10) return;

    try {
      // Check if this phone number has any existing check-ins to get party size
      final querySnapshot = await _firestore
          .collection('checkIns')
          .where('phoneNumber', isEqualTo: _phoneNumber)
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

  Future<void> _searchForExistingUsers() async {
    if (_phoneNumber.length < 7) return;

    setState(() {
      _isLoading = true;
    });

    try {
      // Search for users with matching phone number prefix and noAppUser=true
      final querySnapshot = await _firestore
          .collection('users')
          .where('noAppUser', isEqualTo: true)
          .where('phoneNumber', isGreaterThanOrEqualTo: _phoneNumber)
          .where('phoneNumber', isLessThan: _phoneNumber + 'z') // Prefix search
          .limit(10)
          .get();

      final results = <Map<String, dynamic>>[];
      for (var doc in querySnapshot.docs) {
        final data = doc.data();
        final phoneNumber = data['phoneNumber'] as String?;
        if (phoneNumber != null && phoneNumber.startsWith(_phoneNumber)) {
          results.add({
            'id': doc.id,
            'phoneNumber': phoneNumber,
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

  void _selectPhoneNumber(String phoneNumber) {
    setState(() {
      _phoneNumber = phoneNumber;
      _showResults = false;
      _searchResults.clear();
      _isAlreadyCheckedIn = false;
    });
    
    // Check if already checked in
    if (_phoneNumber.length == 10) {
      _checkIfAlreadyCheckedIn();
      _checkExistingPartySize();
    }
  }

  Future<void> _selectExistingUser(Map<String, dynamic> user) async {
    setState(() {
      _isLoading = true;
    });

    try {
      await _createCheckIn(user['id'], user['phoneNumber'], user['greetingName'], true);
      
      if (mounted) {
        Navigator.of(context).pop();
        widget.onCheckInComplete();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('CHECKED IN EXISTING NON-APP EXPLORER: ${user['phoneNumber']}'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      print('Error checking in existing user: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('ERROR CHECKING IN EXPLORER'),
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

  Future<void> _registerOrCheckIn() async {
    if (_phoneNumber.length != 10) return;

    setState(() {
      _isLoading = true;
    });

    try {
      // Generate phone number formats to search for existing users
      final phoneFormats = <String>[];
      phoneFormats.add(_phoneNumber); // 10-digit format (e.g., "7539512580") - no-app users
      phoneFormats.add('+1$_phoneNumber'); // +1 prefix format (e.g., "+17539512580") - SMS-authenticated users
      phoneFormats.add('1$_phoneNumber'); // 11-digit format (e.g., "17539512580") - converted users

      String? userId;
      String greetingName = 'Non-App Explorer';
      bool foundExistingUser = false;

      // Search for existing users with multiple phone number formats
      for (String phoneFormat in phoneFormats) {
        print('Searching for existing user with phone format: $phoneFormat');
        
        // First check no-app users
        final noAppUserQuery = await _firestore
            .collection('users')
            .where('phoneNumber', isEqualTo: phoneFormat)
            .where('noAppUser', isEqualTo: true)
            .limit(1)
            .get();

        if (noAppUserQuery.docs.isNotEmpty) {
          print('Found existing no-app user with phone: $phoneFormat');
          final existingUser = noAppUserQuery.docs.first;
          userId = existingUser.id;
          final userData = existingUser.data();
          greetingName = userData['greetingName'] ?? greetingName;
          foundExistingUser = true;
          
          // Update existing user with party size if not already set
          final existingPartySize = userData['partySize'] as int?;
          if (existingPartySize == null) {
            print('Updating existing no-app user with partySize: $_partySize');
            await _firestore.collection('users').doc(userId).update({
              'partySize': _partySize,
            });
          }
          break;
        }

        // Then check app-authenticated users (those without noAppUser flag or with noAppUser=false)
        final appUserQuery = await _firestore
            .collection('users')
            .where('phoneNumber', isEqualTo: phoneFormat)
            .where('noAppUser', isEqualTo: false)
            .limit(1)
            .get();

        if (appUserQuery.docs.isNotEmpty) {
          print('Found existing app-authenticated user with phone: $phoneFormat');
          final existingUser = appUserQuery.docs.first;
          userId = existingUser.id;
          final userData = existingUser.data();
          greetingName = userData['greetingName'] ?? 'App User';
          foundExistingUser = true;
          
          // Update existing user with party size if not already set
          final existingPartySize = userData['partySize'] as int?;
          if (existingPartySize == null) {
            print('Updating existing app user with partySize: $_partySize');
            await _firestore.collection('users').doc(userId).update({
              'partySize': _partySize,
            });
          }
          break;
        }

        // Also check users without the noAppUser field (legacy app users)
        final legacyUserQuery = await _firestore
            .collection('users')
            .where('phoneNumber', isEqualTo: phoneFormat)
            .limit(1)
            .get();

        if (legacyUserQuery.docs.isNotEmpty) {
          // Filter out users that already have noAppUser=true (already checked above)
          final potentialUsers = legacyUserQuery.docs.where((doc) {
            final data = doc.data();
            final noAppUser = data['noAppUser'] as bool?;
            return noAppUser != true; // Include users with noAppUser=false or null
          }).toList();

          if (potentialUsers.isNotEmpty) {
            print('Found existing legacy app user with phone: $phoneFormat');
            final existingUser = potentialUsers.first;
            userId = existingUser.id;
            final userData = existingUser.data();
            greetingName = userData['greetingName'] ?? 'App User';
            foundExistingUser = true;
            
            // Update existing user with party size if not already set
            final existingPartySize = userData['partySize'] as int?;
            if (existingPartySize == null) {
              print('Updating existing legacy user with partySize: $_partySize');
              await _firestore.collection('users').doc(userId).update({
                'partySize': _partySize,
              });
            }
            break;
          }
        }
      }

      if (!foundExistingUser) {
        // Create new no-app user only if no existing user found
        print('No existing user found. Creating new no-app user with phoneNumber: $_phoneNumber and partySize: $_partySize');
        final currentYear = DateTime.now().year;
        final newUserData = {
          'phoneNumber': _phoneNumber,
          'noAppUser': true,
          'greetingName': 'Non-App Explorer',
          'createdAt': FieldValue.serverTimestamp(),
          'eventYear': currentYear,
          'partySize': _partySize, // Save party size to user document for conversion
          'roles': {
            'explorer_$currentYear': true,
          },
        };
        print('New user data: $newUserData');
        final newUserRef = await _firestore.collection('users').add(newUserData);
        userId = newUserRef.id;
        print('New user created with ID: $userId');
      }

      // Final duplicate check before creating check-in record
      if (userId != null) {
        final isDuplicate = await _performFinalDuplicateCheck(userId);
        if (isDuplicate) {
          throw Exception('User has already been checked in at this site');
        }
        await _createCheckIn(userId, _phoneNumber, greetingName, foundExistingUser);
      } else {
        throw Exception('Failed to create or find user');
      }

      if (mounted) {
        Navigator.of(context).pop();
        widget.onCheckInComplete();
        
        // Show appropriate success message based on user type
        String successMessage;
        if (foundExistingUser) {
          if (greetingName == 'Non-App Explorer') {
            successMessage = 'SUCCESSFULLY CHECKED IN EXISTING NON-APP EXPLORER: $_phoneNumber';
          } else {
            successMessage = 'SUCCESSFULLY CHECKED IN EXISTING USER: $greetingName ($_phoneNumber)';
          }
        } else {
          successMessage = 'SUCCESSFULLY CHECKED IN NEW NON-APP EXPLORER: $_phoneNumber';
        }
        
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(successMessage),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      print('Error registering/checking in user: $e');
      print('Error details: ${e.toString()}');
      print('Stack trace: ${StackTrace.current}');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('ERROR REGISTERING EXPLORER: ${e.toString()}'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 5),
          ),
        );
      }
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  void _showAnonymousModal() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AnonymousExplorerModal(
          siteId: widget.siteId,
          siteName: widget.siteName,
          onCheckInComplete: widget.onCheckInComplete,
          initialPartySize: _partySize,
        );
      },
    );
  }

  /// Perform final duplicate check before creating check-in record
  /// This ensures no duplicate check-ins even if UI state gets out of sync
  Future<bool> _performFinalDuplicateCheck(String userId) async {
    try {
      final currentYear = DateTime.now().year;
      print('Performing final duplicate check for userId: $userId at site: ${widget.siteId}');

      // Check if this user (by explorerId) has already been checked in at this site
      final explorerIdQuery = await _firestore
          .collection('checkIns')
          .where('explorerId', isEqualTo: userId)
          .where('siteId', isEqualTo: widget.siteId)
          .where('eventYear', isEqualTo: currentYear)
          .limit(1)
          .get();

      if (explorerIdQuery.docs.isNotEmpty) {
        print('Final check: Found duplicate by explorerId');
        return true;
      }

      // Also check by phone number in case there are multiple user records
      final phoneFormats = <String>[];
      phoneFormats.add(_phoneNumber); // 10-digit format
      phoneFormats.add('+1$_phoneNumber'); // +1 prefix format
      phoneFormats.add('1$_phoneNumber'); // 11-digit format

      for (String phoneFormat in phoneFormats) {
        final phoneQuery = await _firestore
            .collection('checkIns')
            .where('phoneNumber', isEqualTo: phoneFormat)
            .where('siteId', isEqualTo: widget.siteId)
            .where('eventYear', isEqualTo: currentYear)
            .limit(1)
            .get();

        if (phoneQuery.docs.isNotEmpty) {
          print('Final check: Found duplicate by phone number: $phoneFormat');
          return true;
        }
      }

      print('Final check: No duplicates found');
      return false;
    } catch (e) {
      print('Error in final duplicate check: $e');
      // If we can't check, err on the side of caution and allow the check-in
      return false;
    }
  }

  Future<void> _createCheckIn(String userId, String phoneNumber, String greetingName, bool isExistingUser) async {
    print('_createCheckIn called with userId: $userId, phoneNumber: $phoneNumber, greetingName: $greetingName');
    final volunteer = _auth.currentUser;
    if (volunteer == null) {
      print('ERROR: No volunteer user found in _createCheckIn');
      throw Exception('No volunteer user found');
    }
    print('Volunteer UID: ${volunteer.uid}');

    // Get next sequence number for this user
    print('Querying existing check-ins for userId: $userId');
    final existingCheckIns = await _firestore
        .collection('checkIns')
        .where('explorerId', isEqualTo: userId)
        .orderBy('sequence', descending: true)
        .limit(1)
        .get();
    print('Found ${existingCheckIns.docs.length} existing check-ins');

    int nextSequence = 1;
    if (existingCheckIns.docs.isNotEmpty) {
      final lastCheckIn = existingCheckIns.docs.first.data();
      nextSequence = (lastCheckIn['sequence'] as int) + 1;
    }

    // Determine if this is an app user or no-app user
    bool isAppUser = false;
    bool noAppUser = true;
    
    if (isExistingUser) {
      // Check the user document to determine their type
      final userDoc = await _firestore.collection('users').doc(userId).get();
      if (userDoc.exists) {
        final userData = userDoc.data() as Map<String, dynamic>;
        final userNoAppFlag = userData['noAppUser'] as bool?;
        
        if (userNoAppFlag == false || userNoAppFlag == null) {
          // This is an app user (SMS-authenticated or converted)
          isAppUser = true;
          noAppUser = false;
          print('Check-in for existing app user');
        } else {
          // This is a no-app user
          isAppUser = false;
          noAppUser = true;
          print('Check-in for existing no-app user');
        }
      }
    } else {
      // New user created as no-app user
      isAppUser = false;
      noAppUser = true;
      print('Check-in for new no-app user');
    }

    // Create check-in record
    print('Creating check-in record with sequence: $nextSequence, isAppUser: $isAppUser, noAppUser: $noAppUser');
    final checkInData = {
      'explorerId': userId,
      'siteId': widget.siteId,
      'siteName': widget.siteName,
      'sequence': nextSequence,
      'timestamp': FieldValue.serverTimestamp(),
      'volunteerId': volunteer.uid,
      'isAppUser': isAppUser,
      'noAppUser': noAppUser,
      'phoneNumber': phoneNumber,
      'greetingName': greetingName,
      'partySize': _partySize, // Use selected party size
      'eventYear': DateTime.now().year,
      'smsSent': false, // Initialize SMS status
    };
    print('Check-in data: $checkInData');
    final checkInRef = await _firestore.collection('checkIns').add(checkInData);
    print('Check-in record created with ID: ${checkInRef.id}');

    // Send welcome SMS after successful check-in
    try {
      print('Attempting to send welcome SMS to $phoneNumber');
      final smsSuccess = await _smsService.sendWelcomeSMS(
        phoneNumber: phoneNumber,
        checkInId: checkInRef.id,
      );

      if (smsSuccess) {
        print('Welcome SMS sent successfully to $phoneNumber');
      } else {
        print('Failed to send welcome SMS to $phoneNumber');
        // Don't throw an error - check-in was successful even if SMS failed
      }
    } catch (e) {
      print('Error sending welcome SMS: $e');
      // Don't throw an error - check-in was successful even if SMS failed
    }
  }
}
