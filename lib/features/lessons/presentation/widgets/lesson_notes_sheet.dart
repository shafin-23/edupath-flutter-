import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../data/lesson_models.dart';
import '../lesson_providers.dart';

/// Displays and manages offline-first study notes pinned to lesson timestamps.
class LessonNotesSection extends ConsumerStatefulWidget {
  const LessonNotesSection({
    super.key,
    required this.lessonId,
    required this.currentPlaybackSeconds,
    this.onSeekToTimestamp,
  });

  final String lessonId;
  final int Function() currentPlaybackSeconds;
  final ValueChanged<int>? onSeekToTimestamp;

  @override
  ConsumerState<LessonNotesSection> createState() => _LessonNotesSectionState();
}

class _LessonNotesSectionState extends ConsumerState<LessonNotesSection> {
  final _noteController = TextEditingController();
  bool _pinTimestamp = true;
  bool _saving = false;

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _addNote() async {
    final text = _noteController.text.trim();
    if (text.isEmpty || _saving) return;

    setState(() => _saving = true);
    try {
      final atSeconds =
          _pinTimestamp ? widget.currentPlaybackSeconds() : null;
      await ref.read(lessonRepositoryProvider).saveNote(
            lessonId: widget.lessonId,
            body: text,
            atSeconds: atSeconds,
          );
      _noteController.clear();
      ref.read(syncControllerProvider.notifier).scheduleSync();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deleteNote(StudyNote note) async {
    await ref.read(lessonRepositoryProvider).deleteNote(note.id);
    ref.read(syncControllerProvider.notifier).scheduleSync();
  }

  @override
  Widget build(BuildContext context) {
    final notesAsync = ref.watch(lessonNotesProvider(widget.lessonId));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Study Notes',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: AppTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Notes save locally right away and sync when online.',
          style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _noteController,
                minLines: 1,
                maxLines: 3,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _addNote(),
                decoration: const InputDecoration(
                  hintText: 'Jot down a key concept or formula...',
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _saving ? null : _addNote,
              style: FilledButton.styleFrom(
                minimumSize: const Size(52, 52),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              child: const Icon(Icons.add_rounded),
            ),
          ],
        ),
        if (widget.onSeekToTimestamp != null)
          CheckboxListTile(
            value: _pinTimestamp,
            onChanged: (v) => setState(() => _pinTimestamp = v ?? true),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
            title: const Text(
              'Pin note to current video timestamp',
              style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            ),
          ),
        const SizedBox(height: 8),
        notesAsync.when(
          skipLoadingOnReload: true,
          skipLoadingOnRefresh: true,
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (err, _) => Text(
            err.toString(),
            style: const TextStyle(color: AppTheme.danger),
          ),
          data: (notes) {
            if (notes.isEmpty) {
              return Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.border),
                ),
                child: const Text(
                  'No notes for this lesson yet.',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
              );
            }

            return Column(
              children: [
                for (final note in notes) ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (note.formattedTimestamp != null) ...[
                            InkWell(
                              onTap: widget.onSeekToTimestamp != null
                                  ? () => widget.onSeekToTimestamp!(
                                        note.atSeconds!,
                                      )
                                  : null,
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.primary.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  note.formattedTimestamp!,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.primary,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: Text(
                              note.body,
                              style: const TextStyle(
                                fontSize: 14,
                                color: AppTheme.textPrimary,
                                height: 1.4,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => _deleteNote(note),
                            visualDensity: VisualDensity.compact,
                            tooltip: 'Delete note',
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 19,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}
