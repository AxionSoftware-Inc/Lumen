import 'package:flutter/foundation.dart';
import 'bcf_models.dart';
import 'bcf_serialization.dart';

/// Callback invoked when a BCF viewpoint restoration is requested.
typedef OnRestoreViewpointCallback = void Function(BcfViewpoint viewpoint);

/// Reactive controller managing BCF issues, communication comments,
/// spatial 3D pins, and camera viewpoint snapshots.
///
/// Fully decoupled from any concrete viewport widget or rendering engine.
class BcfCollaborationController extends ChangeNotifier {
  BcfCollaborationController({
    List<BcfTopic>? initialTopics,
    this.currentAuthor = 'Arxitektor / BIM Menedjer',
    this.onRestoreViewpoint,
  }) : _topics = List<BcfTopic>.of(initialTopics ?? []);

  final List<BcfTopic> _topics;
  String currentAuthor;
  OnRestoreViewpointCallback? onRestoreViewpoint;

  String? _selectedTopicGuid;
  BcfTopicStatus? _statusFilter;
  BcfTopicType? _typeFilter;
  String _searchQuery = '';
  bool _isPinPlacementActive = false;

  /// All topics in order.
  List<BcfTopic> get topics => List<BcfTopic>.unmodifiable(_topics);

  /// Currently selected topic ID, if any.
  String? get selectedTopicGuid => _selectedTopicGuid;

  /// Currently selected topic, or null.
  BcfTopic? get selectedTopic {
    if (_selectedTopicGuid == null) return null;
    try {
      return _topics.firstWhere((t) => t.guid == _selectedTopicGuid);
    } catch (_) {
      return null;
    }
  }

  /// Active filter criteria.
  BcfTopicStatus? get statusFilter => _statusFilter;
  BcfTopicType? get typeFilter => _typeFilter;
  String get searchQuery => _searchQuery;

  /// True if user is currently tapping the 3D model to place an issue pin.
  bool get isPinPlacementActive => _isPinPlacementActive;

  /// Filtered topics based on status, type, and search text.
  List<BcfTopic> get filteredTopics {
    return _topics.where((t) {
      if (_statusFilter != null && t.topicStatus != _statusFilter) {
        return false;
      }
      if (_typeFilter != null && t.topicType != _typeFilter) {
        return false;
      }
      if (_searchQuery.trim().isNotEmpty) {
        final query = _searchQuery.toLowerCase();
        final matchTitle = t.title.toLowerCase().contains(query);
        final matchDesc = t.description.toLowerCase().contains(query);
        final matchAuthor = t.creationAuthor.toLowerCase().contains(query);
        if (!matchTitle && !matchDesc && !matchAuthor) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  /// Total count of open issues.
  int get openIssueCount =>
      _topics.where((t) => !t.topicStatus.isClosed).length;

  /// Total count of high/critical issues.
  int get urgentIssueCount => _topics
      .where((t) =>
          !t.topicStatus.isClosed &&
          (t.priority == BcfTopicPriority.high ||
              t.priority == BcfTopicPriority.critical))
      .length;

  void setStatusFilter(BcfTopicStatus? filter) {
    if (_statusFilter == filter) return;
    _statusFilter = filter;
    notifyListeners();
  }

  void setTypeFilter(BcfTopicType? filter) {
    if (_typeFilter == filter) return;
    _typeFilter = filter;
    notifyListeners();
  }

  void setSearchQuery(String query) {
    if (_searchQuery == query) return;
    _searchQuery = query;
    notifyListeners();
  }

  void selectTopic(String? guid) {
    if (_selectedTopicGuid == guid) return;
    _selectedTopicGuid = guid;
    notifyListeners();
  }

  void startPinPlacement() {
    _isPinPlacementActive = true;
    notifyListeners();
  }

  void cancelPinPlacement() {
    _isPinPlacementActive = false;
    notifyListeners();
  }

  /// Creates and adds a new BCF Topic.
  BcfTopic createTopic({
    required String title,
    String description = '',
    BcfTopicType topicType = BcfTopicType.clash,
    BcfTopicPriority priority = BcfTopicPriority.normal,
    String? assignedTo,
    DateTime? dueDate,
    BcfViewpoint? viewpoint,
  }) {
    final nextIndex = _topics.isEmpty
        ? 1
        : _topics.map((t) => t.index).reduce((a, b) => a > b ? a : b) + 1;

    final newTopic = BcfTopic(
      guid: 'bcf_${DateTime.now().millisecondsSinceEpoch}_$nextIndex',
      index: nextIndex,
      title: title.trim().isEmpty ? 'Masala #$nextIndex' : title.trim(),
      description: description,
      topicType: topicType,
      topicStatus: BcfTopicStatus.open,
      priority: priority,
      creationDate: DateTime.now(),
      creationAuthor: currentAuthor,
      assignedTo: assignedTo,
      dueDate: dueDate,
      viewpoints: viewpoint != null ? [viewpoint] : const [],
    );

    _topics.add(newTopic);
    _selectedTopicGuid = newTopic.guid;
    _isPinPlacementActive = false;
    notifyListeners();
    return newTopic;
  }

  /// Appends a discussion comment to a topic.
  void addComment({
    required String topicGuid,
    required String commentText,
    String? author,
    String? viewpointGuid,
  }) {
    final index = _topics.indexWhere((t) => t.guid == topicGuid);
    if (index == -1 || commentText.trim().isEmpty) return;

    final existing = _topics[index];
    final newComment = BcfComment(
      guid: 'c_${DateTime.now().millisecondsSinceEpoch}',
      date: DateTime.now(),
      author: author ?? currentAuthor,
      comment: commentText.trim(),
      viewpointGuid: viewpointGuid,
    );

    final updatedComments = List<BcfComment>.of(existing.comments)..add(newComment);
    _topics[index] = existing.copyWith(comments: updatedComments);
    notifyListeners();
  }

  /// Modifies topic status (e.g. resolve, close).
  void updateStatus(String topicGuid, BcfTopicStatus status) {
    final index = _topics.indexWhere((t) => t.guid == topicGuid);
    if (index == -1) return;

    _topics[index] = _topics[index].copyWith(topicStatus: status);
    notifyListeners();
  }

  /// Quick action to mark topic resolved.
  void resolveTopic(String topicGuid) =>
      updateStatus(topicGuid, BcfTopicStatus.resolved);

  /// Quick action to mark topic closed.
  void closeTopic(String topicGuid) =>
      updateStatus(topicGuid, BcfTopicStatus.closed);

  /// Quick action to reopen topic.
  void reopenTopic(String topicGuid) =>
      updateStatus(topicGuid, BcfTopicStatus.reopened);

  /// Deletes a topic by GUID.
  void deleteTopic(String topicGuid) {
    _topics.removeWhere((t) => t.guid == topicGuid);
    if (_selectedTopicGuid == topicGuid) {
      _selectedTopicGuid = null;
    }
    notifyListeners();
  }

  /// Restores camera view and selection for the topic's primary viewpoint.
  void restoreTopicViewpoint(BcfTopic topic) {
    final vp = topic.primaryViewpoint;
    if (vp == null) return;
    onRestoreViewpoint?.call(vp);
  }

  /// Exports current issues list to standard BCF JSON.
  String exportJson() => BcfSerializationService.exportToJson(_topics);

  /// Imports topics from JSON, merging with or replacing current list.
  void importJson(String rawJson, {bool replace = false}) {
    final imported = BcfSerializationService.importFromJson(rawJson);
    if (imported.isEmpty) return;

    if (replace) {
      _topics.clear();
    }
    _topics.addAll(imported);
    notifyListeners();
  }
}
