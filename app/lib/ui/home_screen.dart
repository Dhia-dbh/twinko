import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/photo.dart';
import '../core/review_session.dart';
import '../engine/embedder.dart';
import '../engine/reviewer.dart';
import '../engine/scan_job.dart';
import '../engine/scanner.dart';
import '../engine/session_store.dart';
import '../sources/folder_source.dart';
import '../sources/gallery_source.dart';
import '../sources/photo_source.dart';
import 'brand.dart';
import 'contact_strip.dart';
import 'format.dart';
import 'groups_view.dart';
import 'review_screen.dart';
import 'settings_screen.dart';
import 'tutorial.dart';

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

  /// The scan running, if any.  It feeds [_saved] while it runs.
  ScanJob? _job;

  /// Something other than a scan keeping the home screen busy.
  ScanProgress? _working;

  bool get _scanning => _job?.running ?? false;
  ScanProgress? get _progress => _job?.progress ?? _working;

  /// Outcome of the last scan or deletion, shown under the button.
  String? _message;
  bool _needsPermission = false;

  /// A review left unfinished for the current source, and where it is kept.
  ReviewSession? _saved;
  SessionStore? _store;

  /// Android: trashing a group asks for confirmation until the user allows
  /// media management.  Null while unknown or not applicable.
  bool? _promptsSkipped;

  /// The albums (phones) or subfolders (desktop) to scan one at a time, and
  /// the one picked (null for every photo).  On phones, albums stay null
  /// until photo access is granted.
  List<Album>? _albums;
  int _allCount = 0;
  Album? _album;

  /// The gallery source in use, kept so the photos it has looked up stay
  /// known to it.
  GallerySource? _gallery;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    // Ko shows newcomers around, once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Tutorial.showOnce(context);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _job?.removeListener(_onJob);
    super.dispose();
  }

  /// Opens the review by itself once the scan has found enough to start.
  bool _openWhenReady = false;

  void _onJob() {
    if (!mounted) return;
    setState(() {});
    final job = _job;
    if (!_openWhenReady || job == null || !job.ready) return;
    _openWhenReady = false;
    // Only from the home screen: never over settings or the group browser.
    if (ModalRoute.of(context)?.isCurrent == true && _working == null && identical(_saved, job.session)) {
      _continue();
    }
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
  PhotoSource? get _source {
    if (!_isMobile) return _folder == null ? null : FolderSource(_folder!, album: _album);
    final g = _gallery;
    if (g != null && g.album?.id == _album?.id) return g;
    return _gallery = GallerySource(album: _album);
  }

  Future<void> _loadAlbums() async {
    try {
      final List<Album> albums;
      final int all;
      if (_isMobile) {
        albums = await GallerySource.albums();
        all = await GallerySource.totalCount();
      } else {
        final folder = _folder;
        if (folder == null) return;
        (albums, all) = await FolderSource.albums(folder);
        if (folder != _folder) return; // another folder was picked meanwhile
      }
      if (!mounted) return;
      setState(() {
        _albums = albums;
        _allCount = all;
        // Refresh the count of the album picked, or fall back to every photo
        // when it is gone.
        if (_album != null) _album = albums.where((a) => a.id == _album!.id).firstOrNull;
      });
      await _loadSaved();
    } catch (_) {}
  }

  Future<void> _pickAlbum(Album? a) async {
    if (_progress != null || a?.id == _album?.id) return;
    setState(() {
      _album = a;
      _message = null;
    });
    final prefs = await SharedPreferences.getInstance();
    if (a == null) {
      await prefs.remove('album');
    } else {
      await prefs.setString('album', jsonEncode({'id': a.id, 'name': a.name}));
    }
    await _loadSaved();
  }

  Future<void> _loadSaved() async {
    final src = _source;
    ReviewSession? saved;
    SessionStore? store;
    final job = _job;
    if (job != null && job.running && job.source.key == src?.key) {
      // The scan is adding to this one: a fresh copy from disk would not see it.
      saved = job.session;
      store = job.store;
    } else if (src != null) {
      store = await SessionStore.open(src.key);
      saved = await store.load();
    }
    if (mounted) {
      setState(() {
        _saved = saved;
        _store = store;
      });
    }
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
      final a = prefs.getString('album');
      if (a != null) {
        try {
          final j = jsonDecode(a) as Map<String, dynamic>;
          final id = j['id'] as String;
          // On desktop, only a subfolder of the folder chosen.
          if (_isMobile || (_folder != null && (p.equals(id, _folder!) || p.isWithin(_folder!, id)))) {
            _album = (id: id, name: j['name'] as String, count: 0);
          }
        } catch (_) {}
      }
    });
    await _loadSaved();
    await _checkPrompts();
    if (!_isMobile || await GallerySource.hasAccess()) {
      await _loadAlbums();
      // A scan cut short (the app closed or was killed) picks up where it
      // stopped.
      if (_saved?.complete == false) await _resume();
    }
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
    setState(() {
      _folder = dir;
      _album = null;
      _albums = null;
    });
    _save();
    (await SharedPreferences.getInstance()).remove('album');
    await _loadSaved();
    await _loadAlbums();
  }

  Future<bool> _ensureAccess() async {
    if (!_isMobile) return true;
    final ok = await GallerySource.requestAccess();
    if (mounted) setState(() => _needsPermission = !ok);
    if (ok && _albums == null) await _loadAlbums();
    return ok;
  }

  /// Reopens the saved review at group [at] (else where it was left),
  /// dropping photos deleted elsewhere since from the groups still to review.
  /// Only the group shown first is checked before the review opens; the
  /// rest are checked meanwhile.
  Future<void> _continue({int? at}) async {
    final s = _saved;
    final source = _source;
    if (s == null || source == null || !await _ensureAccess()) return;
    setState(() => _working = const ScanProgress('Reopening review'));
    try {
      if (at != null) s.index = at;
      s.settle();
      // A group can lose enough photos to stop being one: then the next.
      final checked = <int>{};
      while (s.index != null && checked.add(s.index!)) {
        await _dropMissing(source, s, [s.index!], beforeOpening: true);
        s.settle();
      }
      final store = await SessionStore.open(source.key);
      if (!mounted) return;
      setState(() => _working = null);
      unawaited(
        _dropMissing(source, s, [
          for (var i = 0; i < s.groups.length; i++)
            if (!checked.contains(i)) i,
        ]).catchError((_) {}),
      );
      await _review(source, s, store);
    } catch (e) {
      if (mounted) {
        setState(() {
          _working = null;
          _message = 'Could not reopen the review: $e';
        });
      }
    }
  }

  /// Removes photos deleted elsewhere from [groups] still to review.  A group
  /// on screen by the time the answer comes is left as it is, unless the
  /// review is [beforeOpening].
  Future<void> _dropMissing(PhotoSource source, ReviewSession s, List<int> groups, {bool beforeOpening = false}) async {
    final open = [
      for (final i in groups)
        if (!s.isReviewed(i)) i,
    ];
    if (open.isEmpty) return;
    final shown = {
      for (final p in await source.present([for (final i in open) ...s.groups[i].photos])) p.id,
    };
    for (final i in open) {
      if (s.isReviewed(i) || (i == s.index && !beforeOpening)) continue;
      s.groups[i].photos.retainWhere((p) => shown.contains(p.id));
    }
  }

  Future<void> _browse() async {
    final s = _saved, source = _source;
    if (s == null || source == null) return;
    final store = await SessionStore.open(source.key);
    if (!mounted) return;
    final i = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => GroupsView(session: s, source: source, store: store, scan: _job),
      ),
    );
    if (!mounted) return;
    setState(() {}); // groups may have been marked there
    if (i != null) {
      await _continue(at: i);
    } else {
      await _flushSaved(); // left for later
    }
  }

  /// Moves what the saved review marked to the trash, in one request.  False
  /// when some of it is still marked.
  Future<bool> _flushSaved() async {
    final s = _saved, source = _source;
    if (s == null || source == null || s.pending.isEmpty) return true;
    if (!await _ensureAccess()) return false;
    setState(() => _working = const ScanProgress('Moving photos to the trash'));
    final reviewer = Reviewer(s, source, _store ?? await SessionStore.open(source.key));
    final r = await reviewer.flush();
    try {
      await reviewer.save();
    } catch (_) {}
    if (!mounted) return s.pending.isEmpty;
    setState(() {
      _working = null;
      if (r.failed) {
        _message = r.error == null
            ? 'Nothing was moved to the ${source.trashName}. The photos stay marked.'
            : 'Could not move photos to the ${source.trashName}: ${r.error}';
      } else if (r.gone.length < r.asked) {
        _message = '${formatCount(r.asked - r.gone.length, 'photo')} could not be moved to the ${source.trashName}.';
      }
    });
    return s.pending.isEmpty;
  }

  Future<void> _discard() async {
    final src = _source;
    if (src == null) return;
    final marked = _saved?.pending.length ?? 0;
    final sure = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Discard this review?'),
        content: Text(
          'Your choices are forgotten. '
          '${marked > 0 ? 'The ${formatCount(marked, 'photo')} marked for the ${src.trashName} stay on this device. ' : ''}'
          'Photos already in the ${src.trashName} stay there.',
        ),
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
    final job = _job;
    if (job != null && job.running) {
      job.cancel();
      while (job.running) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    await (await SessionStore.open(src.key)).clear();
    if (mounted) setState(() => _saved = null);
  }

  /// A new scan, replacing the saved review once what it marked is trashed.
  Future<void> _scan() async {
    setState(() {
      _message = null;
      _needsPermission = false;
    });
    if (!await _ensureAccess()) return;
    if (_source == null) await _pickFolder();
    final source = _source;
    if (source == null || _specs == null) return;
    _save();
    if (!await _flushSaved()) return;

    final session = ReviewSession([], complete: false, settings: (tier: _tier.name, strictness: _strictness));
    final store = await SessionStore.open(source.key);
    await store.start(session);
    if (!mounted) return;
    setState(() {
      _saved = session;
      _store = store;
    });
    await _runJob(source, _specs![_tier]!, session, store);
  }

  /// Carries on the saved review's scan, cut short earlier, as it was set up.
  Future<void> _resume() async {
    final s = _saved, source = _source;
    if (s == null || source == null || s.complete || _scanning) return;
    if (!await _ensureAccess()) return;
    final tier = ModelTier.values.asNameMap()[s.settings?.tier];
    final spec = _specs?[tier] ?? _specs?[_tier];
    if (spec == null || !mounted) return;
    setState(() => _message = null);
    await _runJob(source, spec, s, _store ?? await SessionStore.open(source.key));
  }

  Future<void> _runJob(PhotoSource source, ModelSpec spec, ReviewSession session, SessionStore store) async {
    final job = ScanJob(source: source, spec: spec, session: session, store: store);
    _job?.removeListener(_onJob);
    setState(() => _job = job);
    // A resumed scan that already had enough to review does not jump in.
    _openWhenReady = !job.ready;
    job.addListener(_onJob);
    await job.run();
    if (!mounted || _job != job) return;
    // Nothing found: no review to keep.
    final empty = session.complete && session.groups.isEmpty;
    if (empty) await store.clear();
    if (!mounted) return;
    setState(() {
      final unread = job.unreadable > 0 ? ' ${formatCount(job.unreadable, 'photo')} could not be read.' : '';
      if (job.error != null) {
        _message = 'The scan stopped: ${job.error}. What it found so far is kept.';
      } else if (job.cancelled) {
        _message = null;
      } else if (empty) {
        _message = 'No look-alikes among ${formatCount(job.scanned, 'photo')}.$unread';
      } else {
        _message = unread.isEmpty ? null : unread.trim();
      }
      if (empty && identical(_saved, session)) _saved = null;
    });
  }

  Future<void> _review(PhotoSource source, ReviewSession session, SessionStore store) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ReviewScreen(
          session: session,
          source: source,
          store: store,
          scan: _scanning && identical(_job?.session, session) ? _job : null,
        ),
      ),
    );
    if (!mounted) return;
    final freed = session.bytesFreed;
    setState(
      () => _message = session.isDone && session.pending.isEmpty && freed > 0
          ? 'Moved ${formatBytes(freed)} of photos to the ${source.trashName}. Empty it to get the space back.'
          : null,
    );
    await _loadSaved();
  }

  Future<void> _openSettings() async {
    final source = _source;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SettingsScreen(
          sourceTitle: source?.title ?? 'No folder chosen',
          sourceDetail: _isMobile
              ? (_album == null ? 'Every photo on this device' : 'One album · pick another on the home screen')
              : (_folder == null
                    ? 'Pick a backup or photo folder'
                    : (_album == null ? '$_folder · includes subfolders' : '${_album!.id} · this folder only')),
          onPickFolder: _isMobile
              ? null
              : () async {
                  await _pickFolder();
                  final f = _folder;
                  return f == null ? null : (FolderSource(f).title, '$f · includes subfolders');
                },
          tiers: _tiers,
          tier: _tier,
          onTier: (t) {
            setState(() => _tier = t);
            _save();
          },
          strictness: _strictness,
          onStrictness: (v) {
            setState(() => _strictness = v);
            _save();
          },
          promptsSkipped: _promptsSkipped,
          onAllowPrompts: _allowSkipPrompts,
          hasReview: _saved != null,
          onDiscard: () async {
            await _discard();
            return _saved == null;
          },
        ),
      ),
    );
    if (mounted) setState(() {}); // the clock format may have changed
  }

  /// The last group decided, with what was kept.
  ({int index, PhotoGroup group, Set<String> keep, Set<String> dropped, int freed})? get _lastChoice {
    final s = _saved;
    if (s == null || s.decisions.isEmpty) return null;
    final d = s.decisions.last;
    return (index: d.group, group: s.groups[d.group], keep: d.keep, dropped: d.dropped, freed: d.freedBytes);
  }

  /// Groups still to review, in order from where the review was left.
  List<int> get _upNext {
    final s = _saved;
    if (s == null || s.isDone) return const [];
    final start = s.index ?? 0;
    return [
      for (var k = 0; k < s.groups.length; k++)
        if (s.needsReview((start + k) % s.groups.length)) (start + k) % s.groups.length,
    ].take(21).toList();
  }

  @override
  Widget build(BuildContext context) {
    final scanning = _progress != null; // or otherwise busy
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 900;
    // The title and the content share one left edge.
    final pad = wide ? math.max(32.0, (width - 1120) / 2) : 20.0;
    final card = _reviewCard(context, scanning, fill: wide);
    final side = _lastChoicePanel(context, fill: wide) ?? _howItWorks(context, top: wide ? 20 : 32);
    final upNext = _upNextSection(context, wide);
    final albums = _albumPicker(context, scanning, pad);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: pad,
        title: const Row(children: [TwinkoMark(), SizedBox(width: 10), Text('TwinKO')]),
        actions: [
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: scanning ? null : _openSettings,
          ),
          SizedBox(width: pad - 8),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.fromLTRB(pad, 16, pad, 32),
          children: wide
              ? [
                  ?albums,
                  // Where the review stands, beside the last choice: one
                  // row, shared top and bottom edges.
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(flex: 5, child: card),
                        const SizedBox(width: 24),
                        Expanded(flex: 3, child: side),
                      ],
                    ),
                  ),
                  ...upNext,
                ]
              : [?albums, card, ...upNext, const SizedBox(height: 32), side],
        ),
      ),
    );
  }

  /// Which photos to scan: every one, or a single album (phones) or
  /// subfolder (desktop).  Each keeps its own review.  It scrolls to the screen edges, past [pad].
  Widget? _albumPicker(BuildContext context, bool scanning, double pad) {
    final albums = _albums;
    // One folder alone is the same as every photo: nothing to pick.
    if (albums == null || albums.length < 2) return null;
    final theme = Theme.of(context);
    Widget chip(Album? a, String name, int count) {
      final on = a?.id == _album?.id;
      return ChoiceChip(
        selected: on,
        showCheckmark: false,
        onSelected: scanning ? null : (_) => _pickAlbum(a),
        label: Text.rich(
          TextSpan(
            children: [
              TextSpan(text: name),
              TextSpan(
                text: '  ${formatNumber(count)}',
                style: mono(
                  12,
                  color: on ? theme.colorScheme.onSecondaryContainer : theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: SizedBox(
        height: 40,
        child: OverflowBox(
          maxWidth: MediaQuery.sizeOf(context).width,
          // A mouse drags it too, not only a finger.
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: pad),
              itemCount: albums.length + 1,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) => i == 0
                  ? chip(null, 'All photos', _allCount)
                  : chip(albums[i - 1], albums[i - 1].name, albums[i - 1].count),
            ),
          ),
        ),
      ),
    );
  }

  /// The one thing to do next: continue, scan again, or a first scan.
  /// With [fill], it takes the height it is given and keeps its actions at
  /// the bottom.
  Widget _reviewCard(BuildContext context, bool busy, {required bool fill}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    final s = _saved, source = _source;
    const tall = Size.fromHeight(56);
    final children = <Widget>[];
    final status = _progress == null
        ? null
        : _ScanStatus(
            progress: _progress!,
            // Stopping keeps what was found; it resumes from there.
            onCancel: _scanning ? _job!.cancel : null,
            cancelLabel: 'Pause',
          );

    if (s == null) {
      children.addAll([
        Text('Keep the best shot', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(
          'TwinKO finds photos of the same moment, including copies in backups. '
          'You choose what stays, and nothing leaves this device.',
          style: theme.textTheme.bodyMedium?.copyWith(color: muted),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Icon(_isMobile ? Icons.photo_library_outlined : Icons.folder_outlined, size: 18, color: muted),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                source?.title ?? 'You will pick a folder to scan',
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        if (fill) const Spacer(),
        status ??
            FilledButton(
              onPressed: _specs == null ? null : _scan,
              style: FilledButton.styleFrom(minimumSize: tall),
              child: const Text('Find similar photos'),
            ),
      ]);
    } else {
      final total = s.groups.length;
      final at = _upNext.firstOrNull;
      final more = !s.complete; // the scan has more to find
      final title = total == 0
          ? (_scanning ? 'Looking for look-alikes' : 'Scan paused')
          : s.isDone
          ? 'Review finished'
          : s.remaining == 0
          ? 'All caught up'
          : 'Group ${formatNumber((at ?? 0) + 1)} of ${formatNumber(total)}${more ? '+' : ''}';
      final subtitle = total == 0
          ? (_scanning ? 'The review opens once there are ${ScanJob.startAfter} groups.' : 'Nothing found yet.')
          : s.isDone
          ? '${formatCount(s.reviewed, 'group')} reviewed'
          : [
              '${formatCount(s.remaining, 'group')} left to review',
              if (more) _scanning ? 'more coming' : 'scan paused',
            ].join(' · ');
      final heading = Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.headlineSmall),
                const SizedBox(height: 4),
                Text(subtitle, style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
              ],
            ),
          ),
          if (total > 0) ...[
            const SizedBox(width: 16),
            // Same box as the scan-again button below, in one column.
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                border: Border.all(color: scheme.outlineVariant),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.grid_view_outlined),
            ),
          ],
        ],
      );
      final marked = s.pending;
      // Reviewing can start before the scan ends, once there is enough to do.
      final canReview = s.remaining > 0 && (!_scanning || _job!.ready || s.reviewed > 0 || _working != null);

      Widget square(String tooltip, IconData icon, VoidCallback? onPressed) => IconButton.outlined(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon),
        style: IconButton.styleFrom(
          fixedSize: const Size.square(56),
          side: BorderSide(color: scheme.outlineVariant),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );

      final List<Widget> actions;
      if (s.remaining > 0) {
        actions = [
          Expanded(
            child: FilledButton(
              onPressed: canReview && _working == null ? () => _continue() : null,
              style: FilledButton.styleFrom(minimumSize: tall),
              child: Text(
                s.reviewed > 0
                    ? 'Continue review'
                    : canReview
                    ? 'Start reviewing'
                    : 'Opens at ${ScanJob.startAfter} groups',
              ),
            ),
          ),
          if (!_scanning) ...[
            const SizedBox(width: 12),
            more
                ? square('Resume scan', Icons.play_arrow_rounded, _working == null ? _resume : null)
                : square('Scan again', Icons.refresh, _specs == null || _working != null ? null : _scan),
          ],
        ];
      } else if (more && !_scanning) {
        actions = [
          Expanded(
            child: FilledButton.icon(
              onPressed: _working == null ? _resume : null,
              style: FilledButton.styleFrom(minimumSize: tall),
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Resume scan'),
            ),
          ),
          const SizedBox(width: 12),
          square('Scan again', Icons.refresh, _specs == null || _working != null ? null : _scan),
        ];
      } else if (s.isDone) {
        actions = [
          Expanded(
            child: FilledButton.icon(
              onPressed: _specs == null || _working != null ? null : _scan,
              style: FilledButton.styleFrom(minimumSize: tall),
              icon: const Icon(Icons.refresh),
              label: const Text('Scan again'),
            ),
          ),
        ];
      } else {
        actions = const []; // caught up while the scan runs: nothing to do yet
      }

      children.addAll([
        if (total == 0)
          heading
        else
          // The whole heading opens the list of every group.
          Tooltip(
            message: 'All groups',
            child: InkWell(
              onTap: busy && !_scanning ? null : _browse,
              borderRadius: BorderRadius.circular(12),
              child: heading,
            ),
          ),
        if (fill) const Spacer(),
        if (total > 0) ...[
          const SizedBox(height: 20),
          LinearProgressIndicator(
            value: (total - s.remaining) / total,
            minHeight: 6,
            color: Tones.edge,
            backgroundColor: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(3),
          ),
          const SizedBox(height: 12),
          // Measured figures over their labels, at the two ends of the bar.
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _figure(context, formatBytes(s.bytesFreed), 'freed'),
              const Spacer(),
              _figure(context, formatNumber(s.photosTrashed), 'in the ${source?.trashName ?? 'trash'}', end: true),
            ],
          ),
        ],
        if (marked.isNotEmpty) ...[
          const SizedBox(height: 12),
          // Decided, but not yet gone: they leave together, in one request.
          Row(
            children: [
              Icon(Icons.delete_outline, size: 18, color: muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${formatCount(marked.length, 'photo')} marked · ${formatBytes(s.pendingBytes)}',
                  style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                ),
              ),
              TextButton(
                onPressed: _working == null ? _flushSaved : null,
                child: Text('Move to ${source?.trashName ?? 'trash'}'),
              ),
            ],
          ),
        ],
        const SizedBox(height: 20),
        ?status,
        if (status != null && actions.isNotEmpty) const SizedBox(height: 16),
        if (actions.isNotEmpty) Row(children: actions),
      ]);
    }

    if (_needsPermission) {
      children.addAll([
        const SizedBox(height: 16),
        Text('TwinKO needs access to your photos to find look-alikes.', style: theme.textTheme.bodyMedium),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(onPressed: PhotoManager.openSetting, child: const Text('Open settings')),
        ),
      ]);
    }
    if (_message != null) {
      children.addAll([
        const SizedBox(height: 16),
        Text(_message!, style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
      ]);
    }

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }

  Widget _figure(BuildContext context, String value, String label, {bool end = false}) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        Text(value, style: mono(22, color: theme.colorScheme.onSurface)),
        Text(label, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
    );
  }

  Widget _heading(BuildContext context, String title, {double top = 32}) => Padding(
    padding: EdgeInsets.only(top: top, bottom: 12),
    child: Text(title, style: Theme.of(context).textTheme.titleMedium),
  );

  /// The groups waiting, as covers; each opens the review there.  A row
  /// to swipe on phones; on wide windows, two full rows across the page.
  List<Widget> _upNextSection(BuildContext context, bool wide) {
    final source = _source, s = _saved, next = _upNext;
    if (source == null || s == null || next.length < 2) return const [];
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final later = next.skip(1).toList();

    Widget cover(int i, {double? width}) {
      final g = s.groups[i];
      return SizedBox(
        width: width,
        child: InkWell(
          onTap: () => _continue(at: i),
          borderRadius: BorderRadius.circular(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: 3 / 4,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: g.photos.isEmpty
                      ? const ColoredBox(color: Tones.blankFrame)
                      : Image(
                          image: source.image(g.photos[g.suggested], size: 300),
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const ColoredBox(color: Tones.blankFrame),
                        ),
                ),
              ),
              const SizedBox(height: 8),
              Text('Group ${formatNumber(i + 1)}', style: theme.textTheme.bodySmall),
              Text(
                '${formatCount(g.photos.length, 'photo')} · ${_reasonLabel(g.reason)}',
                style: theme.textTheme.labelSmall?.copyWith(color: muted),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      );
    }

    return [
      _heading(context, 'Up next'),
      // Its own Material, so hover and splash stay inside the clipped list.
      Material(
        type: MaterialType.transparency,
        child: wide
            ? LayoutBuilder(
                builder: (context, box) {
                  // As many columns of at least 128 as fit, stretched to
                  // both edges, so the grid ends square.
                  const gap = 12.0;
                  final cols = math.max(1, ((box.maxWidth + gap) / (128 + gap)).floor());
                  final rows = math.min(2, (later.length / cols).ceil());
                  return Column(
                    children: [
                      for (var r = 0; r < rows; r++) ...[
                        if (r > 0) const SizedBox(height: 20),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var c = 0; c < cols; c++) ...[
                              if (c > 0) const SizedBox(width: gap),
                              Expanded(
                                child: r * cols + c < later.length ? cover(later[r * cols + c]) : const SizedBox(),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ],
                  );
                },
              )
            : SizedBox(
                height: 196,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: later.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, k) => cover(later[k], width: 112),
                ),
              ),
      ),
    ];
  }

  /// The last choice, as a reminder of where the review stands: a panel of
  /// film-black in both themes, like the strip it holds.  With [fill], the
  /// strip sits at the bottom of the height it is given.
  Widget? _lastChoicePanel(BuildContext context, {required bool fill}) {
    final last = _lastChoice, source = _source;
    if (last == null || source == null) return null;
    final text = Theme.of(context).textTheme;
    final all = last.group.photos;
    bool isKept(Photo p) => last.keep.contains(p.id);
    final kept = all.where(isKept).toList(), dropped = all.where((p) => !isKept(p)).toList();
    // Always show what was kept; keep one trashed photo in view while
    // anything was trashed, so the strip shows the choice.
    final List<Photo> picked;
    if (dropped.isEmpty) {
      picked = kept.take(ContactStrip.slots).toList();
    } else if (kept.length >= ContactStrip.slots) {
      picked = [...kept.take(ContactStrip.slots - 1), dropped.first];
    } else {
      picked = [...kept, ...dropped.take(ContactStrip.slots - kept.length)];
    }
    final shown = [
      for (final p in all)
        if (picked.contains(p)) p,
    ]; // shooting order
    final hidden = all.length - shown.length;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: Tones.strip, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Your last choice', style: text.titleMedium?.copyWith(color: Tones.paper)),
          const SizedBox(height: 4),
          Text(
            [
              'Group ${formatNumber(last.index + 1)}',
              _reasonLabel(last.group.reason),
              ?groupDate(last.group),
            ].join(' · '),
            style: text.bodySmall?.copyWith(color: Tones.filmMuted),
          ),
          const SizedBox(height: 20),
          if (fill) const Spacer(),
          ContactStrip(
            key: ValueKey(last.group),
            source: source,
            photos: shown,
            keep: {
              for (final (i, p) in shown.indexed)
                if (isKept(p)) i,
            },
            // Still on the device while only marked; a stored thumbnail once trashed.
            trashedImage: (p) => _saved!.trashed.contains(p.id) && _store != null
                ? FileImage(_store!.trashed.fileFor(last.index, p.id))
                : source.image(p, size: 400),
            legend: 'Kept ${kept.length} of ${all.length}${hidden > 0 ? ' · $hidden not shown' : ''}',
            trailing: last.freed == 0
                ? 'Nothing trashed'
                : last.dropped.every(_saved!.trashed.contains)
                ? '${formatBytes(last.freed)} freed'
                : '${formatBytes(last.freed)} to free',
          ),
        ],
      ),
    );
  }

  Widget _howItWorks(BuildContext context, {required double top}) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final trash = _source?.trashName ?? (Platform.isWindows ? 'Recycle Bin' : 'trash');
    Widget step(IconData icon, String title, String body) => Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, size: 20),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.bodyLarge),
                const SizedBox(height: 2),
                Text(body, style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
              ],
            ),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(context, 'How it works', top: top),
        step(Icons.search_outlined, 'Scan', 'TwinKO looks for bursts, retakes and copies, on this device.'),
        step(
          Icons.touch_app_outlined,
          'Choose',
          'Tap the shot to keep in each group, or keep several. Start while the scan is still running.',
        ),
        step(
          Icons.delete_outline,
          'Trash the rest',
          'They go to the $trash together when you finish or stop, so you can still restore them.',
        ),
      ],
    );
  }
}

String _reasonLabel(GroupReason r) => switch (r) {
  GroupReason.burst => 'Burst',
  GroupReason.lookalike => 'Look-alike',
  GroupReason.copy => 'Copy',
};

class _ScanStatus extends StatelessWidget {
  const _ScanStatus({required this.progress, required this.onCancel, this.cancelLabel = 'Cancel'});
  final ScanProgress progress;
  final VoidCallback? onCancel;
  final String cancelLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = progress;
    final detail = p.total > 0
        ? (p.stage == 'Downloading model'
              ? '${p.done}%'
              : '${formatCount(p.done, 'photo')} of ${formatCount(p.total, 'photo')}'.replaceFirst(' photos of', ' of'))
        : (p.done > 0 ? formatCount(p.done, 'photo') : '');
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(p.stage, style: theme.textTheme.titleMedium)),
              if (onCancel != null) TextButton(onPressed: onCancel, child: Text(cancelLabel)),
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: p.fraction,
            minHeight: 6,
            color: Tones.edge,
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(3),
          ),
          const SizedBox(height: 8),
          Text(detail, style: mono(12, color: theme.colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}
