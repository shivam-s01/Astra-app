// ─────────────────────────────────────────────────────────────────
// Astra Music (Aurum) — Proprietary Software
// Copyright (c) 2026 Shivam Sharma. All rights reserved.
// Unauthorized copying, modification, distribution, or use of this
// file, via any medium, is strictly prohibited. See LICENSE.
// ─────────────────────────────────────────────────────────────────

import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/song.dart';
import '../providers/playlist_provider.dart' show AurumPlaylist;
import '../widgets/aurum_snack.dart';

class SharedPlaylistData {
  final String name;
  final List<Song> songs;
  const SharedPlaylistData(this.name, this.songs);
}

/// Shareable playlist links.
///
/// Short link:  https://astra.mmusic.workers.dev/p/Ab3dE9xK  (playlist is kept
/// in the Supabase table `shared_playlists`, see playlist_link_setup.md).
/// If that cannot be reached we fall back to a longer self-contained link
/// (https://astra.mmusic.workers.dev/p?d=<token>) so sharing never fails.
/// Both open inside Astra; astra://playlist/<code> works too.
class PlaylistShareService {
  PlaylistShareService._();

  static const String host = 'astra.mmusic.workers.dev';
  static const String _table = 'shared_playlists';
  static const String _rpc = 'get_shared_playlist';
  static const int _maxSongs = 300;
  static const int _maxLongLinkSongs = 40;

  static final RegExp _codeRe = RegExp(r'^[A-Za-z0-9]{6,12}$');
  static final Map<String, String> _cache = {};

  static bool isPlaylistUri(Uri u) {
    if (u.scheme == 'astra' && u.host == 'playlist') return true;
    return u.host == host &&
        u.pathSegments.isNotEmpty &&
        u.pathSegments.first == 'p';
  }

  /// Finds an Astra playlist link inside pasted text (shared messages often
  /// have a caption around the link).
  static Uri? extractUri(String text) {
    final m = RegExp(
      r'(?:https://astra\.mmusic\.workers\.dev/p[^\s]*|astra://playlist/[^\s]*)',
    ).firstMatch(text);
    if (m == null) return null;
    final u = Uri.tryParse(m.group(0)!);
    if (u == null || !isPlaylistUri(u)) return null;
    return u;
  }

  static String _clip(String s, int n) => s.length <= n ? s : s.substring(0, n);

  static Map<String, dynamic> _payload(String name, Iterable<Song> songs) => {
        'n': _clip(name, 80),
        's': [
          for (final s in songs)
            [
              s.source == SongSource.youtube ? 'y' : 's',
              s.id,
              _clip(s.title, 150),
              _clip(s.artist, 150),
              s.source == SongSource.youtube ? '' : s.artworkUrl,
            ],
        ],
      };

  static SharedPlaylistData? _fromPayload(Map<String, dynamic> m) {
    final list = m['s'];
    if (list is! List) return null;
    final songs = <Song>[];
    for (final e in list) {
      if (songs.length >= _maxSongs) break;
      if (e is! List || e.length < 4) continue;
      final yt = e[0] == 'y';
      final id = '${e[1]}';
      if (id.isEmpty) continue;
      final art = e.length > 4 ? '${e[4]}' : '';
      songs.add(Song(
        id: id,
        title: '${e[2]}',
        artist: '${e[3]}',
        album: '',
        artworkUrl: art.isNotEmpty
            ? art
            : (yt ? 'https://i.ytimg.com/vi/$id/hqdefault.jpg' : ''),
        source: yt ? SongSource.youtube : SongSource.saavn,
      ));
    }
    if (songs.isEmpty) return null;
    final name = '${m['n'] ?? ''}'.trim();
    return SharedPlaylistData(name.isEmpty ? 'Shared playlist' : name, songs);
  }

  // ── Create ────────────────────────────────────────────────────────────────
  static Future<String?> createLink(AurumPlaylist pl) async {
    final songs = pl.songs
        .where((s) =>
            !s.isLocal && s.id.isNotEmpty && s.source != SongSource.local)
        .toList();
    if (songs.isEmpty) return null;

    final key = '${pl.id}:${pl.updatedAt.millisecondsSinceEpoch}:${songs.length}';
    final hit = _cache[key];
    if (hit != null) return hit;

    final code = await _store(_payload(pl.name, songs.take(_maxSongs)));
    final link = code != null
        ? 'https://$host/p/$code'
        : _longLink(pl.name, songs.take(_maxLongLinkSongs));
    _cache[key] = link;
    return link;
  }

  static String _longLink(String name, Iterable<Song> songs) {
    final raw = jsonEncode(_payload(name, songs));
    final bytes = ZLibCodec(level: 9).encode(utf8.encode(raw));
    final token = base64Url.encode(bytes).replaceAll('=', '');
    return Uri(
      scheme: 'https',
      host: host,
      path: '/p',
      queryParameters: {'d': token},
    ).toString();
  }

  static Future<String?> _store(Map<String, dynamic> payload) async {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';
    final rnd = math.Random.secure();
    for (var attempt = 0; attempt < 3; attempt++) {
      final code =
          List.generate(8, (_) => chars[rnd.nextInt(chars.length)]).join();
      try {
        final Future<dynamic> req = Supabase.instance.client
            .from(_table)
            .insert({'code': code, 'payload': payload});
        await req.timeout(const Duration(seconds: 6));
        return code;
      } on PostgrestException catch (e) {
        if (e.code == '23505') continue; // code already taken, try another
        return null;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  // ── Open ──────────────────────────────────────────────────────────────────
  static Future<SharedPlaylistData?> resolve(Uri uri) async {
    try {
      final d = uri.queryParameters['d'];
      if (d != null && d.isNotEmpty) return _decodeLong(d);

      final String? code;
      if (uri.scheme == 'astra') {
        code = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
      } else {
        code = uri.pathSegments.length >= 2 ? uri.pathSegments[1] : null;
      }
      if (code == null || !_codeRe.hasMatch(code)) return null;

      final Future<dynamic> req = Supabase.instance.client
          .rpc(_rpc, params: {'p_code': code});
      final res = await req.timeout(const Duration(seconds: 8));
      Object? p = res;
      if (p is String) p = jsonDecode(p);
      if (p is! Map) return null;
      return _fromPayload(Map<String, dynamic>.from(p));
    } catch (_) {
      return null;
    }
  }

  static SharedPlaylistData? _decodeLong(String token) {
    if (token.length > 20000) return null;
    final padded = token + '=' * ((4 - token.length % 4) % 4);
    final raw = utf8.decode(ZLibCodec().decode(base64Url.decode(padded)));
    final j = jsonDecode(raw);
    if (j is! Map) return null;
    return _fromPayload(Map<String, dynamic>.from(j));
  }

  // ── UI helper ─────────────────────────────────────────────────────────────
  static Future<void> share(BuildContext context, AurumPlaylist pl) async {
    AurumSnack.show(context, 'Creating link…');
    final link = await createLink(pl);
    if (!context.mounted) return;
    if (link == null) {
      AurumSnack.show(context, 'Nothing to share (local files cannot be shared)');
      return;
    }
    await Share.share(
      '🎵 ${pl.name} — playlist on Astra Music\n$link',
      subject: pl.name,
    );
  }
}
