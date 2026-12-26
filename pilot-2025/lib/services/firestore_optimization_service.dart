import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'performance_monitor_service.dart';

/// Service to optimize Firestore connections and prevent "too_many_pings" errors
class FirestoreOptimizationService {
  static final FirestoreOptimizationService _instance = FirestoreOptimizationService._internal();
  factory FirestoreOptimizationService() => _instance;
  FirestoreOptimizationService._internal();
  
  final PerformanceMonitorService _performanceMonitor = PerformanceMonitorService();

  final Map<String, StreamSubscription> _activeListeners = {};
  final Map<String, Timer> _debounceTimers = {};
  final Map<String, int> _retryCounts = {};
  
  // Connection health monitoring
  bool _connectionHealthy = true;
  DateTime? _lastPingError;
  int _consecutivePingErrors = 0;
  
  // Rate limiting for listener creation
  final List<DateTime> _recentListenerCreations = [];
  final Map<String, DateTime> _listenerLastCreated = {}; // Track when each listener was last created
  static const int maxListenersPerMinute = 8; // Increased to allow volunteer screens to load properly
  static const Duration minTimeBetweenSameListener = Duration(seconds: 5); // Reduced to allow faster navigation
  
  static const int maxRetries = 3;
  static const Duration debounceDelay = Duration(milliseconds: 2000); // Further increased debounce delay
  static const Duration retryDelay = Duration(seconds: 12); // Increased retry delay
  static const Duration connectionThrottle = Duration(milliseconds: 500); // Increased throttle
  static const int maxConcurrentListeners = 15; // Further reduced concurrent listeners

  /// Create an optimized listener with debouncing and retry logic
  StreamSubscription<T> createOptimizedListener<T>({
    required String listenerId,
    required Stream<T> stream,
    required void Function(T) onData,
    void Function(Object)? onError,
    void Function()? onDone,
    bool debounce = true,
  }) {
    // Check connection health before creating new listeners
    if (!_connectionHealthy && _consecutivePingErrors >= 2) {
      final delaySeconds = _consecutivePingErrors >= 3 ? 120 : 30; // 2 minutes for severe errors, 30s for moderate
      print('WARNING: Connection degraded (${_consecutivePingErrors} ping errors), delaying listener creation for $listenerId by ${delaySeconds}s');
      // Delay listener creation when connection is unhealthy
      Timer(Duration(seconds: delaySeconds), () {
        if (_consecutivePingErrors < 3) { // Only retry if not severely degraded
          _createListenerInternal(listenerId, stream, onData, onError, onDone, debounce);
        }
      });
      // Return a dummy subscription that does nothing
      return Stream<T>.empty().listen(null);
    }
    
    return _createListenerInternal(listenerId, stream, onData, onError, onDone, debounce);
  }
  
  StreamSubscription<T> _createListenerInternal<T>(
    String listenerId,
    Stream<T> stream,
    void Function(T) onData,
    void Function(Object)? onError,
    void Function()? onDone,
    bool debounce,
  ) {
    // Rate limiting: Check if we're creating too many listeners too quickly
    final now = DateTime.now();
    _recentListenerCreations.removeWhere((time) => now.difference(time).inMinutes > 1);
    
    // Check if this specific listener was created too recently
    final lastCreated = _listenerLastCreated[listenerId];
    if (lastCreated != null && now.difference(lastCreated) < minTimeBetweenSameListener) {
      final remainingTime = minTimeBetweenSameListener.inSeconds - now.difference(lastCreated).inSeconds;
      print('WARNING: Listener $listenerId was created too recently. Delaying by ${remainingTime}s');
      Timer(Duration(seconds: remainingTime), () {
        _createListenerInternal(listenerId, stream, onData, onError, onDone, debounce);
      });
      return Stream<T>.empty().listen(null);
    }
    
    if (_recentListenerCreations.length >= maxListenersPerMinute) {
      print('WARNING: Rate limit exceeded - too many listeners created recently ($maxListenersPerMinute/minute). Delaying $listenerId');
      // Delay this listener creation by a few seconds
      Timer(const Duration(seconds: 3), () {
        _createListenerInternal(listenerId, stream, onData, onError, onDone, debounce);
      });
      return Stream<T>.empty().listen(null);
    }
    
    _recentListenerCreations.add(now);
    _listenerLastCreated[listenerId] = now;
    
    // Log listener creation for performance monitoring
    _performanceMonitor.logListenerCreation(listenerId);
    
    // Check if we're exceeding max concurrent listeners
    if (_activeListeners.length >= maxConcurrentListeners) {
      print('Warning: Maximum concurrent listeners ($maxConcurrentListeners) reached. Consider canceling unused listeners.');
    }

    // Check if listener already exists and is active
    final existingListener = _activeListeners[listenerId];
    if (existingListener != null) {
      // If listener exists and was created recently, don't recreate
      final lastCreated = _listenerLastCreated[listenerId];
      if (lastCreated != null && now.difference(lastCreated) < const Duration(seconds: 30)) {
        print('INFO: Listener $listenerId already exists and was created recently. Skipping recreation.');
        return existingListener as StreamSubscription<T>;
      }
    }

    // Cancel existing listener if it exists
    _activeListeners[listenerId]?.cancel();
    _activeListeners.remove(listenerId);

    // Cancel existing debounce timer
    _debounceTimers[listenerId]?.cancel();
    _debounceTimers.remove(listenerId);

    StreamSubscription<T> subscription = stream.listen(
      (data) {
        if (debounce) {
          _debounceData(listenerId, data, onData);
        } else {
          onData(data);
        }
      },
      onError: (error) {
        _handleListenerError(listenerId, error, onError);
      },
      onDone: onDone,
    );

    _activeListeners[listenerId] = subscription;
    
    // Reset connection health if we successfully create a listener
    if (!_connectionHealthy) {
      final timeSinceLastError = _lastPingError != null 
        ? DateTime.now().difference(_lastPingError!).inMinutes
        : 999;
      
      // If it's been 5+ minutes since last ping error, reset health
      if (timeSinceLastError >= 5) {
        print('Connection health restored - no ping errors for ${timeSinceLastError} minutes');
        _connectionHealthy = true;
        _consecutivePingErrors = 0;
      }
    }
    
    return subscription;
  }

