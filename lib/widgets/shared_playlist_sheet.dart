// ─────────────────────────────────────────────────────────────────
// Astra Music (Aurum) — Proprietary Software
// Copyright (c) 2026 Shivam Sharma. All rights reserved.
// Unauthorized copying, modification, distribution, or use of this
// file, via any medium, is strictly prohibited. See LICENSE.
// ─────────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/player_provider.dart';
import '../providers/playlist_provider.dart';
import '../services/playlist_share_service.dart';
import '../theme/aurum_theme.dart';
import 'aurum_artwork.dart';
import 'aurum_snack.dart';

/// Opened when someone taps / pastes an Astra playlist link.
Future<void> showSharedPlaylistSheet(
  BuildContext context,
  SharedPlaylistData data,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AurumTheme.bgElevatedOf(context),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _SharedPlaylistSheet(data: data),
  );
}

class _SharedPlaylistSheet extends StatefulWidget {
  final SharedPlaylistData data;
  const _SharedPlaylistSheet({required this.data});

  @override
  State<_SharedPlaylistSheet> createState() => _SharedPlaylistSheetState();
}

class _SharedPlaylistSheetState extends State<_SharedPlaylistSheet> {
  bool _saving = false;

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final root = Navigator.of(context, rootNavigator: true).context;
    final pp = context.read<PlaylistProvider>();
    final data = widget.data;
    try {
      await pp.addImportedPlaylist(name: data.name, songs: data.songs);
      if (!mounted) return;
      Navigator.pop(context);
      AurumSnack.show(root, 'Saved to your library');
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      AurumSnack.show(context, 'Could not save the playlist');
    }
  }

  void _play() {
    final player = context.read<PlayerProvider>();
    final songs = widget.data.songs;
    Navigator.pop(context);
    player.playSong(songs.first, queue: songs, index: 0);
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final accent = AurumTheme.accentOf(context);
    final primary = AurumTheme.textPrimaryOf(context);
    final muted = AurumTheme.textMutedOf(context);
    final shown = data.songs.length > 50 ? 50 : data.songs.length;
    final maxList = MediaQuery.of(context).size.height * 0.42;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: muted.withOpacity(0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              data.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: primary, fontSize: 20, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              '${data.songs.length} songs · shared playlist',
              style: TextStyle(color: muted, fontSize: 13),
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxList),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: shown,
                itemBuilder: (_, i) {
                  final s = data.songs[i];
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: AurumArtwork(
                          url: s.artworkUrl, size: 42, borderRadius: 6),
                    ),
                    title: Text(s.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: primary, fontSize: 14)),
                    subtitle: Text(s.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: muted, fontSize: 12)),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: Icon(Icons.library_add_rounded, color: accent),
                    label: Text(_saving ? 'Saving…' : 'Save',
                        style: TextStyle(
                            color: accent, fontWeight: FontWeight.w700)),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: accent),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _play,
                    icon: Icon(Icons.play_arrow_rounded,
                        color: AurumTheme.bgOf(context)),
                    label: Text('Play',
                        style: TextStyle(
                            color: AurumTheme.bgOf(context),
                            fontWeight: FontWeight.w700)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accent,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
