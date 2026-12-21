import 'package:material_ui/material_ui.dart';

import '../core/review_session.dart';
import '../sources/photo_source.dart';
import 'format.dart';

/// Shown once every group is decided.  Marked photos go to the trash as it
/// opens; if that was refused, they wait here for another try.
class DoneView extends StatelessWidget {
  const DoneView({
    super.key,
    required this.session,
    required this.source,
    required this.busy,
    required this.onUndo,
    required this.onBrowse,
    required this.onFlush,
    required this.onDone,
  });

  final ReviewSession session;
  final PhotoSource source;
  final bool busy;
  final VoidCallback? onUndo;
  final VoidCallback onBrowse, onFlush, onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = session;
    final groups = s.groupsTrimmed;
    final marked = s.pending.length;
    final muted = theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final trash = source.trashName;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Review done'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: busy ? const LinearProgressIndicator(minHeight: 2) : const SizedBox(height: 2),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (marked > 0) ...[
                    Text(formatBytes(s.pendingBytes), style: theme.textTheme.displayMedium),
                    const SizedBox(height: 8),
                    Text(
                      busy
                          ? 'Moving ${formatCount(marked, 'photo')} to the $trash…'
                          : '${formatCount(marked, 'photo')} marked for the $trash and still on this device.',
                      style: muted,
                    ),
                  ] else if (s.photosTrashed == 0) ...[
                    Text('Nothing deleted', style: theme.textTheme.headlineMedium),
                    const SizedBox(height: 12),
                    Text('You kept every photo.', style: muted),
                  ] else ...[
                    Text(formatBytes(s.bytesFreed), style: theme.textTheme.displayMedium),
                    const SizedBox(height: 8),
                    Text(
                      '${formatCount(s.photosTrashed, 'photo')} from ${formatCount(groups, 'group')} '
                      'moved to the $trash. Empty it to get the space back.',
                      style: muted,
                    ),
                  ],
                  const Spacer(),
                  OutlinedButton.icon(
                    onPressed: busy ? null : onBrowse,
                    icon: const Icon(Icons.grid_view_rounded),
                    label: const Text('All groups'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: busy ? null : (marked > 0 ? onFlush : onDone),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                    child: Text(marked > 0 ? 'Move to the $trash' : 'Done'),
                  ),
                  if (onUndo != null) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: busy ? null : onUndo,
                      style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                      child: const Text('Undo last group'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
