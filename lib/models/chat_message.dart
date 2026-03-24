import 'package:cloud_firestore/cloud_firestore.dart';

class ChatMessage {
  final String id;
  final String userId;
  final String content;
  final DateTime timestamp;
  final String userRandomColor;
  final String greetingName;
  final String? lastCheckInSiteId;
  final String? lastCheckInSiteName;
  final int totalCheckIns;
  final int starRatingCount;
  final bool isVolunteer;
  final bool isAdmin;
  final bool isVisible; // For admin moderation
  final bool isPendingModeration; // For delay moderation
  final DateTime? moderationDeadline; // When message should auto-show
  final DateTime? moderatedAt;
  final String? moderatedBy;

  ChatMessage({
    required this.id,
    required this.userId,
    required this.content,
    required this.timestamp,
    required this.userRandomColor,
    required this.greetingName,
    this.lastCheckInSiteId,
    this.lastCheckInSiteName,
    required this.totalCheckIns,
    required this.starRatingCount,
    required this.isVolunteer,
    required this.isAdmin,
    this.isVisible = true,
    this.isPendingModeration = false,
    this.moderationDeadline,
    this.moderatedAt,
    this.moderatedBy,
  });

  factory ChatMessage.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    return ChatMessage(
      id: doc.id,
      userId: data['userId'] ?? '',
      content: data['content'] ?? '',
      timestamp: (data['timestamp'] as Timestamp?)?.toDate() ?? DateTime.now(),
      userRandomColor: data['userRandomColor'] ?? '#FFFF00',
      greetingName: data['greetingName'] ?? 'Anonymous',
      lastCheckInSiteId: data['lastCheckInSiteId'],
      lastCheckInSiteName: data['lastCheckInSiteName'],
      totalCheckIns: data['totalCheckIns'] ?? 0,
      starRatingCount: data['starRatingCount'] ?? 0,
      isVolunteer: data['isVolunteer'] ?? false,
      isAdmin: data['isAdmin'] ?? false,
      isVisible: data['isVisible'] ?? true,
      isPendingModeration: data['isPendingModeration'] ?? false,
      moderationDeadline: (data['moderationDeadline'] as Timestamp?)?.toDate(),
      moderatedAt: (data['moderatedAt'] as Timestamp?)?.toDate(),
      moderatedBy: data['moderatedBy'],
    );
  }

  Map<String, dynamic> toFirestore() {
    return {
      'userId': userId,
      'content': content,
      'timestamp': Timestamp.fromDate(timestamp),
      'userRandomColor': userRandomColor,
      'greetingName': greetingName,
      'lastCheckInSiteId': lastCheckInSiteId,
      'lastCheckInSiteName': lastCheckInSiteName,
      'totalCheckIns': totalCheckIns,
      'starRatingCount': starRatingCount,
      'isVolunteer': isVolunteer,
      'isAdmin': isAdmin,
      'isVisible': isVisible,
      'isPendingModeration': isPendingModeration,
      'moderationDeadline': moderationDeadline != null ? Timestamp.fromDate(moderationDeadline!) : null,
      'moderatedAt': moderatedAt != null ? Timestamp.fromDate(moderatedAt!) : null,
      'moderatedBy': moderatedBy,
    };
  }
}
