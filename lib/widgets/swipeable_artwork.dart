// ─────────────────────────────────────────────────────────────────
// Astra Music (Aurum) — Proprietary Software
// Copyright (c) 2026 Shivam Sharma. All rights reserved.
// Unauthorized copying, modification, distribution, or use of this
// file, via any medium, is strictly prohibited. See LICENSE.
// ─────────────────────────────────────────────────────────────────

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../models/song.dart';
import '../providers/player_provider.dart';
import '../services/audio_prefs.dart';
import '../utils/artwork_palette_cache.dart';
import 'aurum_artwork.dart';
import '../utils/aurum_haptics.dart';
import '../utils/aurum_motion.dart';

/// Swipeable thumbnail carousel (previous | current | next).
///
/// Only the thumbnails move, 1:1 with the finger. Dragging never rebuilds
/// widgets: each card is a cached [RepaintBoundary] that is just translated.
/// The song changes the moment the finger lifts.
class SwipeableArtwork extends StatefulWidget {
  final PlayerProvider player;
  final Song song;
  final double side;
  final bool enabled;
  final Widget Function(BuildContext context, Song? song) cardBuilder;
  final Widget? overlay;
  final VoidCallback? onSkipBlocked;

  const SwipeableArtwork({
    super.key,
    required this.player,
    required this.song,
    required this.side,
    required this.cardBuilder,
    this.enabled = true,
    this.overlay,
    this.onSkipBlocked,
  });

  @override
  State<SwipeableArtwork> createState() => _SwipeableArtworkState();
}

