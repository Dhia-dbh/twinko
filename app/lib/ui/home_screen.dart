import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/review_session.dart';
import '../engine/embedder.dart';
import '../engine/scanner.dart';
import '../engine/session_store.dart';
import '../sources/folder_source.dart';
import '../sources/gallery_source.dart';
import '../sources/photo_source.dart';
import 'format.dart';
import 'groups_view.dart';
import 'review_screen.dart';

bool get _isMobile => Platform.isAndroid || Platform.isIOS;

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.folder});

  /// Folder given on the command line; overrides the remembered one.
  final String? folder;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  Map<ModelTier, ModelSpec>? _specs;
  ModelTier _tier = _isMobile ? ModelTier.mobile : ModelTier.balanced;
  double _strictness = 0;
  String? _folder;

  Scanner? _scanner;
  ScanProgress? _progress;

  /// Outcome of the last scan or deletion, shown under the button.
  String? _message;
  bool _needsPermission = false;

  /// A review left unfinished for the current source.
  ReviewSession? _saved;

  /// Android: trashing a group asks for confirmation until the user allows
  /// media management.  Null while unknown or not applicable.
  bool? _promptsSkipped;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the media-management settings page.
    if (state == AppLifecycleState.resumed && _promptsSkipped == false) _checkPrompts();
  }

  Future<void> _checkPrompts() async {
    if (!Platform.isAndroid) return;
    final ok = await GallerySource.canSkipPrompts();
    if (mounted) setState(() => _promptsSkipped = ok);
  }

  Future<void> _allowSkipPrompts() async {
    // No such setting before Android 12: stop offering it.
    if (!await GallerySource.askToSkipPrompts() && mounted) setState(() => _promptsSkipped = null);
  }

  /// The source the next scan or review uses, or null without a folder.
  PhotoSource? get _source => _isMobile ? GallerySource() : (_folder == null ? null : FolderSource(_folder!));

  Future<void> _loadSaved() async {
    final src = _source;
    ReviewSession? saved;
    if (src != null) {
      final store = await SessionStore.open(src.key);
      saved = await store.load();
    }
    if (mounted) setState(() => _saved = saved);
  }

  Future<void> _load() async {
    final specs = await ModelSpec.loadAll();
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _specs = specs;
      final t = ModelTier.values.asNameMap()[prefs.getString('tier')];
      if (t != null && _tiers.contains(t)) _tier = t;
      _strictness = prefs.getDouble('strictness') ?? 0;
      final f = widget.folder ?? prefs.getString('folder');
      if (f != null && Directory(f).existsSync()) _folder = f;
    });
    await _loadSaved();
    await _checkPrompts();
  }

  List<ModelTier> get _tiers => [
        for (final t in ModelTier.values)
          if (_specs?[t] != null && (t != ModelTier.accurate || !_isMobile)) t,
      ];

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('tier', _tier.name);
    await prefs.setDouble('strictness', _strictness);
    if (_folder != null) await prefs.setString('folder', _folder!);
  }

  Future<void> _pickFolder() async {
    final dir = await getDirectoryPath(confirmButtonText: 'Scan this folder', initialDirectory: _folder);
    if (dir == null) return;
    setState(() => _folder = dir);
    _save();
    await _loadSaved();
  }

  Future<bool> _ensureAccess() async {
    if (!_isMobile) return true;
    final ok = await GallerySource.requestAccess();
    if (mounted) setState(() => _needsPermission = !ok);
    return ok;
  }

  /// Reopens the saved review at group [at] (else where it was left),
  /// dropping photos deleted elsewhere since from the groups still to review.
  Future<void> _continue({int? at}) async {
    final s = _saved;
    final source = _source;
    if (s == null || source == null || !await _ensureAccess()) return;
    setState(() => _progress = const ScanProgress('Reopening review'));
    try {
      final open = [for (var i = 0; i < s.groups.length; i++) if (!s.isReviewed(i)) s.groups[i]];
      final shown = (await source.present([for (final g in open) ...g.photos])).toSet();
      for (final g in open) {
        g.photos.retainWhere(shown.contains);
      }
      if (at != null) s.index = at;
      s.settle();
      final store = await SessionStore.open(source.key);
      if (!mounted) return;
      setState(() => _progress = null);
      await _review(source, s, store);
    } catch (e) {
      if (mounted) {
        setState(() {
          _progress = null;
          _message = 'Could not reopen the review: $e';
        });
      }
    }
  }

  Future<void> _browse() async {
    final s = _saved, source = _source;
    if (s == null || source == null) return;
    final store = await SessionStore.open(source.key);
    if (!mounted) return;
    final i = await Navigator.of(context).push<int>(
      MaterialPageRoute(builder: (_) => GroupsView(session: s, source: source, store: store)),
    );
    if (!mounted) return;
    setState(() {}); // groups may have been deleted there
    if (i != null) await _continue(at: i);
  }

  Future<void> _discard() async {
    final src = _source;
    if (src == null) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Discard this review?'),
        content: Text('Your choices are forgotten. Photos already in the ${src.trashName} stay there.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop(false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.of(c).pop(true),
            style: TextButton.styleFrom(foregroundColor: Theme.of(c).colorScheme.error),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await (await SessionStore.open(src.key)).clear();
    if (mounted) setState(() => _saved = null);
  }

  Future<void> _scan() async {
    setState(() {
      _message = null;
      _needsPermission = false;
    });
    if (!await _ensureAccess()) return;
    if (_source == null) await _pickFolder();
    final source = _source;
    if (source == null) return;
    _save();

    final spec = _specs![_tier]!;
    try {
      if (!await spec.isAvailable()) {
        setState(() => _progress = const ScanProgress('Downloading model'));
        await spec.download((f) => setState(() => _progress = ScanProgress('Downloading model', (f * 100).round(), 100)));
      }
      final scanner = _scanner = Scanner(source, spec, strictness: _strictness);
      final result = await scanner.run((p) {
        if (mounted) setState(() => _progress = p);
      });
      if (!mounted) return;
      setState(() {
        _scanner = null;
        _progress = null;
        final unread = result.unreadable > 0 ? ' ${formatCount(result.unreadable, 'photo')} could not be read.' : '';
        _message = result.groups.isEmpty
            ? 'No look-alikes among ${formatCount(result.scanned, 'photo')}.$unread'
            : (unread.isEmpty ? null : unread.trim());
      });
      if (result.groups.isNotEmpty) {
        final session = ReviewSession(result.groups);
        final store = await SessionStore.open(source.key);
        await store.start(session);
        if (mounted) await _review(source, session, store);
      }
    } on ScanCancelled {
      setState(() {
        _scanner = null;
        _progress = null;
      });
    } catch (e) {
      setState(() {
        _scanner = null;
        _progress = null;
        _message = 'Scan failed: $e';
      });
    }
  }

  Future<void> _review(PhotoSource source, ReviewSession session, SessionStore store) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => ReviewScreen(session: session, source: source, store: store),
    ));
    if (!mounted) return;
    final freed = session.bytesFreed;
    setState(() => _message = session.isDone
        ? (freed > 0 ? 'Moved ${formatBytes(freed)} of photos to the ${source.trashName}. Empty it to get the space back.' : null)
        : 'Progress saved. Continue whenever you like.');
    await _loadSaved();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scanning = _progress != null;
    return Scaffold(
      appBar: AppBar(title: const Text('TwinKO')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
              children: [
                Text('Keep the best shot.\nTrash the rest.', style: theme.textTheme.headlineMedium),
                const SizedBox(height: 12),
                Text(
                  'TwinKO finds photos of the same moment, including copies in backups, '
                  'and lets you choose what stays. Nothing leaves this device.',
                  style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 32),
                _SectionLabel('Photos'),
                _isMobile
                    ? const ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.photo_library_outlined),
                        title: Text('Phone gallery'),
                        subtitle: Text('All photos on this device'),
                      )
                    : ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.folder_outlined),
                        title: Text(_folder == null ? 'No folder chosen' : FolderSource(_folder!).title),
                        subtitle: Text(
                          _folder == null ? 'Pick a backup or photo folder' : '$_folder · includes subfolders',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: TextButton(onPressed: scanning ? null : _pickFolder, child: Text(_folder == null ? 'Choose' : 'Change')),
                      ),
                if (_promptsSkipped == false)
                  _Hint(
                    text: 'Photos go to the trash as you choose. Allow media management to skip the confirmation each time.',
                    action: 'Allow',
                    onPressed: _allowSkipPrompts,
                  ),
                const SizedBox(height: 24),
                _SectionLabel('Detection'),
                const SizedBox(height: 8),
                if (_specs != null)
                  SegmentedButton<ModelTier>(
                    showSelectedIcon: false,
                    segments: [for (final t in _tiers) ButtonSegment(value: t, label: Text(t.label))],
                    selected: {_tier},
                    onSelectionChanged: scanning ? null : (s) => setState(() => _tier = s.single),
                  ),
                const SizedBox(height: 8),
                Text(_tier.blurb, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Text('More groups', style: theme.textTheme.labelMedium),
                    Expanded(
                      child: Slider(
                        value: _strictness,
                        min: -1,
                        max: 1,
                        divisions: 4,
                        semanticFormatterCallback: (v) => v < 0 ? 'Group more eagerly' : (v > 0 ? 'Only near-identical' : 'Balanced'),
                        onChanged: scanning ? null : (v) => setState(() => _strictness = v),
                      ),
                    ),
                    Text('Near-identical', style: theme.textTheme.labelMedium),
                  ],
                ),
                const SizedBox(height: 32),
                if (scanning)
                  _ScanStatus(progress: _progress!, onCancel: _scanner == null ? null : () => _scanner?.cancel())
                else ...[
                  if (_saved != null) ...[
                    _SavedReview(session: _saved!, onContinue: _continue, onBrowse: _browse, onDiscard: _discard),
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      onPressed: _specs == null ? null : _scan,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Scan again'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    ),
                  ] else
                    FilledButton.icon(
                      onPressed: _specs == null ? null : _scan,
                      icon: const Icon(Icons.auto_awesome_motion_outlined),
                      label: const Text('Find similar photos'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                    ),
                ],
                if (_needsPermission) ...[
                  const SizedBox(height: 16),
                  Text('TwinKO needs access to your photos to find look-alikes.', style: theme.textTheme.bodyMedium),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(onPressed: PhotoManager.openSetting, child: const Text('Open settings')),
                  ),
                ],
                if (_message != null) ...[
                  const SizedBox(height: 16),
                  Text(_message!, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(text, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary));
  }
}

