// ─────────────────────────────────────────────────────────────────
// Astra Music (Aurum) — Proprietary Software
// Copyright (c) 2026 Shivam Sharma. All rights reserved.
// Unauthorized copying, modification, distribution, or use of this
// file, via any medium, is strictly prohibited. See LICENSE.
// ─────────────────────────────────────────────────────────────────

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../models/song.dart';
import '../providers/player_provider.dart';
import 'api_service.dart';

class SharedSongPlayer {
  SharedSongPlayer._();

  static int _token = 0;

  static Future<PlayerProvider?> _waitForPlayer(
      GlobalKey<NavigatorState> navKey) async {
    for (var i = 0; i < 40; i++) {
      final ctx = navKey.currentContext;
      if (ctx != null) {
        try {
          return Provider.of<PlayerProvider>(ctx, listen: false);
        } catch (_) {}
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return null;
  }

  static Song? _pick(List<Song> results, String id, String title) {
    for (final s in results) {
      if (s.id == id) return s;
    }
    if (title.isEmpty) return null;
    final lower = title.toLowerCase();
    for (final s in results) {
      if (s.title.toLowerCase() == lower) return s;
    }
    return results.isEmpty ? null : results.first;
  }

  static Future<void> play(
    GlobalKey<NavigatorState> navKey,
    String src,
    String id,
    String title,
    String artist,
    String art,
  ) async {
    final token = ++_token;
    final player = await _waitForPlayer(navKey);
    if (player == null || token != _token) return;

    final isYt = src == 'yt';
    final query = '$title $artist'.trim();
    final searchTerm = query.isEmpty ? id : query;

    // On a cold start the song server can still be waking up, so wake it
    // and give the search a few more tries before giving up.
    if (!isYt) unawaited(ApiService.wakeSaavn());
    const maxSearchAttempts = 6;

    Song? song;
    for (var attempt = 0;
        attempt < maxSearchAttempts && song == null;
        attempt++) {
      if (token != _token) return;
      try {
        final results = isYt
            ? await ApiService.searchYtRaw(searchTerm, limit: 10)
            : await ApiService.searchSaavnRaw(searchTerm, limit: 10);
        if (isYt) {
          for (final s in results) {
            if (s.id == id) {
              song = s;
              break;
            }
          }
        } else {
          song = _pick(results, id, title);
        }
      } catch (_) {}
      if (song == null && attempt < maxSearchAttempts - 1) {
        await Future<void>.delayed(
            Duration(milliseconds: 800 * (attempt + 1)));
      }
    }

    if (song == null && isYt) {
      final cover = art.isEmpty
          ? 'https://i.ytimg.com/vi/$id/hqdefault.jpg'
          : (art.startsWith('http') ? art : 'https://$art');
      song = Song(
        id: id,
        title: title.isEmpty ? 'Shared song' : title,
        artist: artist,
        album: '',
        artworkUrl: cover,
        source: SongSource.youtube,
      );
    }
    if (song == null || token != _token) return;
    for (var attempt = 0; attempt < 3; attempt++) {
      player.clearPlaybackError();
      await player.playSong(song, queue: [song], index: 0);
      if (token != _token) return;
      if (player.playbackError == null) return;
      if (player.currentSong?.id != song.id) return;
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      if (token != _token) return;
    }
  }
}
