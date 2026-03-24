import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class EmulatorSyncService {
  static const String _syncScriptPath = 'download-firestore-data.js';
  
  /// Check if we're running in hybrid mode (production auth + local firestore)
  static bool get isHybridMode {
    // In debug mode with local firestore, we're in hybrid mode
    return true; // This matches the main.dart configuration
  }
  
  /// Check if user data exists in local emulator
  static Future<bool> doesUserExistInEmulator(String userId) async {
    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .get();
      return doc.exists;
    } catch (e) {
      print('Error checking user existence in emulator: $e');
      return false;
    }
  }
  
  /// Check if emulator has recent data by comparing user count
  static Future<bool> isEmulatorDataStale() async {
    try {
      final usersSnapshot = await FirebaseFirestore.instance
          .collection('users')
          .get();
      
      // If we have very few users (< 2) in emulator, consider it stale
      // This is a heuristic - you can adjust based on your expected user count
      return usersSnapshot.docs.length < 2;
    } catch (e) {
      print('Error checking emulator data staleness: $e');
      return true; // Assume stale if we can't check
    }
  }
  
  /// Automatically sync data from production if needed
  static Future<bool> autoSyncIfNeeded({String? specificUserId}) async {
    if (!isHybridMode) {
      return true; // No sync needed in non-hybrid mode
    }
    
    try {
      bool needsSync = false;
      
      if (specificUserId != null) {
        // Check if specific user exists
        needsSync = !(await doesUserExistInEmulator(specificUserId));
        if (needsSync) {
          print('🔄 User $specificUserId not found in emulator, triggering sync...');
        }
      } else {
        // Check if emulator data is stale
        needsSync = await isEmulatorDataStale();
        if (needsSync) {
          print('🔄 Emulator data appears stale, triggering sync...');
        }
      }
      
      if (needsSync) {
        return await _runSyncScript();
      }
      
      return true;
    } catch (e) {
      print('Error in autoSyncIfNeeded: $e');
      return false;
    }
  }
  
  /// Run the sync script
  static Future<bool> _runSyncScript() async {
    try {
      print('🔄 Starting automatic data sync from production...');
      
      final result = await Process.run(
        'node', 
        [_syncScriptPath],
        workingDirectory: Directory.current.path,
      );
      
      if (result.exitCode == 0) {
        print('✅ Automatic data sync completed successfully');
        print(result.stdout);
        return true;
      } else {
        print('❌ Data sync failed with exit code: ${result.exitCode}');
        print('STDOUT: ${result.stdout}');
        print('STDERR: ${result.stderr}');
        return false;
      }
    } catch (e) {
      print('❌ Error running sync script: $e');
      return false;
    }
  }
  
  /// Check and sync for current user
  static Future<bool> ensureCurrentUserSynced() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return true;
    
    return await autoSyncIfNeeded(specificUserId: user.uid);
  }
  
  /// Manual sync trigger (for admin use)
  static Future<bool> forcSync() async {
    print('🔄 Manual data sync triggered...');
    return await _runSyncScript();
  }
}
