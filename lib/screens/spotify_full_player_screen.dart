// ─────────────────────────────────────────────────────────────────
// Astra Music (Aurum) — Proprietary Software
// Copyright (c) 2026 Shivam Sharma. All rights reserved.
// Unauthorized copying, modification, distribution, or use of this
// file, via any medium, is strictly prohibited. See LICENSE.
// ─────────────────────────────────────────────────────────────────

import 'dart:async';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:just_audio/just_audio.dart' show LoopMode;

import '../providers/player_provider.dart';
import '../providers/favorites_provider.dart';
import '../providers/followed_artists_provider.dart';
import '../models/song.dart';
import '../models/artist.dart' show ArtistSource;
import '../models/lyrics.dart' show LyricsResult, LyricLine;
import '../widgets/aurum_artwork.dart';
import '../widgets/swipeable_artwork.dart';
import '../services/audio_prefs.dart';
import '../widgets/aurum_snack.dart';
import '../utils/artwork_palette_cache.dart';
import '../utils/route_drag_dismiss.dart';
import '../widgets/aurum_seek_bar.dart';
import '../widgets/aurum_like_button.dart';
import '../widgets/aurum_play_pause_icon.dart';
import '../widgets/aurum_song_options_sheet.dart' show showAurumSongOptions;
import '../utils/aurum_haptics.dart';
import '../widgets/jam_entry.dart';
import '../services/jam_service.dart';
import '../services/api_service.dart';
import '../services/screenshot_watcher.dart';
import '../widgets/share_song_sheet.dart' show showShareSongSheet;
import '../services/lyrics_translation_handle.dart';
import '../utils/aurum_transitions.dart' show AurumDepthRoute;
import 'artist_screen.dart';
import 'queue_screen.dart';
import 'library_screen.dart' show showAddToPlaylistSheet;
import 'full_player_screen.dart'
    show AurumLyricsPage, shareSong, showSleepTimerForSong;

const Color _kBase = Color(0xFF121212);
const Color _kCard = Color(0xFF232323);
const Color _kGreen = Color(0xFF1ED760);

class SpotifyFullPlayerScreen extends StatefulWidget {
  const SpotifyFullPlayerScreen({super.key});

  @override
  State<SpotifyFullPlayerScreen> createState() =>
      _SpotifyFullPlayerScreenState();
}

class _SpotifyFullPlayerScreenState extends State<SpotifyFullPlayerScreen> {
  final ScrollController _scrollCtrl = ScrollController();
  final ValueNotifier<double> _collapseN = ValueNotifier<double>(0.0);
  final ValueNotifier<Color> _tint = ValueNotifier<Color>(const Color(0xFF2A2A2A));
  final ValueNotifier<bool> _belowFold = ValueNotifier<bool>(false);
  final PullDownDismissController _pull = PullDownDismissController();

  static const double _collapseDistance = 120.0;
  static const double _dismissDistance = 120.0;
  static const double _dismissVelocity = 900.0;

