// ─────────────────────────────────────────────────────────────────
// Astra Music (Aurum) — Proprietary Software
// Copyright (c) 2026 Shivam Sharma. All rights reserved.
// Unauthorized copying, modification, distribution, or use of this
// file, via any medium, is strictly prohibited. See LICENSE.
// ─────────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../l10n/generated/app_localizations.dart';
import '../models/download_item.dart';
import '../models/song.dart';
import '../providers/download_provider.dart';
import '../providers/player_provider.dart';
import '../theme/aurum_theme.dart';
import '../utils/aurum_haptics.dart';
import '../utils/aurum_motion.dart';
import '../utils/aurum_sheet.dart';
import '../widgets/aurum_artwork.dart';
import '../widgets/aurum_empty_state.dart';
import '../widgets/aurum_pressable.dart';
import '../widgets/aurum_snack.dart';
import '../widgets/aurum_song_options_sheet.dart' show showAurumSongOptions;
import '../widgets/aurum_stacked_artwork.dart';
import '../widgets/mini_player_slot.dart';

// ═════════════════════════════════════════════════════════════════
//  Helpers
// ═════════════════════════════════════════════════════════════════

enum _DlSort { recent, title, artist, size }

String _sortLabel(_DlSort s) {
  switch (s) {
    case _DlSort.recent:
      return 'Recently added';
    case _DlSort.title:
      return 'Title';
    case _DlSort.artist:
      return 'Artist';
    case _DlSort.size:
      return 'File size';
  }
}

String _sortShort(_DlSort s) {
  switch (s) {
    case _DlSort.recent:
      return 'Recent';
    case _DlSort.title:
      return 'Title';
    case _DlSort.artist:
      return 'Artist';
    case _DlSort.size:
      return 'Size';
  }
}

IconData _sortIcon(_DlSort s) {
  switch (s) {
    case _DlSort.recent:
      return Icons.schedule_rounded;
    case _DlSort.title:
      return Icons.sort_by_alpha_rounded;
    case _DlSort.artist:
      return Icons.person_outline_rounded;
    case _DlSort.size:
      return Icons.sd_storage_rounded;
  }
}

String _fmtBytes(int bytes) {
  if (bytes <= 0) return '0 MB';
  const kb = 1024;
  const mb = kb * 1024;
  const gb = mb * 1024;
  if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
  return '${(bytes / mb).toStringAsFixed(1)} MB';
}

String _fmtSpeed(double bps) {
  const mb = 1024 * 1024;
  if (bps >= mb) return '${(bps / mb).toStringAsFixed(1)} MB/s';
  return '${(bps / 1024).round()} KB/s';
}

String _fmtDuration(int totalSeconds) {
  final m = totalSeconds ~/ 60;
  if (m < 60) return '$m min';
  final h = m ~/ 60;
  final r = m % 60;
  return r == 0 ? '$h hr' : '$h hr $r min';
}

String _ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes}m ago';
  if (d.inHours < 24) return '${d.inHours}h ago';
  if (d.inDays < 30) return '${d.inDays}d ago';
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${months[t.month - 1]} ${t.day}';
}

String _liveLine(DownloadItem item) {
  final parts = <String>['${(item.progress * 100).clamp(0, 100).toStringAsFixed(0)}%'];
  if (item.speedBps > 1) {
    parts.add(_fmtSpeed(item.speedBps));
    final eta = item.etaSeconds;
    if (eta != null) {
      parts.add(eta >= 60 ? '${eta ~/ 60}m ${eta % 60}s left' : '${eta}s left');
    }
  }
  return parts.join(' · ');
}

Song _offline(DownloadProvider dl, DownloadItem d) =>
    dl.offlineSongFor(d.song.id) ?? d.song;

Color _onColor(Color c) =>
    ThemeData.estimateBrightnessForColor(c) == Brightness.dark
        ? Colors.white
        : Colors.black;

// ═════════════════════════════════════════════════════════════════
//  Screen
// ═════════════════════════════════════════════════════════════════

