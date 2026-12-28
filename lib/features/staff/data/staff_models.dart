/// Analytics payload from `GET /dashboard?days=...` for instructors and admins.
class DashboardData {
  const DashboardData({
    required this.totals,
    required this.daily,
    required this.topCourses,
  });

  final DashboardTotals totals;
  final List<DailyMetric> daily;
  final List<TopCourseMetric> topCourses;

  factory DashboardData.fromJson(Map<String, dynamic> json) {
    return DashboardData(
      totals: DashboardTotals.fromJson(
        (json['totals'] as Map<String, dynamic>?) ?? const {},
      ),
      daily: ((json['daily'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(DailyMetric.fromJson)
          .toList(),
      topCourses: ((json['topCourses'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(TopCourseMetric.fromJson)
          .toList(),
    );
  }
}

class DashboardTotals {
  const DashboardTotals({
    required this.courses,
    required this.publishedCourses,
    required this.students,
    required this.enrollments,
    required this.completionPercent,
    required this.revenue,
    required this.submissionsToGrade,
    this.averageRating,
  });

  final int courses;
  final int publishedCourses;
  final int students;
  final int enrollments;
  final int completionPercent;
  final int revenue;
  final double? averageRating;
  final int submissionsToGrade;

  factory DashboardTotals.fromJson(Map<String, dynamic> json) {
    return DashboardTotals(
      courses: (json['courses'] as num?)?.toInt() ?? 0,
      publishedCourses: (json['publishedCourses'] as num?)?.toInt() ?? 0,
      students: (json['students'] as num?)?.toInt() ?? 0,
      enrollments: (json['enrollments'] as num?)?.toInt() ?? 0,
      completionPercent: (json['completionPercent'] as num?)?.toInt() ?? 0,
      revenue: (json['revenue'] as num?)?.toInt() ?? 0,
      averageRating: (json['averageRating'] as num?)?.toDouble(),
      submissionsToGrade: (json['submissionsToGrade'] as num?)?.toInt() ?? 0,
    );
  }
}

class DailyMetric {
  const DailyMetric({
    required this.date,
    required this.enrollments,
    required this.revenue,
  });

  final String date;
  final int enrollments;
  final int revenue;

  factory DailyMetric.fromJson(Map<String, dynamic> json) {
    return DailyMetric(
      date: json['date']?.toString() ?? '',
      enrollments: (json['enrollments'] as num?)?.toInt() ?? 0,
      revenue: (json['revenue'] as num?)?.toInt() ?? 0,
    );
  }
}

class TopCourseMetric {
  const TopCourseMetric({
    required this.id,
    required this.title,
    required this.students,
    required this.completionPercent,
    required this.revenue,
    this.ratingAverage,
  });

  final String id;
  final String title;
  final int students;
  final int completionPercent;
  final int revenue;
  final double? ratingAverage;

  factory TopCourseMetric.fromJson(Map<String, dynamic> json) {
    return TopCourseMetric(
      id: json['id'] as String,
      title: json['title'] as String? ?? '',
      students: (json['students'] as num?)?.toInt() ?? 0,
      completionPercent: (json['completionPercent'] as num?)?.toInt() ?? 0,
      revenue: (json['revenue'] as num?)?.toInt() ?? 0,
      ratingAverage: (json['ratingAverage'] as num?)?.toDouble(),
    );
  }
}

class EnrolledStudentItem {
  const EnrolledStudentItem({
    required this.id,
    required this.name,
    required this.email,
    required this.enrolledAt,
    required this.percent,
  });

  final String id;
  final String name;
  final String email;
  final DateTime enrolledAt;
  final int percent;

  factory EnrolledStudentItem.fromJson(Map<String, dynamic> json) {
    return EnrolledStudentItem(
      id: json['id'] as String,
      name: json['name'] as String? ?? '',
      email: json['email'] as String? ?? '',
      enrolledAt: DateTime.tryParse(json['enrolledAt']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      percent: (json['percent'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Course row used in Instructor/Admin course management (includes drafts and
/// archived courses, not just published catalog entries).
class ManagedCourseItem {
  const ManagedCourseItem({
    required this.id,
    required this.title,
    required this.description,
    required this.category,
    required this.level,
    required this.status,
    required this.instructorId,
    required this.instructorName,
    required this.lessonCount,
    required this.studentCount,
    required this.price,
  });

  final String id;
  final String title;
  final String description;
  final String category;
  final String level;
  final String status; // draft | published | archived
  final String instructorId;
  final String instructorName;
  final int lessonCount;
  final int studentCount;
  final int price;

  factory ManagedCourseItem.fromJson(Map<String, dynamic> json) {
    return ManagedCourseItem(
      id: json['id'] as String,
      title: json['title'] as String? ?? '',
      description: json['description'] as String? ?? '',
      category: json['category'] as String? ?? 'General',
      level: json['level'] as String? ?? 'beginner',
      status: json['status'] as String? ?? 'draft',
      instructorId: json['instructorId'] as String? ?? '',
      instructorName: json['instructorName'] as String? ?? '',
      lessonCount: (json['lessonCount'] as num?)?.toInt() ?? 0,
      studentCount: (json['studentCount'] as num?)?.toInt() ?? 0,
      price: (json['price'] as num?)?.toInt() ?? 0,
    );
  }
}