  /// Debounce data updates to prevent rapid state changes
  void _debounceData<T>(String listenerId, T data, void Function(T) onData) {
    _debounceTimers[listenerId]?.cancel();
    _debounceTimers[listenerId] = Timer(debounceDelay, () {
      onData(data);
    });
  }

  /// Handle listener errors with retry logic
  void _handleListenerError(String listenerId, Object error, void Function(Object)? onError) {
    print('Firestore listener error for $listenerId: $error');
    
    // Special handling for authentication errors
    if (error.toString().contains('INVALID_REFRESH_TOKEN') || 
        error.toString().contains('UNAUTHENTICATED')) {
      print('CRITICAL: Authentication error detected for $listenerId - clearing auth state');
      
      // Cancel all listeners as auth is invalid
      cancelAllListeners();
      
      // Trigger auth recovery by calling the error handler
      if (onError != null) {
        onError(error);
      }
      return;
    }
    
    // Special handling for "too_many_pings" - be more aggressive
    if (error.toString().contains('too_many_pings') || 
        error.toString().contains('ENHANCE_YOUR_CALM')) {
      print('CRITICAL: too_many_pings detected for $listenerId - applying aggressive backoff');
      
      // Update connection health
      _connectionHealthy = false;
      _lastPingError = DateTime.now();
      _consecutivePingErrors++;
      
    // If we have consecutive ping errors, progressively reduce load
    if (_consecutivePingErrors >= 2) {
      print('WARNING: ${_consecutivePingErrors} consecutive ping errors - reducing connection load');
      // Cancel 75% of all listeners on 2nd error, all non-essential on 3rd+
      final listenerIds = _activeListeners.keys.toList();
      final cancelRatio = _consecutivePingErrors >= 3 ? 0.9 : 0.75;
      final listenersToCancel = listenerIds.take((listenerIds.length * cancelRatio).round());
      for (final id in listenersToCancel) {
        cancelListener(id);
      }
      
      // Pause all new listener creation for longer periods
      if (_consecutivePingErrors >= 3) {
        print('SEVERE: Pausing all new listeners for 2 minutes due to persistent ping errors');
      }
    }
      
      // Cancel listener immediately and wait longer before retry
      cancelListener(listenerId);
      final retryCount = _retryCounts[listenerId] ?? 0;
      _retryCounts[listenerId] = retryCount + 1;
      
      // Much longer delay for ping-related errors (60s base for more aggressive throttling)
      final baseDelay = 60000; // 60 seconds (increased from 30s)
      final exponentialDelay = baseDelay * (1 << retryCount);
      final jitter = (exponentialDelay * 0.3).round(); // 30% jitter
      final finalDelay = Duration(milliseconds: exponentialDelay + jitter);
      
      print('Retrying $listenerId after ping error in ${finalDelay.inSeconds}s (attempt ${retryCount + 1}/$maxRetries)');
      return;
    }
    
    // Check if it's a connection error that we should retry
    if (error.toString().contains('RESOURCE_EXHAUSTED') ||
        error.toString().contains('UNAVAILABLE') ||
        error.toString().contains('DEADLINE_EXCEEDED')) {
      
      final retryCount = _retryCounts[listenerId] ?? 0;
      if (retryCount < maxRetries) {
        _retryCounts[listenerId] = retryCount + 1;
        
        // Exponential backoff with jitter
        final baseDelay = retryDelay.inMilliseconds;
        final exponentialDelay = baseDelay * (1 << retryCount); // 2^retryCount
        final jitter = (exponentialDelay * 0.2).round(); // 20% jitter for more spread
        final finalDelay = Duration(milliseconds: exponentialDelay + jitter);
        
        print('Retrying listener $listenerId (attempt ${retryCount + 1}/$maxRetries) after ${finalDelay.inSeconds}s');
        
        Timer(finalDelay, () {
          // Cancel the listener to force recreation
          cancelListener(listenerId);
        });
      } else {
        print('Max retries reached for listener $listenerId. Canceling listener.');
        cancelListener(listenerId);
      }
    }
    
    onError?.call(error);
  }

