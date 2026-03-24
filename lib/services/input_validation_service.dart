import 'package:flutter/material.dart';

class InputValidationService {
  // Email validation regex
  static final RegExp _emailRegex = RegExp(r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$');

  /// Validate email address
  static bool isValidEmail(String email) {
    return _emailRegex.hasMatch(email.trim());
  }

  /// Get email validation feedback
  static String getEmailValidationFeedback(String email) {
    if (email.isEmpty) return '';
    
    final trimmed = email.trim();
    if (trimmed.isEmpty) return 'Email cannot be empty';
    
    // Check for common issues
    if (!trimmed.contains('@')) return 'Email must contain @';
    if (trimmed.startsWith('@')) return 'Email cannot start with @';
    if (trimmed.endsWith('@')) return 'Email cannot end with @';
    if (trimmed.contains('..')) return 'Email cannot contain consecutive dots';
    if (trimmed.contains(' ')) return 'Email cannot contain spaces';
    
    // Check for valid format
    if (!isValidEmail(trimmed)) return 'Please enter a valid email address';
    
    return 'Valid email address';
  }

  /// Validate phone number (10 or 11 digits)
  static bool isValidPhoneNumber(String phoneNumber) {
    final digits = phoneNumber.replaceAll(RegExp(r'[^\d]'), '');
    if (digits.length == 10) {
      return true;
    } else if (digits.length == 11 && digits.startsWith('1')) {
      return true;
    }
    return false;
  }

  /// Get phone validation feedback
  static String getPhoneValidationFeedback(String phoneNumber) {
    if (phoneNumber.isEmpty) return '';
    
    final digits = phoneNumber.replaceAll(RegExp(r'[^\d]'), '');
    if (digits.isEmpty) return 'Phone number cannot be empty';
    
    if (digits.length < 10) {
      return 'Phone number must have at least 10 digits';
    } else if (digits.length == 10) {
      return 'Valid phone number';
    } else if (digits.length == 11 && digits.startsWith('1')) {
      return 'Valid phone number';
    } else if (digits.length > 11) {
      return 'Phone number is too long';
    } else {
      return 'Invalid phone number format';
    }
  }

  /// Format phone number as user types
  static String formatPhoneNumber(String input) {
    // Remove all non-digit characters
    String digits = input.replaceAll(RegExp(r'[^\d]'), '');
    
    // Limit to 11 digits
    if (digits.length > 11) {
      digits = digits.substring(0, 11);
    }
    
    // Format based on length
    if (digits.length <= 3) {
      return digits;
    } else if (digits.length <= 6) {
      return '${digits.substring(0, 3)}-${digits.substring(3)}';
    } else if (digits.length <= 10) {
      return '${digits.substring(0, 3)}-${digits.substring(3, 6)}-${digits.substring(6)}';
    } else {
      // 11 digits - format as 1-XXX-XXX-XXXX
      return '${digits.substring(0, 1)}-${digits.substring(1, 4)}-${digits.substring(4, 7)}-${digits.substring(7)}';
    }
  }

  /// Get save button text for email
  static String getEmailSaveButtonText(String email) {
    if (email.isEmpty) return 'SEND LINK';
    
    if (!isValidEmail(email)) {
      if (!email.contains('@')) {
        return 'MISSING @';
      } else if (email.contains(' ')) {
        return 'NO SPACES';
      } else if (email.contains('..')) {
        return 'NO DOUBLE DOTS';
      } else {
        return 'INVALID EMAIL';
      }
    }
    
    return 'SEND LINK';
  }

  /// Get save button text for phone
  static String getPhoneSaveButtonText(String phoneNumber) {
    if (phoneNumber.isEmpty) return 'SEND CODE';
    
    if (!isValidPhoneNumber(phoneNumber)) {
      final digits = phoneNumber.replaceAll(RegExp(r'[^\d]'), '');
      if (digits.length < 10) {
        return 'TOO SHORT';
      } else if (digits.length > 11) {
        return 'TOO LONG';
      } else {
        return 'INVALID PHONE';
      }
    }
    
    return 'SEND CODE';
  }

  /// Check if email input is valid
  static bool isEmailInputValid(String email) {
    return email.trim().isNotEmpty && isValidEmail(email);
  }

  /// Check if phone input is valid
  static bool isPhoneInputValid(String phoneNumber) {
    return phoneNumber.trim().isNotEmpty && isValidPhoneNumber(phoneNumber);
  }
}
