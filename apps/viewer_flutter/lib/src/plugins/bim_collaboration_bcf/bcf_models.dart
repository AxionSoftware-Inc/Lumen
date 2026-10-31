import 'package:flutter/foundation.dart';

/// Supported BCF topic types according to buildingSMART BCF standard.
enum BcfTopicType {
  clash,
  error,
  warning,
  inquiry,
  request,
  remark;

  String get labelUz {
    switch (this) {
      case BcfTopicType.clash:
        return 'To\'qnashuv (Clash)';
      case BcfTopicType.error:
        return 'Xatolik (Error)';
      case BcfTopicType.warning:
        return 'Ogohlantirish (Warning)';
      case BcfTopicType.inquiry:
        return 'Savol/So\'rov (Inquiry)';
      case BcfTopicType.request:
        return 'O\'zgartirish talabi (Request)';
      case BcfTopicType.remark:
        return 'Izoh (Remark)';
    }
  }
}

/// Lifecycle status of a BCF topic.
enum BcfTopicStatus {
  open,
  inProgress,
  resolved,
  closed,
  reopened;

  String get labelUz {
    switch (this) {
      case BcfTopicStatus.open:
        return 'Ochiq';
      case BcfTopicStatus.inProgress:
        return 'Jarayonda';
      case BcfTopicStatus.resolved:
        return 'Hal qilingan';
      case BcfTopicStatus.closed:
        return 'Yopilgan';
      case BcfTopicStatus.reopened:
        return 'Qayta ochilgan';
    }
  }

  bool get isClosed => this == BcfTopicStatus.closed || this == BcfTopicStatus.resolved;
}

/// Priority rating for resolving the issue.
enum BcfTopicPriority {
  low,
  normal,
  high,
  critical;

  String get labelUz {
    switch (this) {
      case BcfTopicPriority.low:
        return 'Past';
      case BcfTopicPriority.normal:
        return 'O\'rta';
      case BcfTopicPriority.high:
        return 'Yuqori';
      case BcfTopicPriority.critical:
        return 'Kritik (Shoshilinch)';
    }
  }
}

/// Immutable 3D vector for camera and spatial pins in BCF.
@immutable
class BcfVec3 {
  const BcfVec3(this.x, this.y, this.z);

  final double x;
  final double y;
  final double z;

  static const BcfVec3 zero = BcfVec3(0, 0, 0);

  Map<String, dynamic> toJson() => {'x': x, 'y': y, 'z': z};

