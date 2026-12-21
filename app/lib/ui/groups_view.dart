import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/review_session.dart';
import '../engine/reviewer.dart';
import '../engine/scan_job.dart';
import '../engine/session_store.dart';
import '../sources/photo_source.dart';
import 'format.dart';
import 'place_text.dart';

/// Every group of a review: the reviewed ones first, then those still to
/// review, each in review order (newest first).  Picking one pops its index;
/// a group can also be marked for the trash whole from here.  Groups a
/// running [scan] finds join those to review.
class GroupsView extends StatefulWidget {
  const GroupsView({super.key, required this.session, required this.source, required this.store, this.scan});

  final ReviewSession session;
  final PhotoSource source;
  final SessionStore store;
  final ScanJob? scan;

  @override
  State<GroupsView> createState() => _GroupsViewState();
}

class _GroupsViewState extends State<GroupsView> {
  ReviewSession get s => widget.session;
  late final _reviewer = Reviewer(s, widget.source, widget.store);

  // Sorted once, so a card stays put when its group is deleted from here.
  late final _done = [
    for (var i = 0; i < s.groups.length; i++)
      if (s.isReviewed(i)) i,
  ];
  late final _open = [
    for (var i = 0; i < s.groups.length; i++)
      if (s.needsReview(i)) i,
  ];

  ScrollController? _scroll;

  /// Where the "To review" heading sits in the list.
  double _toReview = 0;

  /// Which way that heading is when off screen; null while on screen.
  bool? _toReviewIsUp;

  bool _busy = false;

  static const _maxTile = 260.0, _gap = 12.0, _pad = 16.0, _headerH = 52.0, _captionH = 60.0;

  late ScaffoldMessengerState _messenger;

  /// Groups listed so far; past it, the scan's new ones.
  late int _seen = s.groups.length;

  @override
  void initState() {
    super.initState();
    widget.scan?.addListener(_onScan);
  }

  void _onScan() {
    if (!mounted) return;
    setState(() {
      for (; _seen < s.groups.length; _seen++) {
        if (s.needsReview(_seen)) _open.add(_seen);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.of(context);
  }

  @override
  void dispose() {
    widget.scan?.removeListener(_onScan);
    _scroll?.dispose();
    super.dispose();
  }

  void _onScroll() {
    final c = _scroll;
    if (c == null || !c.hasClients || _open.isEmpty) return;
    final top = c.position.pixels, bottom = top + c.position.viewportDimension - _headerH;
    final up = _toReview < top - 1 ? true : (_toReview > bottom ? false : null);
    if (up != _toReviewIsUp) setState(() => _toReviewIsUp = up);
  }

  void _jumpToReview() {
    final c = _scroll!;
    c.animateTo(
      math.min(_toReview, c.position.maxScrollExtent),
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
    );
  }

  void _say(String text, {SnackBarAction? action}) {
    final m = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    final wide = MediaQuery.sizeOf(context).width > 600;
    m.showSnackBar(SnackBar(content: Text(text), action: action, width: wide ? 400 : null));
  }

  Future<void> _save() async {
    try {
      await _reviewer.save();
    } catch (e) {
      if (mounted) _say('Could not save progress: $e');
    }
  }

  /// Marks the whole group; it goes to the trash with the rest of the
  /// marked photos when the review is left or finished.
  Future<void> _trash(int group) async {
    if (_busy) return;
    final n = s.shown(group).photos.length;
    setState(() => _reviewer.decide(group, {}));
    await _save();
    if (!mounted) return;
    _say(
      '${formatCount(n, 'photo')} marked for the ${widget.source.trashName}.',
      action: SnackBarAction(label: 'Undo', onPressed: _undo),
    );
  }

  Future<void> _undo() async {
    if (_busy || !s.canUndo) return;
    setState(() => _busy = true);
    final r = await _reviewer.undo(reopen: false);
    if (r != null) await _save();
    if (!mounted) return;
    setState(() => _busy = false);
    if (r == null) _say('Could not bring the photos back. They are still in the ${widget.source.trashName}.');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // A snackbar's Undo acts on this screen, so it must not outlive it.
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _messenger.removeCurrentSnackBar();
      },
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop()},
        child: Focus(
          autofocus: true,
          child: Scaffold(
            appBar: AppBar(
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('All groups'),
                  Text(
                    '${formatNumber(s.reviewed)} reviewed · ${formatNumber(s.remaining)} to review',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: _busy ? const LinearProgressIndicator(minHeight: 2) : const SizedBox(height: 2),
              ),
            ),
            floatingActionButton: _toReviewIsUp == null
                ? null
                : FloatingActionButton.extended(
                    onPressed: _jumpToReview,
                    icon: Icon(_toReviewIsUp! ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded),
                    label: const Text('To review'),
                  ),
            body: LayoutBuilder(
              builder: (context, c) {
                final w = c.maxWidth - 2 * _pad;
                final cols = math.max(2, ((w + _gap) / (_maxTile + _gap)).ceil());
                final tw = (w - _gap * (cols - 1)) / cols;
                final th = tw * 3 / 4 + _captionH;
                double rows(int n) => (n / cols).ceil() * (th + _gap);
                _toReview = _done.isEmpty ? 0 : _headerH + rows(_done.length);

                if (_scroll == null) {
                  // Open where the groups to review start, a peek of the reviewed above.
                  final end =
                      (_done.isEmpty ? 0 : _headerH + rows(_done.length)) +
                      (_open.isEmpty ? 0 : _headerH + rows(_open.length)) +
                      24;
                  _scroll = ScrollController(
                    initialScrollOffset: _done.isEmpty || _open.isEmpty
                        ? 0
                        : math.min(_toReview - th / 2, math.max(0, end - c.maxHeight)),
                  )..addListener(_onScroll);
                  WidgetsBinding.instance.addPostFrameCallback((_) => _onScroll());
                }

                Widget grid(List<int> ids) => SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: _pad),
                  sliver: SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      mainAxisSpacing: _gap,
                      crossAxisSpacing: _gap,
                      mainAxisExtent: th,
                    ),
                    itemCount: ids.length,
                    itemBuilder: (context, k) => _GroupCard(
                      session: s,
                      source: widget.source,
                      group: ids[k],
                      width: tw,
                      onOpen: _busy ? null : () => Navigator.of(context).pop(ids[k]),
                      onTrash: _busy ? null : () => _trash(ids[k]),
                    ),
                  ),
                );

                return Scrollbar(
                  controller: _scroll,
                  child: CustomScrollView(
                    controller: _scroll,
                    slivers: [
                      if (_done.isNotEmpty) ...[_header(context, 'Reviewed'), grid(_done)],
                      if (_open.isNotEmpty) ...[_header(context, 'To review'), grid(_open)],
                      const SliverToBoxAdapter(child: SizedBox(height: 88)), // clear of the jump button
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, String label) {
    final theme = Theme.of(context);
    return SliverToBoxAdapter(
      child: SizedBox(
        height: _headerH,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(_pad, 0, _pad, 10),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Text(label, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
          ),
        ),
      ),
    );
  }
}

/// A group's photos side by side (the kept ones once reviewed), when and
/// where they were taken, and a button to trash the whole group.
class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.session,
    required this.source,
    required this.group,
    required this.width,
    required this.onOpen,
    required this.onTrash,
  });

