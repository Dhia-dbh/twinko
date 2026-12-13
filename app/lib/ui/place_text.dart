import 'package:material_ui/material_ui.dart';

import '../core/photo.dart';
import '../engine/places.dart';
import '../sources/photo_source.dart';

/// [leading] followed by where [group] was taken, once that is known.
class PlaceText extends StatelessWidget {
  const PlaceText({super.key, required this.group, required this.source, this.leading, this.style, this.textAlign});

  final PhotoGroup group;
  final PhotoSource source;
  final String? leading;
  final TextStyle? style;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    future: Places.of(group, source),
    builder: (_, snap) => Text(
      [?leading, ?snap.data].join(' · '),
      style: style,
      textAlign: textAlign,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}