  factory BcfVec3.fromJson(Map<String, dynamic> json) {
    return BcfVec3(
      (json['x'] as num?)?.toDouble() ?? 0.0,
      (json['y'] as num?)?.toDouble() ?? 0.0,
      (json['z'] as num?)?.toDouble() ?? 0.0,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BcfVec3 &&
          runtimeType == other.runtimeType &&
          x == other.x &&
          y == other.y &&
          z == other.z;

  @override
  int get hashCode => Object.hash(x, y, z);

  @override
  String toString() => '($x, $y, $z)';
}

/// A 3D spatial pin attached to an element or coordinate in the BIM model.
@immutable
class BcfPin3D {
  const BcfPin3D({
    required this.guid,
    required this.position,
    this.label,
    this.elementId,
  });

  final String guid;
  final BcfVec3 position;
  final String? label;
  final String? elementId;

  Map<String, dynamic> toJson() => {
        'guid': guid,
        'position': position.toJson(),
        if (label != null) 'label': label,
        if (elementId != null) 'element_id': elementId,
      };

  factory BcfPin3D.fromJson(Map<String, dynamic> json) {
    return BcfPin3D(
      guid: json['guid'] as String? ?? UniqueKey().toString(),
      position: BcfVec3.fromJson(
        (json['position'] as Map<String, dynamic>?) ?? {},
      ),
      label: json['label'] as String?,
      elementId: json['element_id'] as String?,
    );
  }
}

/// Perspective or Orthographic camera setup and element selection matching BCF Viewpoint.
@immutable
class BcfViewpoint {
  const BcfViewpoint({
    required this.guid,
    required this.cameraPosition,
    required this.cameraTarget,
    this.cameraUp = const BcfVec3(0, 0, 1),
    this.isOrthographic = false,
    this.fieldOfView = 45.0,
    this.zoomScale = 1.0,
    this.selectedElementIds = const [],
    this.pins = const [],
    this.snapshotBase64,
  });

  final String guid;
  final BcfVec3 cameraPosition;
  final BcfVec3 cameraTarget;
  final BcfVec3 cameraUp;
  final bool isOrthographic;
  final double fieldOfView;
  final double zoomScale;
  final List<String> selectedElementIds;
  final List<BcfPin3D> pins;
  final String? snapshotBase64;

  Map<String, dynamic> toJson() => {
        'guid': guid,
        'camera_position': cameraPosition.toJson(),
        'camera_target': cameraTarget.toJson(),
        'camera_up': cameraUp.toJson(),
        'is_orthographic': isOrthographic,
        'field_of_view': fieldOfView,
        'zoom_scale': zoomScale,
        'selected_element_ids': selectedElementIds,
        'pins': pins.map((p) => p.toJson()).toList(),
        if (snapshotBase64 != null) 'snapshot_base64': snapshotBase64,
      };

  factory BcfViewpoint.fromJson(Map<String, dynamic> json) {
    return BcfViewpoint(
      guid: json['guid'] as String? ?? UniqueKey().toString(),
      cameraPosition: BcfVec3.fromJson(
        (json['camera_position'] as Map<String, dynamic>?) ?? {},
      ),
      cameraTarget: BcfVec3.fromJson(
        (json['camera_target'] as Map<String, dynamic>?) ?? {},
      ),
      cameraUp: json['camera_up'] != null
          ? BcfVec3.fromJson(json['camera_up'] as Map<String, dynamic>)
          : const BcfVec3(0, 0, 1),
      isOrthographic: json['is_orthographic'] as bool? ?? false,
      fieldOfView: (json['field_of_view'] as num?)?.toDouble() ?? 45.0,
      zoomScale: (json['zoom_scale'] as num?)?.toDouble() ?? 1.0,
      selectedElementIds: (json['selected_element_ids'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      pins: (json['pins'] as List<dynamic>?)
              ?.map((p) => BcfPin3D.fromJson(p as Map<String, dynamic>))
              .toList() ??
          const [],
      snapshotBase64: json['snapshot_base64'] as String?,
    );
  }
}

/// A discussion comment linked to a BCF topic.
@immutable
class BcfComment {
  const BcfComment({
    required this.guid,
    required this.date,
    required this.author,
    required this.comment,
    this.replyToCommentGuid,
    this.viewpointGuid,
  });

  final String guid;
  final DateTime date;
  final String author;
  final String comment;
  final String? replyToCommentGuid;
  final String? viewpointGuid;

  Map<String, dynamic> toJson() => {
        'guid': guid,
        'date': date.toIso8601String(),
        'author': author,
        'comment': comment,
        if (replyToCommentGuid != null)
          'reply_to_comment_guid': replyToCommentGuid,
        if (viewpointGuid != null) 'viewpoint_guid': viewpointGuid,
      };

  factory BcfComment.fromJson(Map<String, dynamic> json) {
    return BcfComment(
      guid: json['guid'] as String? ?? UniqueKey().toString(),
      date: json['date'] != null
          ? DateTime.tryParse(json['date'] as String) ?? DateTime.now()
          : DateTime.now(),
      author: json['author'] as String? ?? 'Muallif',
      comment: json['comment'] as String? ?? '',
      replyToCommentGuid: json['reply_to_comment_guid'] as String?,
      viewpointGuid: json['viewpoint_guid'] as String?,
    );
  }
}

/// Complete BCF Topic (Issue, Clash, or Request) with comments and viewpoints.
@immutable
class BcfTopic {
  const BcfTopic({
    required this.guid,
    required this.index,
    required this.title,
    this.description = '',
    this.topicType = BcfTopicType.warning,
    this.topicStatus = BcfTopicStatus.open,
    this.priority = BcfTopicPriority.normal,
    required this.creationDate,
    required this.creationAuthor,
    this.assignedTo,
    this.dueDate,
    this.comments = const [],
    this.viewpoints = const [],
  });

  final String guid;
  final int index;
  final String title;
  final String description;
  final BcfTopicType topicType;
  final BcfTopicStatus topicStatus;
  final BcfTopicPriority priority;
  final DateTime creationDate;
  final String creationAuthor;
  final String? assignedTo;
  final DateTime? dueDate;
  final List<BcfComment> comments;
  final List<BcfViewpoint> viewpoints;

  BcfViewpoint? get primaryViewpoint =>
      viewpoints.isNotEmpty ? viewpoints.first : null;

  BcfTopic copyWith({
    String? title,
    String? description,
    BcfTopicType? topicType,
    BcfTopicStatus? topicStatus,
    BcfTopicPriority? priority,
    String? assignedTo,
    DateTime? dueDate,
    List<BcfComment>? comments,
    List<BcfViewpoint>? viewpoints,
  }) {
    return BcfTopic(
      guid: guid,
      index: index,
      title: title ?? this.title,
      description: description ?? this.description,
      topicType: topicType ?? this.topicType,
      topicStatus: topicStatus ?? this.topicStatus,
      priority: priority ?? this.priority,
      creationDate: creationDate,
      creationAuthor: creationAuthor,
      assignedTo: assignedTo ?? this.assignedTo,
      dueDate: dueDate ?? this.dueDate,
      comments: comments ?? this.comments,
      viewpoints: viewpoints ?? this.viewpoints,
    );
  }

  Map<String, dynamic> toJson() => {
        'guid': guid,
        'index': index,
        'title': title,
        'description': description,
        'topic_type': topicType.name,
        'topic_status': topicStatus.name,
        'priority': priority.name,
        'creation_date': creationDate.toIso8601String(),
        'creation_author': creationAuthor,
        if (assignedTo != null) 'assigned_to': assignedTo,
        if (dueDate != null) 'due_date': dueDate!.toIso8601String(),
        'comments': comments.map((c) => c.toJson()).toList(),
        'viewpoints': viewpoints.map((v) => v.toJson()).toList(),
      };

  factory BcfTopic.fromJson(Map<String, dynamic> json) {
    return BcfTopic(
      guid: json['guid'] as String? ?? UniqueKey().toString(),
      index: (json['index'] as num?)?.toInt() ?? 1,
      title: json['title'] as String? ?? 'Yangi masala',
      description: json['description'] as String? ?? '',
      topicType: BcfTopicType.values.firstWhere(
        (e) => e.name == json['topic_type'],
        orElse: () => BcfTopicType.warning,
      ),
      topicStatus: BcfTopicStatus.values.firstWhere(
        (e) => e.name == json['topic_status'],
        orElse: () => BcfTopicStatus.open,
      ),
      priority: BcfTopicPriority.values.firstWhere(
        (e) => e.name == json['priority'],
        orElse: () => BcfTopicPriority.normal,
      ),
      creationDate: json['creation_date'] != null
          ? DateTime.tryParse(json['creation_date'] as String) ?? DateTime.now()
          : DateTime.now(),
      creationAuthor: json['creation_author'] as String? ?? 'Foydalanuvchi',
      assignedTo: json['assigned_to'] as String?,
      dueDate: json['due_date'] != null
          ? DateTime.tryParse(json['due_date'] as String)
          : null,
      comments: (json['comments'] as List<dynamic>?)
              ?.map((c) => BcfComment.fromJson(c as Map<String, dynamic>))
              .toList() ??
          const [],
      viewpoints: (json['viewpoints'] as List<dynamic>?)
              ?.map((v) => BcfViewpoint.fromJson(v as Map<String, dynamic>))
              .toList() ??
          const [],
    );
  }
}