class _SavedReview extends StatelessWidget {
  const _SavedReview({required this.session, required this.onContinue, required this.onBrowse, required this.onDiscard});
  final ReviewSession session;
  final VoidCallback onContinue, onBrowse, onDiscard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = session;
    return Card.outlined(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.isDone ? 'Review finished' : 'Review in progress', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '${s.isDone ? '${formatCount(s.reviewed, 'group')} reviewed' : '${formatCount(s.remaining, 'group')} left of ${formatNumber(s.groups.length)}'}'
              '${s.bytesFreed > 0 ? ' · ${formatBytes(s.bytesFreed)} freed' : ''}',
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                if (!s.isDone) ...[
                  FilledButton(onPressed: onContinue, child: const Text('Continue')),
                  const SizedBox(width: 8),
                ],
                TextButton.icon(
                  onPressed: onBrowse,
                  icon: const Icon(Icons.grid_view_rounded),
                  label: const Text('All groups'),
                ),
                const Spacer(),
                IconButton(
                  onPressed: onDiscard,
                  tooltip: 'Discard progress',
                  color: theme.colorScheme.error,
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.text, required this.action, required this.onPressed});
  final String text, action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(text, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ),
        TextButton(onPressed: onPressed, child: Text(action)),
      ],
    );
  }
}

class _ScanStatus extends StatelessWidget {
  const _ScanStatus({required this.progress, required this.onCancel});
  final ScanProgress progress;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = progress;
    final detail = p.total > 0
        ? (p.stage == 'Downloading model' ? '${p.done}%' : '${formatCount(p.done, 'photo')} of ${formatCount(p.total, 'photo')}'.replaceFirst(' photos of', ' of'))
        : (p.done > 0 ? formatCount(p.done, 'photo') : '');
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(p.stage, style: theme.textTheme.titleMedium)),
              if (onCancel != null) TextButton(onPressed: onCancel, child: const Text('Cancel')),
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: p.fraction, borderRadius: BorderRadius.circular(4)),
          const SizedBox(height: 8),
          Text(detail, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}
