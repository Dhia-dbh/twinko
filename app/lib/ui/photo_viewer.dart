import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/photo.dart';
import '../sources/photo_source.dart';
import 'format.dart';

class ViewerResult {
  ViewerResult({this.keepOnly, this.kept});

  /// "Keep one" mode: the photo to keep.
  final String? keepOnly;

  /// "Keep several" mode: the updated selection.
  final Set<String>? kept;
}

/// Full-screen, zoomable view of one group's photos.  Swipe between them on
/// phones; arrow buttons (and arrow keys) on desktop.
class PhotoViewer extends StatefulWidget {
  const PhotoViewer({
    super.key,
    required this.group,
    required this.source,
    required this.initial,
    required this.keepOne,
    required this.kept,
  });

  final PhotoGroup group;
  final PhotoSource source;
  final int initial;
  final bool keepOne;
  final Set<String> kept;

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  late final PageController _pages = PageController(initialPage: widget.initial);
  late int _index = widget.initial;
  late final Set<String> _kept = Set.of(widget.kept);
  final _zoom = TransformationController();

  /// While zoomed in, a drag pans the photo instead of changing page.
  bool _zoomed = false;

  static final _arrows = !(Platform.isAndroid || Platform.isIOS);

  @override
  void dispose() {
    _pages.dispose();
    _zoom.dispose();
    super.dispose();
  }

  /// Page being animated to, so quick repeated presses add up.
  int? _target;

  void _go(int delta) {
    final to = (_target ?? _index) + delta;
    if (to < 0 || to >= widget.group.photos.length) return;
    if (MediaQuery.of(context).disableAnimations) {
      _pages.jumpToPage(to);
      return;
    }
    _target = to;
    _pages.animateToPage(to, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic).whenComplete(() {
      if (_target == to) _target = null;
    });
  }

  void _close() => Navigator.of(context).maybePop();

  @override
  Widget build(BuildContext context) {
    final photos = widget.group.photos;
    final p = photos[_index];
    final size = (MediaQuery.of(context).size.longestSide * MediaQuery.of(context).devicePixelRatio).round();
    final kept = _kept.contains(p.id);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(widget.keepOne ? null : ViewerResult(kept: _kept));
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(-1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(1),
          const SingleActivator(LogicalKeyboardKey.escape): _close,
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(
              backgroundColor: Colors.black,
              foregroundColor: Colors.white,
              title: Text('${_index + 1} of ${photos.length}'),
            ),
            body: Column(
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      PageView.builder(
                        controller: _pages,
                        itemCount: photos.length,
                        physics: _zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
                        onPageChanged: (i) => setState(() {
                          _index = i;
                          _zoom.value = Matrix4.identity();
                          _zoomed = false;
                        }),
                        itemBuilder: (_, i) => InteractiveViewer(
                          transformationController: i == _index ? _zoom : null,
                          maxScale: 6,
                          onInteractionEnd: (_) {
                            final z = _zoom.value.getMaxScaleOnAxis() > 1.01;
                            if (z != _zoomed) setState(() => _zoomed = z);
                          },
                          child: Center(
                            child: Image(
                              image: widget.source.image(photos[i], size: size),
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                      ),
                      if (_arrows && _index > 0)
                        Positioned(
                          left: 16,
                          top: 0,
                          bottom: 0,
                          child: Center(
                            child: _Arrow(
                              icon: Icons.chevron_left_rounded,
                              tooltip: 'Previous (←)',
                              onPressed: () => _go(-1),
                            ),
                          ),
                        ),
                      if (_arrows && _index < photos.length - 1)
                        Positioned(
                          right: 16,
                          top: 0,
                          bottom: 0,
                          child: Center(
                            child: _Arrow(
                              icon: Icons.chevron_right_rounded,
                              tooltip: 'Next (→)',
                              onPressed: () => _go(1),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            [
                              if (p.timeReliable && p.takenAt != null) _hms(p.takenAt!),
                              if (p.width > 0) '${p.width}×${p.height}',
                              if (p.bytes > 0) formatBytes(p.bytes),
                            ].join(' · '),
                            style: const TextStyle(color: Colors.white70),
                          ),
                        ),
                        if (widget.keepOne)
                          FilledButton(
                            onPressed: () => Navigator.of(context).pop(ViewerResult(keepOnly: p.id)),
                            child: const Text('Keep this one'),
                          )
                        else
                          FilledButton.tonalIcon(
                            onPressed: () => setState(() => kept ? _kept.remove(p.id) : _kept.add(p.id)),
                            icon: Icon(kept ? Icons.check_rounded : Icons.delete_outline),
                            label: Text(kept ? 'Kept' : 'Will be deleted'),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Arrow extends StatelessWidget {
  const _Arrow({required this.icon, required this.tooltip, required this.onPressed});
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton.filled(
      onPressed: onPressed,
      tooltip: tooltip,
      iconSize: 32,
      style: IconButton.styleFrom(
        backgroundColor: Colors.black54,
        foregroundColor: Colors.white,
        hoverColor: Colors.white24,
        minimumSize: const Size(56, 56),
      ),
      icon: Icon(icon),
    );
  }
}

String _hms(DateTime d) => [d.hour, d.minute, d.second].map((x) => x.toString().padLeft(2, '0')).join(':');