  /// Cancel a specific listener
  void cancelListener(String listenerId) {
    _activeListeners[listenerId]?.cancel();
    _activeListeners.remove(listenerId);
    _debounceTimers[listenerId]?.cancel();
    _debounceTimers.remove(listenerId);
    _retryCounts.remove(listenerId);
    _listenerLastCreated.remove(listenerId);
    
    // Log listener cancellation for performance monitoring
    _performanceMonitor.logListenerCancellation(listenerId);
    print('Canceled listener: $listenerId');
  }

  /// Cancel all active listeners
  void cancelAllListeners() {
    for (var subscription in _activeListeners.values) {
      subscription.cancel();
    }
    for (var timer in _debounceTimers.values) {
      timer.cancel();
    }
    _activeListeners.clear();
    _debounceTimers.clear();
    _retryCounts.clear();
    _listenerLastCreated.clear();
  }

  /// Get the number of active listeners
  int get activeListenerCount => _activeListeners.length;

  /// Check if a specific listener is active
  bool isListenerActive(String listenerId) => _activeListeners.containsKey(listenerId);

  /// Batch cancel multiple listeners
  void cancelListeners(List<String> listenerIds) {
    for (final listenerId in listenerIds) {
      cancelListener(listenerId);
    }
  }

  /// Get diagnostic information about active listeners
  Map<String, dynamic> getDiagnostics() {
    return {
      'activeListeners': _activeListeners.length,
      'activeTimers': _debounceTimers.length,
      'retryingListeners': _retryCounts.length,
      'listenerIds': _activeListeners.keys.toList(),
      'connectionHealthy': _connectionHealthy,
      'consecutivePingErrors': _consecutivePingErrors,
      'lastPingError': _lastPingError?.toString(),
      'minutesSinceLastPingError': _lastPingError != null 
        ? DateTime.now().difference(_lastPingError!).inMinutes 
        : null,
      'maxConcurrentListeners': maxConcurrentListeners,
    };
  }
  
  /// Print current connection diagnostics to console
  void printDiagnostics() {
    final diag = getDiagnostics();
    print('=== Firestore Connection Diagnostics ===');
    print('Active Listeners: ${diag['activeListeners']}/${diag['maxConcurrentListeners']}');
    print('Connection Healthy: ${diag['connectionHealthy']}');
    print('Consecutive Ping Errors: ${diag['consecutivePingErrors']}');
    print('Last Ping Error: ${diag['lastPingError'] ?? 'None'}');
    print('Minutes Since Last Error: ${diag['minutesSinceLastPingError'] ?? 'N/A'}');
    print('Retrying Listeners: ${diag['retryingListeners']}');
    print('Active Listener IDs: ${diag['listenerIds']}');
    print('=========================================');
  }

  /// Force reset connection health (use when connection issues persist)
  void resetConnectionHealth() {
    print('FirestoreOptimizationService: Manually resetting connection health');
    _connectionHealthy = true;
    _consecutivePingErrors = 0;
    _lastPingError = null;
    _retryCounts.clear();
    print('FirestoreOptimizationService: Connection health reset completed');
  }

  /// Force cleanup of all resources (use sparingly)
  void forceCleanup() {
    print('FirestoreOptimizationService: Force cleanup initiated');
    cancelAllListeners();
    resetConnectionHealth();
    print('FirestoreOptimizationService: Force cleanup completed');
  }
}
