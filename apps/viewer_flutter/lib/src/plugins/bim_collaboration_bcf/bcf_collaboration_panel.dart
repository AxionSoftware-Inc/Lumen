import 'package:flutter/material.dart';
import 'bcf_models.dart';
import 'bcf_collaboration_controller.dart';

/// Modal dialog or sidebar panel for managing BIM issues, clashing,
/// and coordination comments via BCF standard.
class BcfCollaborationPanel extends StatefulWidget {
  const BcfCollaborationPanel({
    super.key,
    required this.controller,
    this.onClose,
    this.onCaptureCurrentViewpoint,
  });

  final BcfCollaborationController controller;
  final VoidCallback? onClose;

  /// Optional hook to capture the current active camera viewpoint from the app.
  final BcfViewpoint Function()? onCaptureCurrentViewpoint;

  @override
  State<BcfCollaborationPanel> createState() => _BcfCollaborationPanelState();
}

class _BcfCollaborationPanelState extends State<BcfCollaborationPanel> {
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _commentCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    _commentCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final selected = widget.controller.selectedTopic;
        return Container(
          width: 420,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: const BorderRadius.horizontal(left: Radius.circular(16)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.18),
                blurRadius: 16,
                offset: const Offset(-4, 0),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(context),
              Expanded(
                child: selected != null
                    ? _buildTopicDetail(context, selected)
                    : _buildTopicsList(context),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    final openCount = widget.controller.openIssueCount;
    final urgentCount = widget.controller.urgentIssueCount;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.5),
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant.withOpacity(0.4),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.forum_outlined,
                  color: theme.colorScheme.primary, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'BIM Muammolar & Izohlar (BCF)',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              if (widget.onClose != null)
                IconButton(
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: widget.onClose,
                  tooltip: 'Yopish',
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              _buildCounterBadge(
                label: 'Ochiq: $openCount',
                color: Colors.orange.shade800,
                bgColor: Colors.orange.shade50,
              ),
              const SizedBox(width: 8),
              if (urgentCount > 0)
                _buildCounterBadge(
                  label: 'Kritik: $urgentCount',
                  color: Colors.red.shade800,
                  bgColor: Colors.red.shade50,
                ),
              const Spacer(),
              ElevatedButton.icon(
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Yangi'),
                style: ElevatedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: () => _showCreateTopicDialog(context),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCounterBadge({
    required String label,
    required Color color,
    required Color bgColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildTopicsList(BuildContext context) {
    final list = widget.controller.filteredTopics;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'Izlash...',
              prefixIcon: const Icon(Icons.search, size: 20),
              isDense: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onChanged: widget.controller.setSearchQuery,
          ),
        ),
        _buildFilterBar(),
        const Divider(height: 1),
        Expanded(
          child: list.isEmpty
              ? const Center(
                  child: Text(
                    'Hech qanday masala topilmadi',
                    style: TextStyle(color: Colors.grey),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final topic = list[i];
                    return _buildTopicCard(topic);
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildFilterBar() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          ChoiceChip(
            label: const Text('Barchasi'),
            selected: widget.controller.statusFilter == null,
            onSelected: (_) => widget.controller.setStatusFilter(null),
          ),
          const SizedBox(width: 6),
          ChoiceChip(
            label: const Text('Ochiq'),
            selected: widget.controller.statusFilter == BcfTopicStatus.open,
            onSelected: (_) =>
                widget.controller.setStatusFilter(BcfTopicStatus.open),
          ),
          const SizedBox(width: 6),
          ChoiceChip(
            label: const Text('Hal qilingan'),
            selected: widget.controller.statusFilter == BcfTopicStatus.resolved,
            onSelected: (_) =>
                widget.controller.setStatusFilter(BcfTopicStatus.resolved),
          ),
        ],
      ),
    );
  }

  Widget _buildTopicCard(BcfTopic topic) {
    final hasVp = topic.viewpoints.isNotEmpty;

    return InkWell(
      onTap: () => widget.controller.selectTopic(topic.guid),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: Colors.grey.withOpacity(0.25)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.blueGrey.shade100,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '#${topic.index}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 11,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    topic.title,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                _buildStatusPill(topic.topicStatus),
              ],
            ),
            if (topic.description.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                topic.description,
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.grey.shade700,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  topic.topicType.labelUz,
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                ),
                const Spacer(),
                if (hasVp)
                  IconButton(
                    icon: const Icon(Icons.videocam_outlined, size: 18),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    tooltip: 'Kamera burchagiga o\'tish',
                    onPressed: () =>
                        widget.controller.restoreTopicViewpoint(topic),
                  ),
                const SizedBox(width: 8),
                Icon(Icons.comment_outlined,
                    size: 14, color: Colors.grey.shade600),
                const SizedBox(width: 4),
                Text(
                  '${topic.comments.length}',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusPill(BcfTopicStatus status) {
    Color bg;
    Color fg;
    switch (status) {
      case BcfTopicStatus.open:
      case BcfTopicStatus.reopened:
        bg = Colors.amber.shade100;
        fg = Colors.amber.shade900;
        break;
      case BcfTopicStatus.inProgress:
        bg = Colors.blue.shade100;
        fg = Colors.blue.shade900;
        break;
      case BcfTopicStatus.resolved:
        bg = Colors.green.shade100;
        fg = Colors.green.shade900;
        break;
      case BcfTopicStatus.closed:
        bg = Colors.grey.shade200;
        fg = Colors.grey.shade800;
        break;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        status.labelUz,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: fg),
      ),
    );
  }

  Widget _buildTopicDetail(BuildContext context, BcfTopic topic) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          color: Colors.grey.withOpacity(0.08),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back, size: 20),
                onPressed: () => widget.controller.selectTopic(null),
                tooltip: 'Ro\'yxatga qaytish',
              ),
              Expanded(
                child: Text(
                  '#${topic.index}: ${topic.title}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (topic.viewpoints.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.videocam, size: 20),
                  tooltip: 'Kamera burchagini tiklash',
                  onPressed: () =>
                      widget.controller.restoreTopicViewpoint(topic),
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                children: [
                  _buildStatusPill(topic.topicStatus),
                  const SizedBox(width: 8),
                  Text('Ustuvorlik: ${topic.priority.labelUz}',
                      style: const TextStyle(fontSize: 12)),
                ],
              ),
              const SizedBox(height: 12),
              if (topic.description.isNotEmpty) ...[
                Text(
                  topic.description,
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 16),
              ],
              Row(
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.check_circle_outline, size: 16),
                    label: const Text('Hal qilindi'),
                    onPressed: () =>
                        widget.controller.resolveTopic(topic.guid),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.close, size: 16),
                    label: const Text('Yopish'),
                    onPressed: () => widget.controller.closeTopic(topic.guid),
                  ),
                ],
              ),
              const Divider(height: 24),
              const Text(
                'Izohlar va Muloqot:',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 8),
              if (topic.comments.isEmpty)
                const Text(
                  'Hozircha izohlar yo\'q',
                  style: TextStyle(color: Colors.grey, fontSize: 12),
                )
              else
                ...topic.comments.map((c) => _buildCommentTile(c)),
            ],
          ),
        ),
        _buildCommentInput(topic),
      ],
    );
  }

  Widget _buildCommentTile(BcfComment comment) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.grey.withOpacity(0.06),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                comment.author,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 11,
                ),
              ),
              const Spacer(),
              Text(
                '${comment.date.hour}:${comment.date.minute.toString().padLeft(2, '0')}',
                style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(comment.comment, style: const TextStyle(fontSize: 12)),
        ],
      ),
    );
  }

  Widget _buildCommentInput(BcfTopic topic) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: Colors.grey.withOpacity(0.2))),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _commentCtrl,
              decoration: const InputDecoration(
                hintText: 'Izoh yozing...',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(Icons.send),
            onPressed: () {
              if (_commentCtrl.text.trim().isNotEmpty) {
                widget.controller.addComment(
                  topicGuid: topic.guid,
                  commentText: _commentCtrl.text.trim(),
                );
                _commentCtrl.clear();
              }
            },
          ),
        ],
      ),
    );
  }

  void _showCreateTopicDialog(BuildContext context) {
    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    BcfTopicType selectedType = BcfTopicType.clash;
    BcfTopicPriority selectedPriority = BcfTopicPriority.normal;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: const Text('Yangi BCF Masala yaratish'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Masala sarlavhasi *',
                        hintText: 'Masalan: Truba va devor to\'qnashuvi',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: descCtrl,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Tavsif / Ko\'rsatma',
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<BcfTopicType>(
                      value: selectedType,
                      decoration: const InputDecoration(labelText: 'Turi'),
                      items: BcfTopicType.values.map((t) {
                        return DropdownMenuItem(
                          value: t,
                          child: Text(t.labelUz),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() => selectedType = val);
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<BcfTopicPriority>(
                      value: selectedPriority,
                      decoration:
                          const InputDecoration(labelText: 'Ustuvorlik'),
                      items: BcfTopicPriority.values.map((p) {
                        return DropdownMenuItem(
                          value: p,
                          child: Text(p.labelUz),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() => selectedPriority = val);
                        }
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Bekor qilish'),
                ),
                ElevatedButton(
                  onPressed: () {
                    final vp = widget.onCaptureCurrentViewpoint?.call();
                    widget.controller.createTopic(
                      title: titleCtrl.text,
                      description: descCtrl.text,
                      topicType: selectedType,
                      priority: selectedPriority,
                      viewpoint: vp,
                    );
                    Navigator.of(ctx).pop();
                  },
                  child: const Text('Yaratish'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
