import 'package:material_ui/material_ui.dart';

import '../engine/embedder.dart';
import 'brand.dart';
import 'format.dart';
import 'tutorial.dart';

/// Where photos come from, how they are grouped, and the saved review.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.sourceTitle,
    required this.sourceDetail,
    required this.onPickFolder,
    required this.tiers,
    required this.tier,
    required this.onTier,
    required this.strictness,
    required this.onStrictness,
    required this.promptsSkipped,
    required this.onAllowPrompts,
    required this.hasReview,
    required this.onDiscard,
  });

  final String sourceTitle, sourceDetail;

  /// Null on phones, where the source is the whole gallery.  Returns the new
  /// source title and detail once a folder is picked.
  final Future<(String, String)?> Function()? onPickFolder;
  final List<ModelTier> tiers;
  final ModelTier tier;
  final ValueChanged<ModelTier> onTier;
  final double strictness;
  final ValueChanged<double> onStrictness;

  /// Android only: false while trashing still asks each time.
  final bool? promptsSkipped;
  final VoidCallback onAllowPrompts;
  final bool hasReview;

  /// Returns true once the review is discarded.
  final Future<bool> Function() onDiscard;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late var _title = widget.sourceTitle, _detail = widget.sourceDetail;
  late var _tier = widget.tier;
  late var _strictness = widget.strictness;
  late var _hasReview = widget.hasReview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    Widget header(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 8),
      child: Text(text, style: theme.textTheme.titleSmall?.copyWith(color: muted)),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              header('Photos'),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                leading: Icon(widget.onPickFolder == null ? Icons.photo_library_outlined : Icons.folder_outlined),
                title: Text(_title),
                subtitle: Text(_detail, maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: widget.onPickFolder == null ? null : const Text('Change'),
                onTap: widget.onPickFolder == null
                    ? null
                    : () async {
                        final picked = await widget.onPickFolder!();
                        if (picked != null && mounted) {
                          setState(() {
                            _title = picked.$1;
                            _detail = picked.$2;
                          });
                        }
                      },
              ),
              header('Detection'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SegmentedButton<ModelTier>(
                      showSelectedIcon: false,
                      segments: [for (final t in widget.tiers) ButtonSegment(value: t, label: Text(t.label))],
                      selected: {_tier},
                      onSelectionChanged: (v) {
                        setState(() => _tier = v.single);
                        widget.onTier(v.single);
                      },
                    ),
                    const SizedBox(height: 8),
                    Text(_tier.blurb, style: mono(12, color: muted)),
                    const SizedBox(height: 24),
                    Text('Grouping', style: theme.textTheme.bodyLarge),
                    Slider(
                      value: _strictness,
                      min: -1,
                      max: 1,
                      divisions: 4,
                      semanticFormatterCallback: (v) =>
                          v < 0 ? 'Group more eagerly' : (v > 0 ? 'Only near-identical' : 'Balanced'),
                      onChanged: (v) {
                        setState(() => _strictness = v);
                        widget.onStrictness(v);
                      },
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('More groups', style: theme.textTheme.labelMedium?.copyWith(color: muted)),
                        Text('Near-identical', style: theme.textTheme.labelMedium?.copyWith(color: muted)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text('Applies to the next scan.', style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                  ],
                ),
              ),
              header('Help'),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                leading: const TwinkoMark(size: 24),
                title: const Text('How TwinKO works'),
                subtitle: const Text('A one-minute tour with Ko'),
                onTap: () => Tutorial.show(context),
              ),
              header('Display'),
              ValueListenableBuilder<bool>(
                valueListenable: Clock.use24h,
                builder: (_, on, _) => SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                  secondary: const Icon(Icons.schedule),
                  title: const Text('24-hour time'),
                  subtitle: Text(on ? 'Times show as 16:06' : 'Times show as 4:06 PM'),
                  value: on,
                  onChanged: Clock.set,
                ),
              ),
              if (widget.promptsSkipped == false) ...[
                header('Trash'),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                  leading: const Icon(Icons.delete_outline),
                  title: const Text('Skip trash confirmations'),
                  subtitle: const Text('Allow media management so trashing a group does not ask each time.'),
                  trailing: const Text('Allow'),
                  onTap: widget.onAllowPrompts,
                ),
              ],
              if (_hasReview) ...[
                header('Review'),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                  leading: Icon(Icons.restart_alt, color: theme.colorScheme.error),
                  title: Text('Discard review', style: TextStyle(color: theme.colorScheme.error)),
                  subtitle: const Text('Forget your choices. Photos already trashed stay in the trash.'),
                  onTap: () async {
                    if (await widget.onDiscard() && mounted) setState(() => _hasReview = false);
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