class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<double> _barT = ValueNotifier<double>(0);
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  _DlSort _sort = _DlSort.recent;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _barT.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    final t = ((_scroll.offset - 150) / 70).clamp(0.0, 1.0);
    if ((t - _barT.value).abs() > 0.02 || t == 0.0 || t == 1.0) {
      _barT.value = t;
    }
  }

  List<DownloadItem> _visible(List<DownloadItem> completed) {
    final q = _query.trim().toLowerCase();
    final list = q.isEmpty
        ? List<DownloadItem>.of(completed)
        : completed
            .where((d) =>
                d.song.title.toLowerCase().contains(q) ||
                d.song.artist.toLowerCase().contains(q))
            .toList();
    switch (_sort) {
      case _DlSort.recent:
        break; // provider already returns newest first
      case _DlSort.title:
        list.sort((a, b) =>
            a.song.title.toLowerCase().compareTo(b.song.title.toLowerCase()));
        break;
      case _DlSort.artist:
        list.sort((a, b) {
          final c =
              a.song.artist.toLowerCase().compareTo(b.song.artist.toLowerCase());
          return c != 0
              ? c
              : a.song.title.toLowerCase().compareTo(b.song.title.toLowerCase());
        });
        break;
      case _DlSort.size:
        list.sort(
            (a, b) => (b.fileSizeBytes ?? 0).compareTo(a.fileSizeBytes ?? 0));
        break;
    }
    return list;
  }

  // ── Playback ────────────────────────────────────────────────────────────

  void _playFrom(List<DownloadItem> visible, int index) {
    if (index < 0 || index >= visible.length) return;
    final dl = context.read<DownloadProvider>();
    final songs = visible.map((d) => _offline(dl, d)).toList();
    context.read<PlayerProvider>().playSong(
          songs[index],
          queue: songs,
          index: index,
          curatedQueue: true,
        );
  }

  void _onPlay(List<DownloadItem> visible) {
    if (visible.isEmpty) return;
    final player = context.read<PlayerProvider>();
    final cur = player.currentSong?.id;
    final inList = cur != null && visible.any((d) => d.song.id == cur);
    if (inList) {
      player.togglePlay();
    } else {
      _playFrom(visible, 0);
    }
  }

  void _onShuffle(List<DownloadItem> visible) {
    if (visible.isEmpty) return;
    AurumHaptics.selection();
    final dl = context.read<DownloadProvider>();
    final songs = visible.map((d) => _offline(dl, d)).toList()..shuffle();
    context.read<PlayerProvider>().playSong(
          songs.first,
          queue: songs,
          index: 0,
          curatedQueue: true,
        );
  }

  Future<void> _enqueue(Song song, {required bool next}) async {
    final player = context.read<PlayerProvider>();
    if (player.currentSong == null) {
      await player.playSong(song, queue: [song], index: 0, curatedQueue: true);
      return;
    }
    if (next) {
      await player.playNext(song);
    } else {
      await player.addToQueue(song);
    }
    if (!mounted) return;
    AurumSnack.show(context, next ? 'Playing next' : 'Added to queue');
  }

  Future<void> _queueAll(List<DownloadItem> visible) async {
    if (visible.isEmpty) return;
    final dl = context.read<DownloadProvider>();
    final player = context.read<PlayerProvider>();
    final songs = visible.map((d) => _offline(dl, d)).toList();
    if (player.currentSong == null) {
      await player.playSong(songs.first,
          queue: songs, index: 0, curatedQueue: true);
      return;
    }
    final added = await player.addSongsToQueue(songs);
    if (!mounted) return;
    AurumSnack.show(
      context,
      added == 0
          ? 'Already in queue'
          : added == 1
              ? 'Added 1 song to queue'
              : 'Added $added songs to queue',
    );
  }

  // ── Removing ────────────────────────────────────────────────────────────

  Future<void> _remove(DownloadItem item) async {
    final dl = context.read<DownloadProvider>();
    final failMsg = AppLocalizations.of(context)!.libraryCouldNotDeleteFile;
    AurumHaptics.medium();
    final ok = await dl.deleteDownload(item.song.id);
    if (!mounted) return;
    AurumSnack.show(context, ok ? 'Removed from downloads' : failMsg);
  }

  Future<void> _confirmRemoveAll(
      List<DownloadItem> completed, int totalBytes) async {
    final l10n = AppLocalizations.of(context)!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AurumTheme.bgElevatedOf(ctx),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text('Remove all downloads?',
            style: TextStyle(
                color: AurumTheme.textPrimaryOf(ctx),
                fontSize: 18,
                fontWeight: FontWeight.w800)),
        content: Text(
          '${completed.length} ${completed.length == 1 ? 'song' : 'songs'} '
          '(${_fmtBytes(totalBytes)}) will be deleted from this device.',
          style: TextStyle(
              color: AurumTheme.textSecondaryOf(ctx), fontSize: 14, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.commonCancel,
                style: TextStyle(color: AurumTheme.textSecondaryOf(ctx))),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove all',
                style: TextStyle(
                    color: Colors.redAccent, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final dl = context.read<DownloadProvider>();
    AurumHaptics.heavy();
    var failed = 0;
    for (final d in List<DownloadItem>.of(completed)) {
      if (!await dl.deleteDownload(d.song.id)) failed++;
    }
    if (!mounted) return;
    AurumSnack.show(
      context,
      failed == 0 ? 'All downloads removed' : "Couldn't remove $failed songs",
    );
  }

  // ── Sheets ──────────────────────────────────────────────────────────────

  void _showSheet(Widget sheet) {
    showAurumModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => sheet,
    );
  }

  void _openSort() {
    AurumHaptics.light();
    _showSheet(_ActionSheet(
      title: 'Sort by',
      items: [
        for (final s in _DlSort.values)
          _SheetItem(
            icon: _sortIcon(s),
            label: _sortLabel(s),
            selected: _sort == s,
            onTap: () => setState(() => _sort = s),
          ),
      ],
    ));
  }

  void _openMore(List<DownloadItem> visible, List<DownloadItem> completed,
      int totalBytes) {
    AurumHaptics.light();
    _showSheet(_ActionSheet(
      title: AppLocalizations.of(context)!.settingsDownloads,
      items: [
        _SheetItem(
          icon: Icons.queue_music_rounded,
          label: 'Add all to queue',
          onTap: () => _queueAll(visible),
        ),
        _SheetItem(
          icon: Icons.delete_sweep_outlined,
          label: 'Remove all downloads',
          destructive: true,
          onTap: () => _confirmRemoveAll(completed, totalBytes),
        ),
      ],
    ));
  }

  void _openRowOptions(List<DownloadItem> visible, int index) {
    final item = visible[index];
    final offline = _offline(context.read<DownloadProvider>(), item);
    final size = item.fileSizeBytes ?? 0;
    AurumHaptics.light();
    _showSheet(_ActionSheet(
      header: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: AurumArtwork(
                url: item.song.artworkUrl, size: 56, borderRadius: 10),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: AurumTheme.textPrimaryOf(context),
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 3),
                Text(
                  [
                    item.song.artist,
                    if (size > 0) _fmtBytes(size),
                    'Added ${_ago(item.addedAt)}',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: AurumTheme.textMutedOf(context), fontSize: 12.5),
                ),
              ],
            ),
          ),
        ],
      ),
      items: [
        _SheetItem(
          icon: Icons.play_arrow_rounded,
          label: 'Play',
          onTap: () => _playFrom(visible, index),
        ),
        _SheetItem(
          icon: Icons.playlist_play_rounded,
          label: 'Play next',
          onTap: () => _enqueue(offline, next: true),
        ),
        _SheetItem(
          icon: Icons.queue_music_rounded,
          label: 'Add to queue',
          onTap: () => _enqueue(offline, next: false),
        ),
        _SheetItem(
          icon: Icons.more_horiz_rounded,
          label: 'More options',
          onTap: () {
            if (mounted) showAurumSongOptions(context, offline);
          },
        ),
        _SheetItem(
          icon: Icons.delete_outline_rounded,
          label: 'Remove download',
          destructive: true,
          onTap: () => _remove(item),
        ),
      ],
    ));
  }

  // ── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    // Rebuild the screen only when the set of finished downloads changes —
    // live progress ticks are handled by _ActiveDownloadsCard on its own.
    context.select<DownloadProvider, String>(
        (d) => d.completed.map((e) => e.song.id).join('|'));
    final hasActive = context.select<DownloadProvider, bool>(
        (d) => d.inProgress.isNotEmpty || d.failed.isNotEmpty);

    final completed = context.read<DownloadProvider>().completed;
    final visible = _visible(completed);
    final bg = AurumTheme.bgOf(context);

    if (completed.isEmpty && !hasActive) {
      return Scaffold(
        backgroundColor: bg,
        bottomNavigationBar: const MiniPlayerSlot(),
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                  child: IconButton(
                    icon: Icon(Icons.arrow_back_ios_new_rounded,
                        color: AurumTheme.textPrimaryOf(context), size: 20),
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
              ),
              Expanded(
                child: AurumEmptyState(
                  icon: Icons.download_for_offline_rounded,
                  title: l10n.libraryNoDownloadsYet,
                  subtitle: l10n.libraryDownloadFromPlayerDesc,
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 28),
                child: _BenefitsRow(),
              ),
            ],
          ),
        ),
      );
    }

    final totalBytes =
        completed.fold<int>(0, (sum, d) => sum + (d.fileSizeBytes ?? 0));
    final totalSeconds =
        completed.fold<int>(0, (sum, d) => sum + (d.song.duration ?? 0));

    return Scaffold(
      backgroundColor: bg,
      bottomNavigationBar: const MiniPlayerSlot(),
      body: Stack(
        children: [
          // Pull-down bounce moves the header away from the top edge; this
          // paints the header's own top colour in the gap so no black band
          // shows (it grows exactly as far as the content is pulled).
          _OverscrollFill(controller: _scroll),
          CustomScrollView(
            controller: _scroll,
            physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics()),
            cacheExtent: 800,
            slivers: [
              SliverToBoxAdapter(
                child: _DownloadsHeader(
                  completed: completed,
                  totalBytes: totalBytes,
                  totalSeconds: totalSeconds,
                ),
              ),
              if (completed.isNotEmpty)
                SliverToBoxAdapter(
                  child: _ActionRow(
                    visible: visible,
                    onMore: () => _openMore(visible, completed, totalBytes),
                    onShuffle: () => _onShuffle(visible),
                    onPlay: () => _onPlay(visible),
                  ),
                ),
              if (completed.isNotEmpty)
                SliverToBoxAdapter(
                  child: _SearchSortRow(
                    controller: _searchCtrl,
                    hasQuery: _query.isNotEmpty,
                    sort: _sort,
                    onChanged: (v) => setState(() => _query = v),
                    onClear: () {
                      _searchCtrl.clear();
                      setState(() => _query = '');
                    },
                    onSort: _openSort,
                  ),
                ),
              if (hasActive)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16, 4, 16, 10),
                    child: _ActiveDownloadsCard(),
                  ),
                ),
              if (completed.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                    child: Text(
                      l10n.libraryDownloadedEmptyDesc,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: AurumTheme.textMutedOf(context),
                          fontSize: 13,
                          height: 1.4),
                    ),
                  ),
                ),
              if (completed.isNotEmpty && visible.isEmpty)
                SliverToBoxAdapter(child: _NoResults(query: _query.trim())),
              if (visible.isNotEmpty)
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, i) {
                      final item = visible[i];
                      return _DownloadedRow(
                        key: ValueKey('dl_row_${item.song.id}'),
                        item: item,
                        onTap: () => _playFrom(visible, i),
                        onMore: () => _openRowOptions(visible, i),
                        onSwipeQueue: () {
                          AurumHaptics.medium();
                          _enqueue(
                              _offline(context.read<DownloadProvider>(), item),
                              next: false);
                        },
                      );
                    },
                    childCount: visible.length,
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 120)),
            ],
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _TopBar(t: _barT, title: l10n.settingsDownloads),
          ),
        ],
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════
//  Overscroll fill — keeps the header gradient colour above the content
//  while the list is pulled down (iOS-style bounce)
// ═════════════════════════════════════════════════════════════════

