import 'package:material_ui/material_ui.dart';

/// The keep button with something beside it, in one row lifted off the
/// bottom edge so a thumb reaches both: "Delete all" on the review screen,
/// the photo's details full screen.  The keep button keeps its size whatever
/// it says.
class KeepBar extends StatelessWidget {
  const KeepBar({
    super.key,
    required this.keepOne,
    required this.keepCount,
    required this.total,
    required this.busy,
    required this.onKeepAll,
    required this.onNext,
    required this.leading,
  });

  /// "Keep one" applies a tap at once, so its button only keeps everything.
  final bool keepOne;
  final int keepCount, total;
  final bool busy;
  final VoidCallback onKeepAll;
  final VoidCallback? onNext;
  final Widget leading;

  static const height = 56.0;
  static final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));

  @override
  Widget build(BuildContext context) {
    final (label, onPressed) = keepOne || keepCount == total
        ? ('Keep all $total', keepOne ? onKeepAll : onNext)
        : keepCount == 0
        ? ('Tap photos to keep', null)
        : ('Keep $keepCount of $total', onNext);
    // On a wide window the row keeps a phone's width, centred.
    return Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          child: Row(
            children: [
              Expanded(flex: 2, child: leading),
              const SizedBox(width: 12),
              Expanded(
                flex: 3,
                child: FilledButton(
                  onPressed: busy ? null : onPressed,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(height), shape: shape),
                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
