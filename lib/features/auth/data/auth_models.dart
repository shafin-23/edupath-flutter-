/// Student (or instructor/admin) account profile returned by auth endpoints.
class UserProfile {
  const UserProfile({
    required this.id,
    required this.name,
    required this.email,
    required this.role,
    required this.isActive,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String email;
  final String role;
  final bool isActive;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isStudent => role == 'student';
  bool get isInstructor => role == 'instructor';
  bool get isAdmin => role == 'admin';
  bool get isStaff => isInstructor || isAdmin;

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    return UserProfile(
      id: json['id'] as String,
      name: json['name'] as String? ?? '',
      email: json['email'] as String? ?? '',
      role: json['role'] as String? ?? 'student',
      isActive: json['isActive'] != false,
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      updatedAt: DateTime.tryParse(json['updatedAt']?.toString() ?? '') ??
          DateTime.now().toUtc(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'role': role,
        'isActive': isActive,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
      };
}

class ActiveSessionInfo {
  const ActiveSessionInfo({
    required this.id,
    required this.createdAt,
    required this.lastUsedAt,
    required this.isCurrent,
    this.userAgent,
  });

  final String id;
  final DateTime createdAt;
  final DateTime? lastUsedAt;
  final bool isCurrent;
  final String? userAgent;

  factory ActiveSessionInfo.fromJson(
    Map<String, dynamic> json, {
    String? currentSessionId,
  }) {
    final id = json['id'] as String;
    return ActiveSessionInfo(
      id: id,
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      lastUsedAt: json['lastUsedAt'] != null
          ? DateTime.tryParse(json['lastUsedAt'].toString())
          : null,
      isCurrent: json['isCurrent'] == true || id == currentSessionId,
      userAgent: json['userAgent']?.toString(),
    );
  }
}