class _OverscrollFill extends StatelessWidget {
  final ScrollController controller;
  const _OverscrollFill({required this.controller});

  @override
  Widget build(BuildContext context) {
    final accent = AurumTheme.accentOf(context);
    final bg = AurumTheme.bgOf(context);
    final isLight = Theme.of(context).brightness == Brightness.light;
    // Must match the first colour of the _DownloadsHeader gradient.
    final tint = Color.alphaBlend(
        accent.withValues(alpha: isLight ? 0.30 : 0.52), bg);
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: controller,
          builder: (_, __) {
            double pulled = 0;
            if (controller.hasClients && controller.positions.length == 1) {
              final off = controller.position.pixels;
              if (off < 0) pulled = -off;
            }
            // +2 so the fill tucks under the header: no hairline seam.
            return ColoredBox(
              color: tint,
              child: SizedBox(
                width: double.infinity,
                height: pulled > 0 ? pulled + 2 : 0,
              ),
            );
          },
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════
//  Top bar (transparent → solid on scroll)
// ═════════════════════════════════════════════════════════════════

class _TopBar extends StatelessWidget {
  final ValueNotifier<double> t;
  final String title;
  const _TopBar({required this.t, required this.title});

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final bg = AurumTheme.bgOf(context);
    final primary = AurumTheme.textPrimaryOf(context);
    return ValueListenableBuilder<double>(
      valueListenable: t,
      builder: (context, v, _) {
        return Container(
          height: top + 56,
          padding: EdgeInsets.only(top: top, left: 8, right: 16),
          color: bg.withValues(alpha: v),
          child: Row(
            children: [
              Material(
                color: Colors.black.withValues(alpha: 0.30 * (1 - v)),
                shape: const CircleBorder(),
                child: IconButton(
                  icon: Icon(Icons.arrow_back_ios_new_rounded,
                      size: 18, color: Color.lerp(Colors.white, primary, v)),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Opacity(
                  opacity: v,
                  child: Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: primary,
                          fontSize: 18,
                          fontWeight: FontWeight.w800)),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ═════════════════════════════════════════════════════════════════
//  Header — gradient, mosaic cover, title, stats
// ═════════════════════════════════════════════════════════════════

class _DownloadsHeader extends StatelessWidget {
  final List<DownloadItem> completed;
  final int totalBytes;
  final int totalSeconds;
  const _DownloadsHeader({
    required this.completed,
    required this.totalBytes,
    required this.totalSeconds,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final accent = AurumTheme.accentOf(context);
    final bg = AurumTheme.bgOf(context);
    final isLight = Theme.of(context).brightness == Brightness.light;
    final top = MediaQuery.paddingOf(context).top;
    final tint = Color.alphaBlend(
        accent.withValues(alpha: isLight ? 0.30 : 0.52), bg);

    final stats = <String>[
      if (completed.isNotEmpty)
        l10n.libraryDownloadsStorageSummary(
            completed.length, _fmtBytes(totalBytes)),
      if (totalSeconds > 0) _fmtDuration(totalSeconds),
    ].join(' · ');

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [tint, bg],
        ),
      ),
      padding: EdgeInsets.only(top: top + 60, bottom: 6),
      child: Column(
        children: [
          _DownloadsCover(completed: completed, size: 176),
          const SizedBox(height: 22),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.settingsDownloads,
                      style: TextStyle(
                          color: AurumTheme.textPrimaryOf(context),
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.6,
                          height: 1.1)),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const _DoneBadge(size: 18),
                      const SizedBox(width: 8),
                      Text('Available offline',
                          style: TextStyle(
                              color: AurumTheme.textSecondaryOf(context),
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600)),
                    ],
                  ),
                  if (stats.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(stats,
                        style: TextStyle(
                            color: AurumTheme.textMutedOf(context),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500)),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DownloadsCover extends StatelessWidget {
  final List<DownloadItem> completed;
  final double size;
  const _DownloadsCover({required this.completed, required this.size});

  Widget _tile(DownloadItem d, double s) => AurumArtwork(
      url: d.song.artworkUrl, size: s, borderRadius: 0);

  @override
  Widget build(BuildContext context) {
    final accent = AurumTheme.accentOf(context);
    final Widget content;
    if (completed.length >= 4) {
      final h = size / 2;
      content = Column(
        children: [
          Row(children: [_tile(completed[0], h), _tile(completed[1], h)]),
          Row(children: [_tile(completed[2], h), _tile(completed[3], h)]),
        ],
      );
    } else if (completed.isNotEmpty) {
      content = _tile(completed.first, size);
    } else {
      content = Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AurumTheme.accentLightOf(context),
              AurumTheme.accentDarkOf(context),
            ],
          ),
        ),
        child: Center(
          child: Icon(Icons.download_for_offline_rounded,
              size: size * 0.42, color: _onColor(accent).withValues(alpha: 0.92)),
        ),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.38),
            blurRadius: 32,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(width: size, height: size, child: content),
      ),
    );
  }
}

class _DoneBadge extends StatelessWidget {
  final double size;
  const _DoneBadge({this.size = 15});

  @override
  Widget build(BuildContext context) {
    final accent = AurumTheme.accentOf(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(shape: BoxShape.circle, color: accent),
      child: Icon(Icons.arrow_downward_rounded,
          size: size * 0.66, color: _onColor(accent)),
    );
  }
}

// ═════════════════════════════════════════════════════════════════
//  Action row — more · shuffle · big play
// ═════════════════════════════════════════════════════════════════

class _ActionRow extends StatelessWidget {
  final List<DownloadItem> visible;
  final VoidCallback onMore;
  final VoidCallback onShuffle;
  final VoidCallback onPlay;
  const _ActionRow({
    required this.visible,
    required this.onMore,
    required this.onShuffle,
    required this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final accent = AurumTheme.accentOf(context);
    final secondary = AurumTheme.textSecondaryOf(context);
    final ids = <String>{for (final d in visible) d.song.id};
    final playingHere = context.select<PlayerProvider, bool>(
        (p) => p.isPlaying && ids.contains(p.currentSong?.id));

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 20, 4),
      child: Row(
        children: [
          IconButton(
            tooltip: 'More',
            icon: Icon(Icons.more_vert_rounded, color: secondary, size: 26),
            onPressed: onMore,
          ),
          const Spacer(),
          IconButton(
            tooltip: l10n.commonShuffle,
            icon: Icon(Icons.shuffle_rounded, color: secondary, size: 26),
            onPressed: onShuffle,
          ),
          const SizedBox(width: 8),
          AurumPressable(
            onTap: onPlay,
            scaleAmount: 0.94,
            child: Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: accent,
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.35),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: AnimatedSwitcher(
                duration: AurumMotion.durationOrZero(AurumMotion.short2),
                child: Icon(
                  playingHere
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  key: ValueKey<bool>(playingHere),
                  size: 34,
                  color: _onColor(accent),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════
//  Search + sort
// ═════════════════════════════════════════════════════════════════

class _SearchSortRow extends StatelessWidget {
  final TextEditingController controller;
  final bool hasQuery;
  final _DlSort sort;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final VoidCallback onSort;
  const _SearchSortRow({
    required this.controller,
    required this.hasQuery,
    required this.sort,
    required this.onChanged,
    required this.onClear,
    required this.onSort,
  });

  @override
  Widget build(BuildContext context) {
    final surface = AurumTheme.bgSurfaceOf(context);
    final muted = AurumTheme.textMutedOf(context);
    final primary = AurumTheme.textPrimaryOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 42,
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(12),
              ),
              padding: const EdgeInsets.only(left: 12),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, color: muted, size: 21),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: controller,
                      onChanged: onChanged,
                      textInputAction: TextInputAction.search,
                      style: TextStyle(
                          color: primary,
                          fontSize: 14,
                          fontWeight: FontWeight.w500),
                      decoration: InputDecoration(
                        isCollapsed: true,
                        border: InputBorder.none,
                        hintText: 'Find in downloads',
                        hintStyle: TextStyle(color: muted, fontSize: 14),
                      ),
                    ),
                  ),
                  if (hasQuery)
                    IconButton(
                      icon: Icon(Icons.close_rounded, color: muted, size: 19),
                      onPressed: onClear,
                    )
                  else
                    const SizedBox(width: 12),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Material(
            color: surface,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onSort,
              child: Container(
                height: 42,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.swap_vert_rounded,
                        color: AurumTheme.accentOf(context), size: 20),
                    const SizedBox(width: 6),
                    Text(_sortShort(sort),
                        style: TextStyle(
                            color: primary,
                            fontSize: 13,
                            fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NoResults extends StatelessWidget {
  final String query;
  const _NoResults({required this.query});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 56, 32, 0),
      child: Column(
        children: [
          Icon(Icons.search_off_rounded,
              size: 44, color: AurumTheme.textMutedOf(context)),
          const SizedBox(height: 14),
          Text('No results for “$query”',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: AurumTheme.textPrimaryOf(context),
                  fontSize: 16,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('Try a different title or artist.',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: AurumTheme.textMutedOf(context), fontSize: 13)),
        ],
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════
//  Downloaded song row
// ═════════════════════════════════════════════════════════════════

class _DownloadedRow extends StatelessWidget {
  final DownloadItem item;
  final VoidCallback onTap;
  final VoidCallback onMore;
  final VoidCallback onSwipeQueue;
  const _DownloadedRow({
    super.key,
    required this.item,
    required this.onTap,
    required this.onMore,
    required this.onSwipeQueue,
  });

  @override
  Widget build(BuildContext context) {
    final song = item.song;
    final accent = AurumTheme.accentOf(context);
    final st = context.select<PlayerProvider, (bool, bool)>((p) {
      final cur = p.currentSong?.id == song.id;
      return (cur, cur && p.isPlaying);
    });
    final isCurrent = st.$1;
    final playing = st.$2;
    final size = item.fileSizeBytes ?? 0;
    final sub = size > 0 ? '${song.artist} · ${_fmtBytes(size)}' : song.artist;

    return Dismissible(
      key: ValueKey('dl_swipe_${song.id}'),
      direction: DismissDirection.startToEnd,
      dismissThresholds: const {DismissDirection.startToEnd: 0.28},
      confirmDismiss: (_) async {
        onSwipeQueue();
        return false;
      },
      background: Container(
        color: accent.withValues(alpha: 0.16),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 24),
        child: Icon(Icons.queue_music_rounded, color: accent, size: 26),
      ),
      child: Material(
        color: AurumTheme.bgOf(context),
        child: InkWell(
          onTap: onTap,
          onLongPress: onMore,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
            child: Row(
              children: [
                AurumStackedArtwork(
                  url: song.artworkUrl,
                  size: 52,
                  borderRadius: 8,
                  showNowPlaying: isCurrent,
                  isPlaying: playing,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: isCurrent
                                  ? accent
                                  : AurumTheme.textPrimaryOf(context),
                              fontSize: 15.5,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          const _DoneBadge(),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(sub,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: AurumTheme.textMutedOf(context),
                                    fontSize: 13)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.more_vert_rounded,
                      color: AurumTheme.textMutedOf(context), size: 22),
                  onPressed: onMore,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════
//  Live downloads card (collapsible)
// ═════════════════════════════════════════════════════════════════

class _ActiveDownloadsCard extends StatefulWidget {
  const _ActiveDownloadsCard();

  @override
  State<_ActiveDownloadsCard> createState() => _ActiveDownloadsCardState();
}

class _ActiveDownloadsCardState extends State<_ActiveDownloadsCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final dl = context.watch<DownloadProvider>();
    final items = [...dl.inProgress, ...dl.failed];
    if (items.isEmpty) return const SizedBox.shrink();

    final accent = AurumTheme.accentOf(context);
    final elevated = AurumTheme.bgElevatedOf(context);

    final active = items.where((d) => d.isDownloading).length;
    final paused = items.where((d) => d.isPaused).length;
    final failed = items.where((d) => d.isFailed).length;

    var sum = 0.0;
    for (final d in items) {
      sum += d.isFailed ? 0.0 : d.progress.clamp(0.0, 1.0);
    }
    final overall = sum / items.length;
    final speed = dl.totalSpeedBps;

    final String title;
    if (active > 0) {
      title = active == 1 ? 'Downloading 1 song' : 'Downloading $active songs';
    } else if (paused > 0) {
      title = paused == 1 ? '1 download paused' : '$paused downloads paused';
    } else {
      title = failed == 1 ? '1 download failed' : '$failed downloads failed';
    }

    final sub = <String>[
      if (active > 0 && speed > 1) _fmtSpeed(speed),
      '${(overall * 100).round()}%',
      if (paused > 0 && active > 0) '$paused paused',
      if (failed > 0 && (active > 0 || paused > 0)) '$failed failed',
    ].join(' · ');

    final IconData actionIcon;
    final String actionTip;
    final VoidCallback onAction;
    if (active > 0) {
      actionIcon = Icons.pause_rounded;
      actionTip = 'Pause all';
      onAction = () {
        AurumHaptics.selection();
        dl.pauseAll();
      };
    } else if (paused > 0) {
      actionIcon = Icons.play_arrow_rounded;
      actionTip = 'Resume all';
      onAction = () {
        AurumHaptics.selection();
        dl.resumeAll();
      };
    } else {
      actionIcon = Icons.refresh_rounded;
      actionTip = 'Retry all';
      onAction = () {
        AurumHaptics.selection();
        for (final d in items.where((x) => x.isFailed)) {
          dl.retry(d.song);
        }
      };
    }

    final shown = items.length < 3 ? items.length : 3;

    return Container(
      decoration: BoxDecoration(
        color: elevated,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.withValues(alpha: 0.14)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          InkWell(
            onTap: () {
              AurumHaptics.selection();
              setState(() => _open = !_open);
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 8, 10),
              child: Row(
                children: [
                  SizedBox(
                    width: 40 + (shown - 1) * 14.0,
                    height: 40,
                    child: Stack(
                      children: [
                        for (var i = shown - 1; i >= 0; i--)
                          Positioned(
                            left: i * 14.0,
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: elevated, width: 2),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: AurumArtwork(
                                    url: items[i].song.artworkUrl,
                                    size: 36,
                                    borderRadius: 8),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: AurumTheme.textPrimaryOf(context),
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: failed > 0 && active == 0 && paused == 0
                                    ? Colors.redAccent
                                    : accent,
                                fontSize: 12,
                                fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  _CircleBtn(
                      icon: actionIcon, tooltip: actionTip, onTap: onAction),
                  const SizedBox(width: 2),
                  AnimatedRotation(
                    turns: _open ? 0.5 : 0,
                    duration: AurumMotion.durationOrZero(AurumMotion.medium1),
                    curve: AurumMotion.standard,
                    child: Icon(Icons.keyboard_arrow_down_rounded,
                        color: AurumTheme.textMutedOf(context), size: 26),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: overall.clamp(0.0, 1.0),
                minHeight: 4,
                backgroundColor: accent.withValues(alpha: 0.15),
                valueColor: AlwaysStoppedAnimation(
                    active == 0 ? accent.withValues(alpha: 0.45) : accent),
              ),
            ),
          ),
          AnimatedSize(
            duration: AurumMotion.durationOrZero(AurumMotion.medium1),
            curve: AurumMotion.standard,
            alignment: Alignment.topCenter,
            child: _open
                ? ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 360),
                    child: ListView.builder(
                      shrinkWrap: true,
                      physics: const ClampingScrollPhysics(),
                      padding: const EdgeInsets.only(bottom: 6),
                      itemCount: items.length,
                      itemBuilder: (_, i) => _ActiveRow(
                          key: ValueKey('dl_live_${items[i].song.id}'),
                          item: items[i]),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

class _ActiveRow extends StatelessWidget {
  final DownloadItem item;
  const _ActiveRow({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final dl = context.read<DownloadProvider>();
    final song = item.song;
    final accent = AurumTheme.accentOf(context);

    final String status;
    if (item.isFailed) {
      status = l10n.libraryDownloadFailedTapRetry;
    } else if (item.isPaused) {
      status = item.note ?? l10n.libraryDownloadPaused;
    } else if (item.isQueued) {
      status = 'Waiting…';
    } else {
      status = _liveLine(item);
    }

    final Widget overlay;
    if (item.isFailed) {
      overlay = const Icon(Icons.error_outline_rounded,
          color: Colors.white, size: 22);
    } else if (item.isPaused) {
      overlay =
          const Icon(Icons.pause_rounded, color: Colors.white, size: 22);
    } else {
      overlay = SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(
          value: item.isQueued ? null : item.progress.clamp(0.0, 1.0),
          strokeWidth: 2.4,
          color: Colors.white,
          backgroundColor: Colors.white24,
        ),
      );
    }

    return InkWell(
      onTap: item.isFailed ? () => dl.retry(song) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
        child: Row(
          children: [
            SizedBox(
              width: 46,
              height: 46,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: AurumArtwork(
                        url: song.artworkUrl, size: 46, borderRadius: 8),
                  ),
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  overlay,
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: AurumTheme.textPrimaryOf(context),
                          fontSize: 14,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: item.isFailed
                              ? Colors.redAccent
                              : item.isPaused
                                  ? AurumTheme.textMutedOf(context)
                                  : accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            if (!item.isQueued) ...[
              _CircleBtn(
                icon: item.isFailed
                    ? Icons.refresh_rounded
                    : item.isPaused
                        ? Icons.play_arrow_rounded
                        : Icons.pause_rounded,
                tooltip: item.isFailed
                    ? l10n.commonRetry
                    : item.isPaused
                        ? l10n.libraryDownloadResume
                        : l10n.libraryDownloadPause,
                size: 34,
                onTap: () {
                  if (item.isFailed) {
                    dl.retry(song);
                  } else if (item.isPaused) {
                    dl.resumeDownload(song);
                  } else {
                    dl.pauseDownload(song.id);
                  }
                },
              ),
              const SizedBox(width: 6),
            ],
            _CircleBtn(
              icon: Icons.close_rounded,
              tooltip: l10n.libraryDownloadCancel,
              size: 34,
              onTap: () => item.isFailed
                  ? dl.dismissFailed(song.id)
                  : dl.cancelDownload(song.id),
            ),
          ],
        ),
      ),
    );
  }
}

class _CircleBtn extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final double size;
  const _CircleBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.size = 38,
  });

  @override
  Widget build(BuildContext context) {
    final accent = AurumTheme.accentOf(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: accent.withValues(alpha: 0.14),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(icon, color: accent, size: size * 0.52),
          ),
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════
//  Empty-state benefits
// ═════════════════════════════════════════════════════════════════

class _BenefitsRow extends StatelessWidget {
  const _BenefitsRow();

  @override
  Widget build(BuildContext context) {
    return const Row(
      children: [
        Expanded(
            child: _Benefit(
                icon: Icons.wifi_off_rounded, label: 'Listen without internet')),
        SizedBox(width: 10),
        Expanded(
            child: _Benefit(
                icon: Icons.data_saver_on_rounded, label: 'Save mobile data')),
        SizedBox(width: 10),
        Expanded(
            child: _Benefit(
                icon: Icons.bolt_rounded, label: 'Instant playback')),
      ],
    );
  }
}

class _Benefit extends StatelessWidget {
  final IconData icon;
  final String label;
  const _Benefit({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    final accent = AurumTheme.accentOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
      decoration: BoxDecoration(
        color: AurumTheme.bgElevatedOf(context),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Icon(icon, color: accent, size: 24),
          const SizedBox(height: 8),
          Text(label,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: AurumTheme.textSecondaryOf(context),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  height: 1.25)),
        ],
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════
//  Bottom sheet
// ═════════════════════════════════════════════════════════════════

class _SheetItem {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;
  final bool selected;
  const _SheetItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
    this.selected = false,
  });
}

class _ActionSheet extends StatelessWidget {
  final Widget? header;
  final String? title;
  final List<_SheetItem> items;
  const _ActionSheet({this.header, this.title, required this.items});

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      decoration: BoxDecoration(
        color: AurumTheme.bgElevatedOf(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(bottom: bottom + 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: AurumTheme.dividerOf(context),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          if (header != null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
              child: header,
            ),
            Divider(height: 1, color: AurumTheme.dividerOf(context)),
          ],
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(title!,
                    style: TextStyle(
                        color: AurumTheme.textPrimaryOf(context),
                        fontSize: 18,
                        fontWeight: FontWeight.w800)),
              ),
            ),
          const SizedBox(height: 4),
          for (final it in items) _SheetTile(item: it),
        ],
      ),
    );
  }
}

class _SheetTile extends StatelessWidget {
  final _SheetItem item;
  const _SheetTile({required this.item});

  @override
  Widget build(BuildContext context) {
    final accent = AurumTheme.accentOf(context);
    final Color iconColor = item.destructive
        ? Colors.redAccent
        : item.selected
            ? accent
            : AurumTheme.textSecondaryOf(context);
    final Color textColor = item.destructive
        ? Colors.redAccent
        : item.selected
            ? accent
            : AurumTheme.textPrimaryOf(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          Navigator.pop(context);
          item.onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Row(
            children: [
              Icon(item.icon, color: iconColor, size: 24),
              const SizedBox(width: 16),
              Expanded(
                child: Text(item.label,
                    style: TextStyle(
                        color: textColor,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600)),
              ),
              if (item.selected)
                Icon(Icons.check_rounded, color: accent, size: 22),
            ],
          ),
        ),
      ),
    );
  }
}