class _SwipeableArtworkState extends State<SwipeableArtwork>
    with SingleTickerProviderStateMixin {
  static const double _flingVelocity = 300;
  static const double _edgeResistance = 0.25;
  static final SpringDescription _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 700,
    ratio: 1,
  );

  late final AnimationController _offset =
      AnimationController.unbounded(vsync: this);

  late Song _current = widget.song;
  Song? _prev;
  Song? _next;
  bool _shuffle = false;
  bool _playing = false;

  double _stride = 400;
  double _drag = 0;
  double _moved = 0;
  bool _dragging = false;

  /// +1 = next, -1 = previous, 0 = no swipe waiting for the engine.
  int _pendingDir = 0;
  double _velocity = 0;
  Timer? _pendingTimer;
  Timer? _warmTimer;
  final Set<String> _preloaded = <String>{};

  @override
  void initState() {
    super.initState();
    _readNeighbours();
    widget.player.addListener(_onPlayer);
    WidgetsBinding.instance.addPostFrameCallback((_) => _preloadAround());
  }

  @override
  void didUpdateWidget(SwipeableArtwork old) {
    super.didUpdateWidget(old);
    if (old.player != widget.player) {
      old.player.removeListener(_onPlayer);
      widget.player.addListener(_onPlayer);
    }
    _onPlayer();
  }

  @override
  void dispose() {
    widget.player.removeListener(_onPlayer);
    _pendingTimer?.cancel();
    _warmTimer?.cancel();
    _offset.dispose();
    super.dispose();
  }

  void _readNeighbours() {
    final p = widget.player;
    _current = p.currentSong ?? widget.song;
    _shuffle = p.shuffle;
    _playing = p.isPlaying;
    final q = p.queue;
    final i = p.currentIndex;
    Song? prev;
    Song? next;
    if (!_shuffle && i >= 0 && i < q.length && q[i].id == _current.id) {
      if (i > 0) prev = q[i - 1];
      if (i + 1 < q.length) next = q[i + 1];
    }
    if (prev?.id == _current.id) prev = null;
    if (next?.id == _current.id || next?.id == prev?.id) next = null;
    _prev = prev;
    _next = next;
  }

  void _onPlayer() {
    if (!mounted) return;
    final oldCurrent = _current;
    final oldPrev = _prev;
    final oldNext = _next;
    final oldShuffle = _shuffle;
    final oldPlaying = _playing;
    _readNeighbours();

    final songChanged = oldCurrent.id != _current.id;
    final changed = songChanged ||
        oldCurrent.artworkUrl != _current.artworkUrl ||
        oldPrev?.id != _prev?.id ||
        oldNext?.id != _next?.id ||
        oldShuffle != _shuffle ||
        oldPlaying != _playing;
    if (!changed) return;

    if (songChanged) {
      final dir = _current.id == oldNext?.id
          ? 1
          : _current.id == oldPrev?.id
              ? -1
              : _pendingDir;
      _clearPending();
      // A song change under the finger (auto-advance) ends that drag.
      _dragging = false;
      _offset.stop();
      if (dir != 0 && AurumMotion.enabled) {
        _offset.value = (_offset.value + dir * _stride)
            .clamp(-2 * _stride, 2 * _stride)
            .toDouble();
        _settle(0, _velocity);
      } else {
        _offset.value = 0;
      }
      _velocity = 0;
    }
    setState(() {});
    if (songChanged || oldNext?.id != _next?.id || oldPrev?.id != _prev?.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _preloadAround());
    }
  }

  /// Decode the artwork of the songs 1-2 steps away *before* the finger gets
  /// there, so every card that slides in is already painted (no shimmer /
  /// fade-in popping while swiping fast). Palettes for the direct neighbours
  /// are warmed a moment after things settle so the background tint changes
  /// instantly too, without competing with the swipe animation.
  void _preloadAround() {
    if (!mounted) return;
    final p = widget.player;
    final q = p.queue;
    final i = p.currentIndex;
    if (p.shuffle || i < 0 || i >= q.length) return;
    if (_preloaded.length > 48) _preloaded.clear();
    for (final j in <int>[i + 1, i - 1, i + 2, i - 2]) {
      if (j < 0 || j >= q.length) continue;
      final url = AurumArtwork.upgradeForFullPlayer(q[j].artworkUrl);
      if (url.isEmpty || !_preloaded.add(url)) continue;
      AurumArtwork.precache(context, url, widget.side);
    }
    _warmTimer?.cancel();
    _warmTimer = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      for (final j in <int>[i + 1, i - 1]) {
        if (j < 0 || j >= q.length) continue;
        ArtworkPaletteCache.warm(
            AurumArtwork.upgradeForFullPlayer(q[j].artworkUrl));
      }
    });
  }

  void _settle(double target, [double velocity = 0]) {
    if (!AurumMotion.enabled) {
      _offset.value = target;
      return;
    }
    // Capping speed by the remaining distance (critically damped spring)
    // means a hard flick never overshoots and wobbles.
    final limit = math.min(4000.0, 22.0 * (target - _offset.value).abs());
    final sim = SpringSimulation(
      _spring,
      _offset.value,
      target,
      velocity.clamp(-limit, limit).toDouble(),
    )..tolerance = const Tolerance(distance: 0.5, velocity: 10);
    _offset.animateWith(sim).then((_) {
      if (mounted) _offset.value = target;
    });
  }

  void _clearPending() {
    _pendingTimer?.cancel();
    _pendingTimer = null;
    _pendingDir = 0;
  }

  bool _canReveal(double dx) {
    if (!_shuffle) return (dx < 0 ? _next : _prev) != null;
    // With shuffle on, "previous" past 3s only restarts the same song
    // (engine behaviour), so don't slide a new card in for it.
    if (dx > 0 && widget.player.position > const Duration(seconds: 3)) {
      return false;
    }
    return widget.player.queue.length > 1;
  }

  double _resisted(double dx) => _canReveal(dx) ? dx : dx * _edgeResistance;

  void _onDragStart(DragStartDetails _) {
    _offset.stop();
    _clearPending();
    final v = _offset.value;
    _drag = _canReveal(v) ? v : v / _edgeResistance;
    _moved = 0;
    _dragging = true;
  }

  void _onDragUpdate(DragUpdateDetails d) {
    if (!_dragging) return;
    _moved += d.delta.dx;
    _drag = (_drag + d.delta.dx).clamp(-_stride, _stride).toDouble();
    _offset.value = _resisted(_drag);
  }

  void _onDragEnd(DragEndDetails d) {
    if (!_dragging) return;
    _dragging = false;
    final v = d.primaryVelocity ?? 0;
    final t = AudioPrefs.swipeSensitivity.clamp(0.0, 100.0) / 100.0;
    final threshold = widget.side * (0.45 - 0.30 * t);
    // A flick is judged by the finger alone, so quick back-to-back swipes
    // work even while the previous slide is still settling.
    final flung = v.abs() > _flingVelocity;
    final commit = flung ? v * _moved > 0 : _drag.abs() > threshold;
    if (!commit) {
      _settle(0, v);
      return;
    }
    _skip((flung ? v : _drag) < 0 ? 1 : -1, v);
  }

  void _onDragCancel() {
    if (!_dragging) return;
    _dragging = false;
    _settle(0);
  }

  void _skip(int dir, double velocity) {
    AurumHaptics.light();
    final reveal = _canReveal(-dir.toDouble());
    _pendingDir = dir;
    _velocity = velocity;

    // For a queued neighbour the player updates synchronously inside this
    // call, so _onPlayer has already run by the time it returns.
    final Future<bool> result = dir > 0
        ? widget.player.skipNext()
        : widget.player.skipPrev().then((_) => true);

    result.then((allowed) {
      if (allowed || !mounted) return;
      _clearPending();
      _settle(0);
      widget.onSkipBlocked?.call();
    });

    if (_pendingDir == 0) return;
    // Shuffle / end of queue: the engine picks the song a moment later.
    _settle(reveal ? -dir * _stride : 0, velocity);
    _velocity = 0;
    _pendingTimer = Timer(const Duration(milliseconds: 1500), () {
      if (!mounted) return;
      _pendingDir = 0;
      if (!_dragging) _settle(0);
    });
  }

  Widget _card(Song? song, int slot, Key key) {
    final child = RepaintBoundary(
      child: widget.cardBuilder(context, song),
    );
    return AnimatedBuilder(
      key: key,
      animation: _offset,
      child: child,
      builder: (_, child) {
        final dx = _offset.value;
        return Transform.translate(
          offset: Offset(dx + slot * _stride, 0),
          // Side cards stay built (image preloaded) but are not painted
          // until the finger actually reveals them.
          child: Visibility(
            visible: slot == 0 || slot * dx < 0,
            maintainState: true,
            maintainAnimation: true,
            maintainSize: true,
            child: child!,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    _stride = MediaQuery.sizeOf(context).width;
    final prev = _prev;
    final next = _next;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: widget.enabled ? _onDragStart : null,
      onHorizontalDragUpdate: widget.enabled ? _onDragUpdate : null,
      onHorizontalDragEnd: widget.enabled ? _onDragEnd : null,
      onHorizontalDragCancel: widget.enabled ? _onDragCancel : null,
      child: SizedBox(
        width: double.infinity,
        height: widget.side,
        child: Center(
          child: SizedBox(
            width: widget.side,
            height: widget.side,
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                if (prev != null)
                  _card(prev, -1, ValueKey(prev.id))
                else if (_shuffle)
                  _card(null, -1, const ValueKey('_shuffle_prev')),
                _card(_current, 0, ValueKey(_current.id)),
                if (next != null)
                  _card(next, 1, ValueKey(next.id))
                else if (_shuffle)
                  _card(null, 1, const ValueKey('_shuffle_next')),
                if (widget.overlay != null)
                  KeyedSubtree(
                    key: const ValueKey('_overlay'),
                    child: widget.overlay!,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
