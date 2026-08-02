import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../theme.dart';
import '../widgets/common.dart';

class TasksScreen extends StatefulWidget {
  const TasksScreen({super.key});

  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen> {
  List<TaskItem> _tasks = [];
  bool _loading = true;
  String? _error;
  String? _busyId;
  bool _showDone = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final api = context.read<ApiClient>();
      final json = await api.get('/tasks') as List;
      if (!mounted) return;
      setState(() {
        _tasks = json
            .map((t) => TaskItem.fromJson(t as Map<String, dynamic>))
            .toList();
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  /// Staff may only flip their own task's done flag — the API enforces it too.
  Future<void> _toggle(TaskItem task) async {
    setState(() => _busyId = task.id);
    try {
      final api = context.read<ApiClient>();
      await api.patch('/tasks/${task.id}', body: {'isDone': !task.isDone});
      await _load();
    } on ApiException catch (e) {
      if (mounted) await showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = _tasks.where((t) => !t.isDone).toList();
    final done = _tasks.where((t) => t.isDone).toList();
    final visible = _showDone ? done : open;
    final dateFmt = DateFormat('d MMM');

    return Scaffold(
      appBar: AppBar(
        title: const Text('My tasks'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text('Open (${open.length})')),
                ButtonSegment(value: true, label: Text('Done (${done.length})')),
              ],
              selected: {_showDone},
              onSelectionChanged: (s) => setState(() => _showDone = s.first),
              style: SegmentedButton.styleFrom(
                backgroundColor: AppColors.surface,
                foregroundColor: AppColors.inkSoft,
                selectedBackgroundColor: AppColors.accentSoft,
                selectedForegroundColor: AppColors.accent,
                side: const BorderSide(color: AppColors.line),
              ),
            ),
          ),
        ),
      ),
      body: RefreshIndicator(
        color: AppColors.accent,
        onRefresh: _load,
        child: _loading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.accent))
            : _error != null
                ? ListView(children: [
                    const SizedBox(height: 40),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: ErrorNote(_error!, onRetry: _load),
                    ),
                  ])
                : visible.isEmpty
                    ? ListView(children: [
                        const SizedBox(height: 60),
                        EmptyState(
                          icon: _showDone
                              ? Icons.check_circle_outline
                              : Icons.task_alt,
                          title: _showDone
                              ? 'Nothing completed yet'
                              : 'No open tasks',
                          hint: _showDone
                              ? null
                              : 'Tasks assigned to you by an administrator appear here.',
                        ),
                      ])
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        itemCount: visible.length,
                        separatorBuilder: (_, _) =>
                            const Divider(height: 1, indent: 56),
                        itemBuilder: (context, i) {
                          final t = visible[i];
                          return ListTile(
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 16),
                            leading: _busyId == t.id
                                ? const SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2))
                                : Checkbox(
                                    value: t.isDone,
                                    activeColor: AppColors.accent,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    onChanged: (_) => _toggle(t),
                                  ),
                            title: Text(
                              t.name,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 15,
                                color: t.isDone
                                    ? AppColors.inkFaint
                                    : AppColors.ink,
                                decoration: t.isDone
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                            subtitle: (t.description != null || t.dueDate != null)
                                ? Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (t.description != null)
                                          Text(
                                            t.description!,
                                            style: const TextStyle(
                                                fontSize: 13,
                                                color: AppColors.inkSoft),
                                          ),
                                        if (t.dueDate != null)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 3),
                                            child: Text(
                                              'Due ${dateFmt.format(t.dueDate!)}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: t.isOverdue
                                                    ? AppColors.danger
                                                    : AppColors.inkFaint,
                                                fontWeight: t.isOverdue
                                                    ? FontWeight.w600
                                                    : null,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  )
                                : null,
                            trailing: t.isOverdue
                                ? const StatusPill('Overdue', tone: ChipTone.danger)
                                : null,
                            onTap: () => _toggle(t),
                          );
                        },
                      ),
      ),
    );
  }
}
