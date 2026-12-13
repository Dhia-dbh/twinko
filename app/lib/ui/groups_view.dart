import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/photo.dart';
import '../core/review_session.dart';
import '../sources/photo_source.dart';
import 'format.dart';

/// Every group of a review: the reviewed ones first, then those still to
/// review, each in review order (newest first).  Picking one pops its index.
class GroupsView extends StatefulWidget {
  const GroupsView({super.key, required this.session, required this.source});

  final ReviewSession session;
  final PhotoSource source;

  @override
  State<GroupsView> createState() => _GroupsViewState();
}

class _GroupsViewState extends State<GroupsView> {
  ScrollController? _scroll;

  static const _maxTile = 260.0, _gap = 12.0, _pad = 16.0, _headerH = 52.0, _captionH = 56.0;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = widget.session;
    final done = [for (var i = 0; i < s.groups.length; i++) if (s.isReviewed(i)) i];
    final open = [for (var i = 0; i < s.groups.length; i++) if (s.needsReview(i)) i];

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('All groups'),
            Text(
              '${formatNumber(done.length)} reviewed · ${formatNumber(open.length)} to review',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
      body: LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth - 2 * _pad;
        final cols = math.max(2, ((w + _gap) / (_maxTile + _gap)).ceil());
        final tw = (w - _gap * (cols - 1)) / cols;
        final th = tw * 3 / 4 + _captionH;
        double rows(int n) => (n / cols).ceil() * (th + _gap);

        // Open where the groups to review start, a peek of the reviewed above.
        _scroll ??= ScrollController(
          initialScrollOffset: done.isEmpty || open.isEmpty
              ? 0
              : math.min(
                  _headerH + rows(done.length) - th / 2,
                  math.max(0, 2 * _headerH + rows(done.length) + rows(open.length) + 24 - c.maxHeight),
                ),
        );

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
                  onTap: () => Navigator.of(context).pop(ids[k]),
                ),
              ),
            );

        return Scrollbar(
          controller: _scroll,
          child: CustomScrollView(
            controller: _scroll,
            slivers: [
              if (done.isNotEmpty) ...[_header(context, 'Reviewed', done.length), grid(done)],
              if (open.isNotEmpty) ...[_header(context, 'To review', open.length), grid(open)],
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ),
        );
      }),
    );
  }

  Widget _header(BuildContext context, String label, int n) {
    final theme = Theme.of(context);
    return SliverToBoxAdapter(
      child: SizedBox(
        height: _headerH,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(_pad, 0, _pad, 10),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Text('$label · ${formatNumber(n)}',
                style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
          ),
        ),
      ),
    );
  }
}

/// A group's photos side by side (the kept ones once reviewed) and a caption.
class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.session,
    required this.source,
    required this.group,
    required this.width,
    required this.onTap,
  });

  final ReviewSession session;
  final PhotoSource source;
  final int group;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = session;
    final all = s.groups[group];
    final shown = s.shown(group).photos;
    final reviewed = s.isReviewed(group);
    final current = s.index == group;
    final thumbs = shown.take(3).toList();
    // Big enough to cover a slot whatever the photo's shape.
    final size = (width * 1.34 * MediaQuery.devicePixelRatioOf(context)).round();
    final first = all.photos.first;
    final when = first.timeReliable && first.takenAt != null ? formatDate(first.takenAt!) : _reason(all.reason);

    return Card.outlined(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: current ? BorderSide(color: scheme.primary, width: 2) : BorderSide(color: scheme.outlineVariant),
      ),
      child: InkWell(
        onTap: onTap,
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
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      reviewed
                          ? 'Kept ${shown.length} of ${all.photos.length}'
                          : formatCount(all.photos.length, 'photo'),
                      style: theme.textTheme.titleSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      current ? 'Now · $when' : when,
                      style: theme.textTheme.bodySmall?.copyWith(color: current ? scheme.primary : scheme.onSurfaceVariant),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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

String _reason(GroupReason r) => switch (r) {
      GroupReason.burst => 'Taken together',
      GroupReason.lookalike => 'Look-alikes',
      GroupReason.copy => 'Copies',
    };
