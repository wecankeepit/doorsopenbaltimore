import 'dart:async';
import 'dart:collection';

/// Service to monitor Firebase performance and listener usage
class PerformanceMonitorService {
  static final PerformanceMonitorService _instance = PerformanceMonitorService._internal();
  factory PerformanceMonitorService() => _instance;
  PerformanceMonitorService._internal();

  final Map<String, DateTime> _listenerCreationTimes = {};
  final Queue<String> _recentListenerCreations = Queue<String>();
  final Map<String, int> _listenerCounts = {};
  
  static const int maxRecentListeners = 20;
  
  /// Log when a listener is created
  void logListenerCreation(String listenerId) {
    final now = DateTime.now();
    _listenerCreationTimes[listenerId] = now;
    
    // Track recent creations
    _recentListenerCreations.add('${now.toIso8601String()}: $listenerId');
    if (_recentListenerCreations.length > maxRecentListeners) {
      _recentListenerCreations.removeFirst();
    }
    
    // Count by type
    final type = _getListenerType(listenerId);
    _listenerCounts[type] = (_listenerCounts[type] ?? 0) + 1;
    
    print('📊 LISTENER CREATED: $listenerId (Type: $type, Count: ${_listenerCounts[type]})');
  }
  
  /// Log when a listener is cancelled
  void logListenerCancellation(String listenerId) {
    _listenerCreationTimes.remove(listenerId);
    
    final type = _getListenerType(listenerId);
    final currentCount = _listenerCounts[type] ?? 0;
    if (currentCount > 0) {
      _listenerCounts[type] = currentCount - 1;
    }
    
    print('📊 LISTENER CANCELLED: $listenerId (Type: $type, Remaining: ${_listenerCounts[type]})');
  }
  
  /// Check for potential rate limiting issues
  bool checkRateLimitRisk() {
    final now = DateTime.now();
    final recentCreations = _listenerCreationTimes.values
        .where((time) => now.difference(time).inMinutes < 1)
        .length;
    
    if (recentCreations >= 5) {
      print('⚠️ RATE LIMIT RISK: $recentCreations listeners created in the last minute');
      return true;
    }
    
    return false;
  }
  
  /// Get performance report
  String getPerformanceReport() {
    final now = DateTime.now();
    final activeListeners = _listenerCreationTimes.length;
    final recentCreations = _listenerCreationTimes.values
        .where((time) => now.difference(time).inMinutes < 1)
        .length;
    
    final report = StringBuffer();
    report.writeln('🔥 FIREBASE PERFORMANCE REPORT');
    report.writeln('═' * 40);
    report.writeln('Active Listeners: $activeListeners');
    report.writeln('Recent Creations (1min): $recentCreations');
    report.writeln('');
    
    report.writeln('Listener Counts by Type:');
    _listenerCounts.forEach((type, count) {
      report.writeln('  $type: $count');
    });
    
    if (_recentListenerCreations.isNotEmpty) {
      report.writeln('');
      report.writeln('Recent Listener Creations:');
      for (final creation in _recentListenerCreations) {
        report.writeln('  $creation');
      }
    }
    
    return report.toString();
  }
  
  /// Print performance report to console
  void printPerformanceReport() {
    print(getPerformanceReport());
  }
  
  /// Get listener type from ID
  String _getListenerType(String listenerId) {
    if (listenerId.contains('volunteers')) return 'volunteers';
    if (listenerId.contains('status')) return 'status';
    if (listenerId.contains('checkins')) return 'checkins';
    if (listenerId.contains('explorer')) return 'explorer';
    if (listenerId.contains('volunteer')) return 'volunteer';
    return 'other';
  }
  
  /// Start periodic monitoring
  Timer startPeriodicMonitoring({Duration interval = const Duration(minutes: 2)}) {
    return Timer.periodic(interval, (timer) {
      checkRateLimitRisk();
      if (_listenerCreationTimes.length > 10) {
        printPerformanceReport();
      }
    });
  }
}