  final ReviewSession session;
  final PhotoSource source;
  final int group;
  final double width;
  final VoidCallback? onOpen, onTrash;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = session;
    final all = s.groups[group];
    final shown = s.kept(group).photos;
    final reviewed = s.isReviewed(group);
    final current = s.index == group;
    final thumbs = shown.take(3).toList();
    // Big enough to cover a slot whatever the photo's shape.
    final size = (width * 1.34 * MediaQuery.devicePixelRatioOf(context)).round();
    final when = groupDate(all) ?? 'No date';

    return Card.outlined(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: current ? BorderSide(color: scheme.primary, width: 2) : BorderSide(color: scheme.outlineVariant),
      ),
      child: InkWell(
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 4 / 3,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (thumbs.isEmpty)
                    ColoredBox(
                      color: scheme.surfaceContainerHighest,
                      child: Icon(Icons.delete_outline, color: scheme.onSurfaceVariant),
                    )
                  else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (k, p) in thumbs.indexed) ...[
                          if (k > 0) const SizedBox(width: 2),
                          Expanded(
                            child: ColoredBox(
                              color: scheme.surfaceContainerHighest,
                              child: Image(
                                image: source.image(p, size: size),
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) =>
                                    Icon(Icons.broken_image_outlined, color: scheme.onSurfaceVariant),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  if (shown.length > thumbs.length)
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          child: Text(
                            '+${shown.length - thumbs.length}',
                            style: theme.textTheme.labelMedium?.copyWith(color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  if (reviewed)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: CircleAvatar(
                        radius: 12,
                        backgroundColor: scheme.primary,
                        child: Icon(Icons.check_rounded, size: 16, color: scheme.onPrimary),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 4, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            current ? 'Now · $when' : when,
                            style: theme.textTheme.titleSmall?.copyWith(color: current ? scheme.primary : null),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          PlaceText(
                            group: all,
                            source: source,
                            style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    if (shown.isNotEmpty)
                      IconButton(
                        onPressed: onTrash,
                        tooltip: 'Delete this group',
                        color: scheme.error,
                        icon: const Icon(Icons.delete_outline),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
