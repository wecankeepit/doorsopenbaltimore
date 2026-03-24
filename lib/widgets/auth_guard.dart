import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../features/auth/auth_screen.dart';
import '../features/greeting/greeting_screen.dart';
import '../features/sites/site_list_screen.dart';
import '../services/auth_navigation_service.dart';

/// Simple authentication guard that replaces the complex AuthWrapper
/// Uses direct navigation instead of complex state detection
class AuthGuard extends StatelessWidget {
  final Widget child;
  
  const AuthGuard({
    super.key,
    required this.child,
  });
  
  @override
  Widget build(BuildContext context) {
    final currentUser = FirebaseAuth.instance.currentUser;
    
    // If no user is authenticated, show auth screen
    if (currentUser == null) {
      return const AuthScreen();
    }
    
    // If user is authenticated, show the main app
    // The main app will handle its own navigation logic
    return child;
  }
}

/// Simple main app widget that handles post-auth navigation
class MainApp extends StatefulWidget {
  const MainApp({super.key});
  
  @override
  State<MainApp> createState() => _MainAppState();
}

class _MainAppState extends State<MainApp> {
  @override
  void initState() {
    super.initState();
    // Check authentication state on app start
    _checkAuthState();
  }
  
  Future<void> _checkAuthState() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      // User is authenticated, navigate to appropriate screen
      await AuthNavigationService.navigateAfterAuth(context, user);
    }
  }
  
  @override
  Widget build(BuildContext context) {
    // This widget is only shown briefly while checking auth state
    return const Scaffold(
      body: Center(
        child: CircularProgressIndicator(),
      ),
    );
  }
}