  StreamSubscription<bool>? _shotSub;
  VoidCallback? _closeShot;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    _shotSub = ScreenshotWatcher.stream.listen((_) => _onShot(), onError: (_) {});
  }

  void _onShot() {
    if (!mounted || _closeShot != null) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final song = context.read<PlayerProvider>().currentSong;
    if (song == null) return;
    AurumHaptics.light();
    final overlay = Overlay.of(context, rootOverlay: true);
    late final OverlayEntry entry;
    var done = false;
    void close() {
      if (done) return;
      done = true;
      entry.remove();
      _closeShot = null;
    }

    entry = OverlayEntry(
      builder: (_) => _ShotPrompt(
        song: song,
        onClose: close,
        onShare: () {
          close();
          if (mounted) showShareSongSheet(context, song);
        },
      ),
    );
    _closeShot = close;
    overlay.insert(entry);
  }

  void _onScroll() {
    final off = _scrollCtrl.offset;
    final t = (off / _collapseDistance).clamp(0.0, 1.0);
    if (t != _collapseN.value) _collapseN.value = t;
    final seen = off > 24;
    if (seen != _belowFold.value) _belowFold.value = seen;
  }

  @override
  void dispose() {
    _shotSub?.cancel();
    _closeShot?.call();
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    _collapseN.dispose();
    _tint.dispose();
    _belowFold.dispose();
    super.dispose();
  }

  void _openFullLyrics(BuildContext context) {
    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.black87,
        transitionDuration: const Duration(milliseconds: 260),
        reverseTransitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (_, __, ___) => const _LyricsPageWrapper(),
        transitionsBuilder: (_, animation, __, child) {
          final curved =
              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.05),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  void _openQueue(BuildContext context) {
    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        barrierColor: null,
        transitionDuration: const Duration(milliseconds: 300),
        reverseTransitionDuration: const Duration(milliseconds: 260),
        pageBuilder: (_, __, ___) => const QueueScreen(),
        transitionsBuilder: (ctx, animation, __, child) => SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 1),
            end: Offset.zero,
          ).animate(routeDragCurve(ctx, animation)),
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Selector<PlayerProvider, String?>(
      selector: (_, p) => p.currentSong?.id,
      builder: (context, _, __) {
        final player = context.read<PlayerProvider>();
        final song = player.currentSong;
        if (song == null) {
          return const Scaffold(
            backgroundColor: _kBase,
            body: SizedBox.shrink(),
          );
        }
        final bottomInset = MediaQuery.paddingOf(context).bottom;

        return Scaffold(
          backgroundColor: _kBase,
          body: PullDownDismiss(
            controller: _pull,
            scrollController: _scrollCtrl,
            dismissDistance: _dismissDistance,
            dismissVelocity: _dismissVelocity,
            child: Stack(
              children: [
                _BackgroundGlow(
                  artworkUrl: AurumArtwork.upgradeForFullPlayer(song.artworkUrl),
                  tintOut: _tint,
                ),
                SafeArea(
                  bottom: false,
                  child: Column(
                    children: [
                      ValueListenableBuilder<double>(
                        valueListenable: _collapseN,
                        builder: (context, collapseT, _) => _CollapsingHeader(
                          collapseT: collapseT,
                          song: song,
                          onClose: () => Navigator.of(context).maybePop(),
                          onMore: () => showAurumSongOptions(
                            context,
                            song,
                            showPlayerTools: true,
                          ),
                        ),
                      ),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            const double peek = 64.0;
                            final double page1H = (constraints.maxHeight - peek)
                                .clamp(0.0, double.infinity)
                                .toDouble();
                            return SingleChildScrollView(
                              controller: _scrollCtrl,
                              physics: _pull.physics,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    height: page1H,
                                    child: _PlayerPage(
                                      player: player,
                                      song: song,
                                      onOpenQueue: () => _openQueue(context),
                                    ),
                                  ),
                                  _LyricsPreviewCard(
                                    key: ValueKey('lyr_${song.id}'),
                                    player: player,
                                    tint: _tint,
                                    onOpenFullScreen: () =>
                                        _openFullLyrics(context),
                                  ),
                                  const SizedBox(height: 20),
                                  _AboutArtistCard(
                                    key: ValueKey('about_${song.id}'),
                                    song: song,
                                    gate: _belowFold,
                                  ),
                                  const SizedBox(height: 14),
                                  _CreditsCard(
                                    key: ValueKey('credits_${song.id}'),
                                    song: song,
                                    gate: _belowFold,
                                  ),
                                  SizedBox(height: 32 + bottomInset),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _LyricsPageWrapper extends StatelessWidget {
  const _LyricsPageWrapper();

  @override
  Widget build(BuildContext context) {
    return Selector<PlayerProvider, Song?>(
      selector: (_, p) => p.currentSong,
      builder: (context, song, _) {
        final favorites = context.watch<FavoritesProvider>();
        return Scaffold(
          backgroundColor: const Color(0xFF121212),
          body: Stack(
            children: [
              if (song != null)
                _BackgroundGlow(
                  artworkUrl: AurumArtwork.upgradeForFullPlayer(
                      song.artworkUrl),
                  solid: true,
                ),
              SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 6, 12, 10),
                      child: Row(
                        children: [
                          IconButton(
                            icon: const Icon(
                                Icons.keyboard_arrow_down_rounded,
                                color: Colors.white,
                                size: 28),
                            onPressed: () => Navigator.of(context).maybePop(),
                          ),
                          if (song != null) ...[
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: AurumArtwork(
                                url: song.artworkUrl,
                                size: 40,
                                borderRadius: 6,
                              ),
                            ),
                            const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: song == null
                                ? const Text(
                                    'Lyrics',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  )
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        song.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        song.artist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white60,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                          if (song != null) ...[
                            AurumLikeButton(
                              isLiked: favorites.isFavorite(song.id),
                              size: 22,
                              likedColor: const Color(0xFF1ED760),
                              unlikedColor: Colors.white,
                              onTap: () {
                                AurumHaptics.light();
                                favorites.toggleFavorite(song);
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.more_vert_rounded,
                                  color: Colors.white, size: 22),
                              onPressed: () => showAurumSongOptions(
                                context,
                                song,
                                showPlayerTools: true,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const Expanded(child: AurumLyricsPage(onDarkBackdrop: true)),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _BackgroundGlow extends StatefulWidget {
  final String artworkUrl;
  final ValueNotifier<Color>? tintOut;
  final bool solid;
  const _BackgroundGlow({
    required this.artworkUrl,
    this.tintOut,
    this.solid = false,
  });

  @override
  State<_BackgroundGlow> createState() => _BackgroundGlowState();
}

class _BackgroundGlowState extends State<_BackgroundGlow> {
  static const Color _neutral = Color(0xFF2A2A2A);

  Color _tint = _neutral;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant _BackgroundGlow old) {
    super.didUpdateWidget(old);
    if (old.artworkUrl != widget.artworkUrl) _resolve();
  }

  Color _pick(ArtworkPalette p) {
    final raw =
        p.gradientColors.isNotEmpty ? p.gradientColors.first : p.dominant;
    final hsv = HSVColor.fromColor(raw);

    if (hsv.saturation < 0.12) {
      final v = (0.16 + hsv.value * 0.10).clamp(0.16, 0.26).toDouble();
      return HSVColor.fromAHSV(1.0, hsv.hue, 0.0, v).toColor();
    }

    final sat = (hsv.saturation * 0.88).clamp(0.30, 0.82).toDouble();
    final val = (hsv.value * 0.62).clamp(0.20, 0.50).toDouble();
    return HSVColor.fromAHSV(1.0, hsv.hue, sat, val).toColor();
  }

  void _apply(Color c) {
    if (!mounted || c == _tint) return;
    setState(() => _tint = c);
    final out = widget.tintOut;
    if (out != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) out.value = c;
      });
    }
  }

  Future<void> _resolve() async {
    final url = widget.artworkUrl;
    if (url.isEmpty) return;

    final cached = ArtworkPaletteCache.peek(url);
    if (cached != null) {
      _apply(_pick(cached));
      return;
    }
    ArtworkPaletteCache.getFast(url).then((fast) {
      if (!mounted || widget.artworkUrl != url || fast == null) return;
      _apply(_pick(fast));
    });
    try {
      final full = await ArtworkPaletteCache.get(url);
      if (!mounted || widget.artworkUrl != url) return;
      _apply(_pick(full));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: RepaintBoundary(
        child: TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: _tint),
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeOut,
          builder: (context, color, _) {
            final c = color ?? _tint;
            if (widget.solid) return ColoredBox(color: _lyricsSolid(c));
            return DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [c, Color.lerp(c, _kBase, 0.5)!, _kBase],
                  stops: const [0.0, 0.38, 0.85],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _CollapsingHeader extends StatelessWidget {
  final double collapseT;
  final Song song;
  final VoidCallback onClose;
  final VoidCallback onMore;

  const _CollapsingHeader({
    required this.collapseT,
    required this.song,
    required this.onClose,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final expandedOpacity = (1 - collapseT * 1.6).clamp(0.0, 1.0);
    final collapsedOpacity = ((collapseT - 0.35) / 0.65).clamp(0.0, 1.0);
    return SizedBox(
      height: 64,
      child: Stack(
        children: [
          if (expandedOpacity > 0)
            Opacity(
              opacity: expandedOpacity,
              child: IgnorePointer(
                ignoring: collapseT > 0.5,
                child: _ExpandedHeaderRow(
                    onClose: onClose, song: song, onMore: onMore),
              ),
            ),
          if (collapsedOpacity > 0)
            Opacity(
              opacity: collapsedOpacity,
              child: IgnorePointer(
                ignoring: collapseT < 0.5,
                child: _CollapsedHeaderRow(song: song, onMore: onMore),
              ),
            ),
        ],
      ),
    );
  }
}

class _ExpandedHeaderRow extends StatelessWidget {
  final VoidCallback onClose;
  final VoidCallback onMore;
  final Song song;
  const _ExpandedHeaderRow(
      {required this.onClose, required this.song, required this.onMore});

  @override
  Widget build(BuildContext context) {
    final sub = song.album.trim().isNotEmpty ? song.album.trim() : song.title;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.keyboard_arrow_down_rounded,
                color: Colors.white, size: 32),
            onPressed: onClose,
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Now playing',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  sub,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.more_vert_rounded,
                color: Colors.white, size: 24),
            onPressed: onMore,
          ),
        ],
      ),
    );
  }
}

class _CollapsedHeaderRow extends StatelessWidget {
  final Song song;
  final VoidCallback onMore;
  const _CollapsedHeaderRow({required this.song, required this.onMore});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: AurumArtwork(url: song.artworkUrl, size: 44, borderRadius: 6),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  song.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white60,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          _LikeButton(song: song, size: 22),
          IconButton(
            icon: const Icon(Icons.more_vert_rounded,
                color: Colors.white, size: 22),
            onPressed: onMore,
          ),
        ],
      ),
    );
  }
}

class _LikeButton extends StatelessWidget {
  final Song song;
  final double size;
  const _LikeButton({required this.song, required this.size});

  @override
  Widget build(BuildContext context) {
    return Selector<FavoritesProvider, bool>(
      selector: (_, f) => f.isFavorite(song.id),
      builder: (context, liked, _) => AurumLikeButton(
        isLiked: liked,
        size: size,
        likedColor: _kGreen,
        unlikedColor: Colors.white,
        onTap: () {
          AurumHaptics.light();
          context.read<FavoritesProvider>().toggleFavorite(song);
        },
      ),
    );
  }
}

class _PlayerPage extends StatelessWidget {
  final PlayerProvider player;
  final Song song;
  final VoidCallback onOpenQueue;
  const _PlayerPage({
    required this.player,
    required this.song,
    required this.onOpenQueue,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) {
              const double sideMargin = 24.0;
              const double vPad = 8.0;
              final double byWidth = c.maxWidth - sideMargin * 2;
              final double byHeight = c.maxHeight - vPad * 2;
              final double side = (byWidth < byHeight ? byWidth : byHeight)
                  .clamp(0.0, 4000.0)
                  .toDouble();
              return Center(
                child: ValueListenableBuilder<bool>(
                  valueListenable: AudioPrefs.swipeToChangeNotifier,
                  builder: (context, swipeEnabled, _) => SwipeableArtwork(
                    player: player,
                    song: song,
                    side: side,
                    enabled: swipeEnabled,
                    cardBuilder: (_, cardSong) => DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x66000000),
                            blurRadius: 26,
                            offset: Offset(0, 12),
                          ),
                        ],
                      ),
                      child: AurumArtwork(
                        url: AurumArtwork.upgradeForFullPlayer(
                            cardSong?.artworkUrl ?? ''),
                        size: side,
                        borderRadius: 10,
                        fadeIn: false,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        _TitleRow(song: song),
        _ControlsBlock(player: player),
        _IconActionsRow(
          player: player,
          song: song,
          onOpenQueue: onOpenQueue,
        ),
        const SizedBox(height: 6),
      ],
    );
  }
}

class _TitleRow extends StatelessWidget {
  final Song song;
  const _TitleRow({required this.song});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 16, 0),
      child: Row(
        children: [
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              switchInCurve: Curves.easeOut,
              switchOutCurve: Curves.easeIn,
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.centerLeft,
                children: [...previous, if (current != null) current],
              ),
              child: Column(
              key: ValueKey(song.id),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  song.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white60,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
            ),
          ),
          const SizedBox(width: 8),
          _LikeButton(song: song, size: 28),
        ],
      ),
    );
  }
}

class _ControlsBlock extends StatelessWidget {
  final PlayerProvider player;
  const _ControlsBlock({required this.player});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        children: [
          AurumSeekBar(
            player: player,
            hPad: 24,
            activeColor: Colors.white,
            inactiveColor: Colors.white24,
            timeColor: Colors.white60,
          ),
          const SizedBox(height: 4),
          Selector<PlayerProvider, (bool, bool, LoopMode, bool)>(
            selector: (_, p) => (p.isPlaying, p.isLoading, p.loopMode, p.shuffle),
            builder: (context, s, _) {
              final loop = s.$3;
              final shuffle = s.$4;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      icon: Icon(
                        Icons.shuffle_rounded,
                        size: 24,
                        color: shuffle ? _kGreen : Colors.white70,
                      ),
                      onPressed: () {
                        AurumHaptics.light();
                        player.toggleShuffle();
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.skip_previous_rounded,
                          color: Colors.white, size: 40),
                      onPressed: () {
                        AurumHaptics.light();
                        player.skipPrev();
                      },
                    ),
                    _PlayPauseButton(player: player, loading: s.$2),
                    IconButton(
                      icon: const Icon(Icons.skip_next_rounded,
                          color: Colors.white, size: 40),
                      onPressed: () {
                        AurumHaptics.light();
                        player.skipNext();
                      },
                    ),
                    IconButton(
                      icon: Icon(
                        loop == LoopMode.one
                            ? Icons.repeat_one_rounded
                            : Icons.repeat_rounded,
                        size: 24,
                        color: loop == LoopMode.off ? Colors.white70 : _kGreen,
                      ),
                      onPressed: () {
                        AurumHaptics.light();
                        player.toggleLoop();
                      },
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _PlayPauseButton extends StatelessWidget {
  final PlayerProvider player;
  final bool loading;
  const _PlayPauseButton({required this.player, required this.loading});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 66,
      height: 66,
      child: Material(
        color: Colors.white,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () {
            AurumHaptics.medium();
            player.togglePlay();
          },
          child: Center(
            child: loading
                ? const SizedBox(
                    width: 26,
                    height: 26,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.8,
                      color: Colors.black,
                    ),
                  )
                : AurumPlayPauseIcon(
                    isPlaying: player.isPlaying,
                    color: Colors.black,
                    size: 32,
                  ),
          ),
        ),
      ),
    );
  }
}

class _IconActionsRow extends StatelessWidget {
  final PlayerProvider player;
  final Song song;
  final VoidCallback onOpenQueue;
  const _IconActionsRow({
    required this.player,
    required this.song,
    required this.onOpenQueue,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              ListenableBuilder(
                listenable: JamService.instance,
                builder: (context, _) => IconButton(
                  tooltip: 'Jam',
                  icon: JamConnectIcon(
                    size: 22,
                    color: JamService.instance.inRoom ? _kGreen : Colors.white70,
                  ),
                  onPressed: () => openJamPage(context),
                ),
              ),
              IconButton(
                tooltip: 'Sleep timer',
                icon: const Icon(Icons.timer_outlined,
                    color: Colors.white70, size: 22),
                onPressed: () => showSleepTimerForSong(context, player),
              ),
            ],
          ),
          Row(
            children: [
              IconButton(
                tooltip: 'Share',
                icon: const Icon(Icons.share_outlined,
                    color: Colors.white70, size: 22),
                onPressed: () {
                  AurumHaptics.light();
                  shareSong(context, song);
                },
              ),
              IconButton(
                tooltip: 'Add to playlist',
                icon: const Icon(Icons.playlist_add_rounded,
                    color: Colors.white70, size: 26),
                onPressed: () {
                  AurumHaptics.light();
                  showAddToPlaylistSheet(context, song);
                },
              ),
              IconButton(
                tooltip: 'Up next',
                icon: const Icon(Icons.queue_music_rounded,
                    color: Colors.white70, size: 25),
                onPressed: onOpenQueue,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

Color _lyricsSolid(Color tint) {
  final hsv = HSVColor.fromColor(tint);
  if (hsv.saturation < 0.12) return const Color(0xFF3A3A3A);
  final v = (hsv.value * 1.3 + 0.1).clamp(0.38, 0.6).toDouble();
  final sat = hsv.saturation.clamp(0.4, 0.85).toDouble();
  return HSVColor.fromAHSV(1.0, hsv.hue, sat, v).toColor();
}

class _LyricsPreviewCard extends StatefulWidget {
  final PlayerProvider player;
  final ValueListenable<Color> tint;
  final VoidCallback onOpenFullScreen;
  const _LyricsPreviewCard({
    super.key,
    required this.player,
    required this.tint,
    required this.onOpenFullScreen,
  });

  @override
  State<_LyricsPreviewCard> createState() => _LyricsPreviewCardState();
}

class _LyricsPreviewCardState extends State<_LyricsPreviewCard> {
  static const double _peekHeight = 200.0;

  bool _loading = true;
  LyricsResult? _result;
  String? _loadedForSongId;
  final LyricsTranslationHandle _tr = LyricsTranslationHandle();

  @override
  void initState() {
    super.initState();
    _tr.addListener(_onTr);
    _loadDebounced();
  }

  Timer? _loadTimer;

  /// Lyrics are far below the artwork; don't hit the network / rebuild
  /// while the user is still swiping through songs.
  void _loadDebounced() {
    _loadTimer?.cancel();
    _loadTimer = Timer(const Duration(milliseconds: 400), () {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _loadTimer?.cancel();
    _tr.removeListener(_onTr);
    _tr.dispose();
    super.dispose();
  }

  void _onTr() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final song = widget.player.currentSong;
    if (song == null) return;
    _loadedForSongId = song.id;
    _tr.update(song: song, result: null);
    try {
      final result = await widget.player.fetchSyncedLyrics();
      if (!mounted || _loadedForSongId != song.id) return;
      setState(() {
        _result = result;
        _loading = false;
      });
      _tr.update(song: song, result: result.hasAny ? result : null);
    } catch (_) {
      if (!mounted || _loadedForSongId != song.id) return;
      setState(() {
        _result = null;
        _loading = false;
      });
    }
  }

  String _plainPeek(LyricsResult r) {
    final src = r.plain!.split('\n');
    final out = <String>[];
    for (var i = 0; i < src.length && out.length < 5; i++) {
      if (src[i].trim().isEmpty) continue;
      out.add(_tr.lineAt(i) ?? src[i].trim());
    }
    return out.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.player.currentSong;
    if (song != null &&
        _loadedForSongId != null &&
        _loadedForSongId != song.id) {
      _loading = true;
      _result = null;
      _loadedForSongId = song.id;
      _loadDebounced();
    }

    final result = _result;
    final hasLyrics = result?.hasAny ?? false;
    final hasSynced = result?.hasSynced ?? false;
    final busy = _loading || _tr.pending;

    return ValueListenableBuilder<Color>(
      valueListenable: widget.tint,
      builder: (context, tint, child) => TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: _lyricsSolid(tint)),
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeOut,
        child: child,
        builder: (context, animated, child) => Container(
          height: _peekHeight,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 0),
          decoration: BoxDecoration(
            color: animated,
            borderRadius: BorderRadius.circular(16),
          ),
          child: child,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: (busy || !hasLyrics) ? null : widget.onOpenFullScreen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      'Lyrics',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    if (busy)
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white54,
                        ),
                      )
                    else if (hasLyrics)
                      Text(
                        'Show',
                        style: TextStyle(
                          color: Colors.white.withOpacity(0.7),
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: busy
                      ? const SizedBox.shrink()
                      : !hasLyrics
                          ? const Center(
                              child: Text(
                                'Lyrics not found',
                                style: TextStyle(
                                  color: Colors.white54,
                                  fontSize: 14,
                                ),
                              ),
                            )
                          : hasSynced
                              ? _LivePeekLines(result: result!, handle: _tr)
                              : Align(
                                  alignment: Alignment.topLeft,
                                  child: Text(
                                    _plainPeek(result!),
                                    maxLines: 5,
                                    overflow: TextOverflow.fade,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      height: 1.5,
                                    ),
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

class _LivePeekLines extends StatefulWidget {
  final LyricsResult result;
  final LyricsTranslationHandle handle;
  const _LivePeekLines({required this.result, required this.handle});

  @override
  State<_LivePeekLines> createState() => _LivePeekLinesState();
}

class _LivePeekLinesState extends State<_LivePeekLines> {
  static const double _plainExtent = 34.0;
  static const double _pairExtent = 56.0;

  double get _lineExtent =>
      (widget.handle.active != null && !widget.handle.onlyConverted)
          ? _pairExtent
          : _plainExtent;

  final ScrollController _ctrl = ScrollController();
  int _lastActive = -2;
  double _lastExt = 0;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _glideTo(int active) {
    if (!_ctrl.hasClients) return;
    final target = ((active - 1) * _lineExtent)
        .clamp(0.0, _ctrl.position.maxScrollExtent)
        .toDouble();
    _ctrl.animateTo(
      target,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final lines = widget.result.synced!;
    final active = context.select<PlayerProvider, int>(
        (p) => widget.result.activeIndexFor(p.position));

    if (_lastExt != _lineExtent) {
      _lastExt = _lineExtent;
      _lastActive = -2;
    }
    if (active != _lastActive) {
      _lastActive = active;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _glideTo(active < 0 ? 0 : active);
      });
    }

    return ShaderMask(
      shaderCallback: (rect) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.white, Colors.white, Colors.transparent],
        stops: [0.0, 0.7, 1.0],
      ).createShader(rect),
      blendMode: BlendMode.dstIn,
      child: ListView.builder(
        controller: _ctrl,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        itemExtent: _lineExtent,
        itemCount: lines.length,
        itemBuilder: (context, i) {
          final isActive = i == active;
          final isPast = active >= 0 && i < active;
          final raw = lines[i].text.trim();
          final conv = raw.isEmpty ? null : widget.handle.lineAt(i);
          final only = widget.handle.onlyConverted;
          final mainText = raw.isEmpty ? '♪' : ((only && conv != null) ? conv : raw);
          final sub = (!only && conv != null && conv.toLowerCase() != raw.toLowerCase())
              ? conv
              : null;
          final mainColor = isActive
              ? Colors.white
              : Colors.white.withOpacity(isPast ? 0.38 : 0.6);
          return Align(
            alignment: Alignment.centerLeft,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  child: AnimatedDefaultTextStyle(
                    key: ValueKey(mainText),
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOut,
                    style: TextStyle(
                      color: mainColor,
                      fontSize: isActive ? 17 : 15.5,
                      fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                      height: 1.2,
                    ),
                    child: Text(
                      mainText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (sub != null)
                  TweenAnimationBuilder<double>(
                    key: ValueKey(sub),
                    tween: Tween(begin: 0.0, end: 1.0),
                    duration: const Duration(milliseconds: 420),
                    curve: Curves.easeOutCubic,
                    builder: (_, v, child) => Opacity(
                      opacity: v,
                      child: Transform.translate(
                          offset: Offset(0, (1 - v) * 8), child: child),
                    ),
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOut,
                      style: TextStyle(
                        color: Colors.white.withOpacity(
                            isActive ? 0.78 : (isPast ? 0.26 : 0.42)),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                      ),
                      child: Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ArtistInfo {
  final String? id;
  final String? imageUrl;
  final int listeners;
  final String bio;
  final bool verified;
  final bool monthly;
  const _ArtistInfo({
    this.id,
    this.imageUrl,
    this.listeners = 0,
    this.bio = '',
    this.verified = false,
    this.monthly = true,
  });
}

class _ArtistResolver {
  static final Map<String, Future<_ArtistInfo>> _cache = {};

  static Future<_ArtistInfo> _put(
      String key, Future<_ArtistInfo> Function() run) {
    final hit = _cache[key];
    if (hit != null) return hit;
    if (_cache.length > 40) _cache.remove(_cache.keys.first);
    final f = run();
    _cache[key] = f;
    f.then((v) {
      if (v.id == null) _cache.remove(key);
    }).catchError((_) {
      _cache.remove(key);
    });
    return f;
  }

  static Future<_ArtistInfo> light(String name, String? knownId) =>
      _put('l|$name|$knownId', () async {
        try {
          final results = await ApiService.searchArtists(name, limit: 3)
              .timeout(const Duration(seconds: 8));
          ArtistSimple? pick;
          final lower = name.trim().toLowerCase();
          for (final r in results) {
            if (r.name.trim().toLowerCase() == lower) {
              pick = r;
              break;
            }
          }
          pick ??= results.isNotEmpty ? results.first : null;
          return _ArtistInfo(
            id: knownId ?? pick?.id,
            imageUrl: (pick != null && pick.imageUrl.isNotEmpty)
                ? pick.imageUrl
                : null,
          );
        } catch (_) {
          return _ArtistInfo(id: knownId);
        }
      });

  static Future<_ArtistInfo> deep(String name, String? knownId) =>
      _put('d|$name|$knownId', () async {
        final base = await light(name, knownId);
        final id = base.id;
        if (id == null) return base;
        try {
          final a = await ApiService.fetchArtist(id, songCount: 5, albumCount: 1)
              .timeout(const Duration(seconds: 12));
          if (a == null) return base;
          final banner = a.bannerUrl;
          final img = (banner != null && banner.isNotEmpty)
              ? banner
              : (a.imageUrl.isNotEmpty ? a.imageUrl : base.imageUrl);
          return _ArtistInfo(
            id: id,
            imageUrl: img,
            listeners: a.followerCount,
            bio: _cleanBio(a.bio),
            verified: a.isVerified,
            monthly: a.source == ArtistSource.youtube,
          );
        } catch (_) {
          return base;
        }
      });

  static String _cleanBio(String raw) {
    return raw
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}

final RegExp _artistSplit = RegExp(
  r'\s*(?:,|&|/|\bfeat\.?\b|\bft\.?\b|\bx\b|\bvs\.?\b)\s*',
  caseSensitive: false,
);

List<String> _splitArtistNames(String raw) {
  final parts = raw
      .split(_artistSplit)
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  return parts.isEmpty ? [raw.trim()] : parts;
}

String? _knownIdFor(Song song, String name) =>
    name.trim().toLowerCase() == song.artist.trim().toLowerCase()
        ? song.artistChannelId
        : null;

String _fmtCount(int n) {
  String t(double v) {
    final s = v.toStringAsFixed(1);
    return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
  }

  if (n >= 1000000000) return '${t(n / 1000000000)}B';
  if (n >= 1000000) return '${t(n / 1000000)}M';
  if (n >= 1000) return '${t(n / 1000)}K';
  return '$n';
}

void _openArtist(BuildContext context, String name, String? id) {
  AurumHaptics.selection();
  AurumDepthRoute.to(context, ArtistScreen(artistId: id, artistName: name));
}

class _FollowButton extends StatelessWidget {
  final String? id;
  final String name;
  final String imageUrl;
  const _FollowButton({
    required this.id,
    required this.name,
    required this.imageUrl,
  });

  @override
  Widget build(BuildContext context) {
    final artistId = id;
    final enabled = artistId != null && artistId.isNotEmpty;
    return Selector<FollowedArtistsProvider, bool>(
      selector: (_, p) => enabled && p.isFollowing(artistId!),
      builder: (context, following, _) {
        return Opacity(
          opacity: enabled ? 1 : 0.4,
          child: Material(
            color: Colors.transparent,
            shape: StadiumBorder(
              side: BorderSide(
                color: following ? Colors.white : Colors.white54,
                width: 1.2,
              ),
            ),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: !enabled
                  ? null
                  : () async {
                      AurumHaptics.light();
                      final p = context.read<FollowedArtistsProvider>();
                      final was = p.isFollowing(artistId!);
                      await p.toggleFollow(
                        artistId: artistId!,
                        name: name,
                        imageUrl: imageUrl,
                      );
                      if (!context.mounted) return;
                      AurumSnack.show(
                        context,
                        was ? 'Unfollowed $name' : 'Following $name',
                      );
                    },
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                child: Text(
                  following ? 'Following' : 'Follow',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _AboutArtistCard extends StatefulWidget {
  final Song song;
  final ValueListenable<bool> gate;
  const _AboutArtistCard({super.key, required this.song, required this.gate});

  @override
  State<_AboutArtistCard> createState() => _AboutArtistCardState();
}

class _AboutArtistCardState extends State<_AboutArtistCard> {
  late final String _name = _splitArtistNames(widget.song.artist).first;
  late final String? _knownId = _knownIdFor(widget.song, _name);
  _ArtistInfo? _info;
  bool _started = false;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    if (widget.gate.value) {
      _load();
    } else {
      widget.gate.addListener(_onGate);
    }
  }

  void _onGate() {
    if (widget.gate.value) {
      widget.gate.removeListener(_onGate);
      _load();
    }
  }

  @override
  void dispose() {
    widget.gate.removeListener(_onGate);
    super.dispose();
  }

  Future<void> _load() async {
    if (_started) return;
    _started = true;
    final info = await _ArtistResolver.deep(_name, _knownId);
    if (!mounted) return;
    setState(() => _info = info);
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final img = (info?.imageUrl != null && info!.imageUrl!.isNotEmpty)
        ? info.imageUrl!
        : AurumArtwork.upgradeForFullPlayer(widget.song.artworkUrl);
    final bio = info?.bio ?? '';
    const cut = 150;
    final longBio = bio.length > cut;
    String shortBio = bio;
    if (longBio) {
      final sp = bio.lastIndexOf(' ', cut);
      shortBio = '${bio.substring(0, sp > 60 ? sp : cut)}… ';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: ColoredBox(
          color: _kCard,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTap: () => _openArtist(context, _name, info?.id ?? _knownId),
                child: AspectRatio(
                  aspectRatio: 1.5,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AurumArtwork(
                        url: img,
                        size: double.infinity,
                        borderRadius: 0,
                      ),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.center,
                            colors: [Color(0x99000000), Color(0x00000000)],
                          ),
                        ),
                      ),
                      const Positioned(
                        left: 20,
                        top: 18,
                        child: Text(
                          'About the artist',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 16, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      _name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 24,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  if (info?.verified ?? false) ...[
                                    const SizedBox(width: 6),
                                    const Icon(Icons.verified_rounded,
                                        color: Color(0xFF7BE3A0), size: 20),
                                  ],
                                ],
                              ),
                              if (info != null && info.listeners > 0) ...[
                                const SizedBox(height: 3),
                                Text(
                                  '${_fmtCount(info.listeners)} '
                                  '${info.monthly ? 'monthly listeners' : 'followers'}',
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        _FollowButton(
                          id: info?.id ?? _knownId,
                          name: _name,
                          imageUrl: info?.imageUrl ?? '',
                        ),
                      ],
                    ),
                    if (bio.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: longBio
                            ? () => setState(() => _expanded = !_expanded)
                            : null,
                        child: AnimatedSize(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOut,
                          alignment: Alignment.topCenter,
                          child: Text.rich(
                            TextSpan(
                              style: const TextStyle(
                                color: Colors.white60,
                                fontSize: 15,
                                height: 1.4,
                                fontWeight: FontWeight.w500,
                              ),
                              children: [
                                TextSpan(
                                    text: (!longBio || _expanded)
                                        ? bio
                                        : shortBio),
                                if (longBio)
                                  TextSpan(
                                    text: _expanded ? '  show less' : 'see more',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CreditsCard extends StatelessWidget {
  final Song song;
  final ValueListenable<bool> gate;
  const _CreditsCard({super.key, required this.song, required this.gate});

  @override
  Widget build(BuildContext context) {
    final names = _splitArtistNames(song.artist);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: _kCard,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 16, 8),
          child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Credits',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            for (final n in names)
              _CreditRow(
                key: ValueKey('cr_$n'),
                name: n,
                knownId: _knownIdFor(song, n),
                gate: gate,
              ),
          ],
        ),
        ),
      ),
    );
  }
}

class _CreditRow extends StatefulWidget {
  final String name;
  final String? knownId;
  final ValueListenable<bool> gate;
  const _CreditRow({
    super.key,
    required this.name,
    required this.knownId,
    required this.gate,
  });

  @override
  State<_CreditRow> createState() => _CreditRowState();
}

class _CreditRowState extends State<_CreditRow> {
  _ArtistInfo? _info;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    if (widget.gate.value) {
      _load();
    } else {
      widget.gate.addListener(_onGate);
    }
  }

  void _onGate() {
    if (widget.gate.value) {
      widget.gate.removeListener(_onGate);
      _load();
    }
  }

  @override
  void dispose() {
    widget.gate.removeListener(_onGate);
    super.dispose();
  }

  Future<void> _load() async {
    if (_started) return;
    _started = true;
    final info = await _ArtistResolver.light(widget.name, widget.knownId);
    if (!mounted) return;
    setState(() => _info = info);
  }

  @override
  Widget build(BuildContext context) {
    final id = _info?.id ?? widget.knownId;
    return InkWell(
      onTap: () => _openArtist(context, widget.name, id),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'Main Artist',
                    style: TextStyle(
                      color: Colors.white60,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            _FollowButton(
              id: id,
              name: widget.name,
              imageUrl: _info?.imageUrl ?? '',
            ),
          ],
        ),
      ),
    );
  }
}


class _ShotPrompt extends StatefulWidget {
  final Song song;
  final VoidCallback onShare;
  final VoidCallback onClose;
  const _ShotPrompt({
    required this.song,
    required this.onShare,
    required this.onClose,
  });

  @override
  State<_ShotPrompt> createState() => _ShotPromptState();
}

class _ShotPromptState extends State<_ShotPrompt>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  )..forward();
  late final Animation<double> _a =
      CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
  Timer? _timer;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 6), _dismiss);
  }

  Future<void> _dismiss() async {
    if (_closing || !mounted) return;
    _closing = true;
    _timer?.cancel();
    await _c.reverse();
    widget.onClose();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Positioned(
      left: 16,
      right: 16,
      bottom: bottom + 20,
      child: AnimatedBuilder(
        animation: _a,
        builder: (context, child) => Opacity(
          opacity: _a.value,
          child: Transform.translate(
            offset: Offset(0, (1 - _a.value) * 36),
            child: child,
          ),
        ),
        child: GestureDetector(
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) > 200) _dismiss();
          },
          child: Material(
            color: const Color(0xFF2A2A2A),
            elevation: 8,
            shadowColor: Colors.black,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onShare,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
                child: Row(
                  children: [
                    AurumArtwork(
                      url: widget.song.artworkUrl,
                      size: 52,
                      borderRadius: 8,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Share this song',
                            style: TextStyle(
                              color: Colors.white60,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            widget.song.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 9),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.all(Radius.circular(20)),
                      ),
                      child: const Text(
                        'Share',
                        style: TextStyle(
                          color: Colors.black,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
