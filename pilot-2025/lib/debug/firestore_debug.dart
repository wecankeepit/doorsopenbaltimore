import '../services/firestore_optimization_service.dart';

/// Debug utilities for monitoring Firestore connections
class FirestoreDebug {
  static final FirestoreOptimizationService _optimizer = FirestoreOptimizationService();
  
  /// Print current Firestore connection status to console
  static void printStatus() {
    _optimizer.printDiagnostics();
  }
  
  /// Get connection status as a map
  static Map<String, dynamic> getStatus() {
    return _optimizer.getDiagnostics();
  }
  
  /// Check if connection is healthy
  static bool isConnectionHealthy() {
    final diag = _optimizer.getDiagnostics();
    return diag['connectionHealthy'] == true;
  }
  
  /// Get number of active listeners
  static int getActiveListenerCount() {
    final diag = _optimizer.getDiagnostics();
    return diag['activeListeners'] ?? 0;
  }
  
  /// Check if we're approaching listener limits
  static bool isApproachingLimits() {
    final diag = _optimizer.getDiagnostics();
    final active = diag['activeListeners'] ?? 0;
    final max = diag['maxConcurrentListeners'] ?? 30;
    return active > (max * 0.8); // 80% of max
  }
  
  /// Force cleanup of all listeners (emergency use only)
  static void emergencyCleanup() {
    print('🚨 EMERGENCY CLEANUP: Canceling all Firestore listeners');
    _optimizer.forceCleanup();
  }
}
