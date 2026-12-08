// ─────────────────────────────────────────────────────────────────
// Astra Music (Aurum) — Proprietary Software
// Copyright (c) 2026 Shivam Sharma. All rights reserved.
// Unauthorized copying, modification, distribution, or use of this
// file, via any medium, is strictly prohibited. See LICENSE.
// ─────────────────────────────────────────────────────────────────

import '../services/analytics_service.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:provider/provider.dart';

import '../services/api_service.dart';
import '../theme/aurum_theme.dart';
import '../utils/aurum_haptics.dart';
import '../utils/aurum_transitions.dart';
import '../widgets/faded_horizontal_list.dart';
import 'album_screen.dart';
import 'mix_screen.dart';
import '../services/aurum_image_cache.dart';
import '../providers/player_provider.dart';
import '../widgets/aurum_artwork.dart';
import 'artist_screen.dart';

const List<Color> _kFallbackTileColors = [
  Color(0xFF4A3B6B),
  Color(0xFF6B3B4A),
  Color(0xFF3B5A6B),
  Color(0xFF5A6B3B),
  Color(0xFF6B5A3B),
  Color(0xFF3B6B5A),
];

class MoodsGenresScreen extends StatefulWidget {
  const MoodsGenresScreen({super.key});

  @override
  State<MoodsGenresScreen> createState() => _MoodsGenresScreenState();
}

class _MoodsGenresScreenState extends State<MoodsGenresScreen> {
  List<MoodGenreSection>? _sections;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    AnalyticsService.instance.logScreen('Moods Genres');
    _load();
  }

  Future<void> _load() async {
    try {
      await _loadInner();
    } catch (_) {
      if (mounted && (_sections == null || _sections!.isEmpty)) {
        setState(() => _failed = true);
      }
    }
  }

  Future<void> _loadInner() async {
    final cached = await MoodGenreCacheStore.load();
    if (cached != null && cached.isNotEmpty && mounted) {
      setState(() {
        _sections = cached;
        _failed = false;
      });
    }

    final fresh = await MoodGenreCacheStore.isFresh();
    if (cached != null && cached.isNotEmpty && fresh) return;

    var sections = await ApiService.fetchMoodsAndGenres(withArtwork: false);
    if (sections.isNotEmpty && cached != null && cached.isNotEmpty) {
      sections = await ApiService.topupMoodGenreArtworkFrom(sections, cached);
    }
    if (!mounted) return;
    if (sections.isEmpty) {
      if (cached == null || cached.isEmpty) {
        setState(() => _failed = true);
      }
      return;
    }
    setState(() {
      _sections = sections;
      _failed = false;
    });
    final full = await ApiService.topupMoodGenreArtwork(sections);
    if (!mounted) return;
    setState(() => _sections = full);
    unawaited(MoodGenreCacheStore.save(full));
  }

  void _openCategory(MoodGenreCategory tile, Color tileColor) {
    AurumHaptics.selection();
    AurumDepthRoute.to(
      context,
      MoodGenreDetailScreen(category: tile, tileColor: tileColor),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AurumTheme.bgOf(context),
      appBar: AppBar(
        backgroundColor: AurumTheme.bgOf(context),
        elevation: 0,
        title: Text(
          'Moods & Genres',
          style: TextStyle(
            color: AurumTheme.textPrimaryOf(context),
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final sections = _sections;

    if (sections == null && !_failed) {
      return const Center(child: CircularProgressIndicator());
    }

    if (sections == null || sections.isEmpty) {
      return Center(
        child: Text(
          "Couldn't load moods & genres right now",
          style: TextStyle(color: AurumTheme.textSecondaryOf(context)),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 32),
      itemCount: sections.length,
      itemBuilder: (context, sIndex) {
        final section = sections[sIndex];
        return Padding(
          padding: const EdgeInsets.only(left: 16, right: 16, top: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                section.title,
                style: TextStyle(
                  color: AurumTheme.textPrimaryOf(context),
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 12),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: section.items.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 2.1,
                ),
                itemBuilder: (context, i) {
                  final tile = section.items[i];
                  final color = tile.color != null
                      ? Color(tile.color!).withAlpha(255)
                      : _kFallbackTileColors[
                          (sIndex * 7 + i) % _kFallbackTileColors.length];
                  return _MoodGenreTileCard(
                    title: tile.title,
                    color: color,
                    artworkUrl: tile.artworkUrl,
                    onTap: () => _openCategory(tile, color),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MoodGenreTileCard extends StatelessWidget {
  final String title;
  final Color color;
  final String? artworkUrl;
  final VoidCallback onTap;

  const _MoodGenreTileCard({
    required this.title,
    required this.color,
    required this.onTap,
    this.artworkUrl,
  });

  @override
  Widget build(BuildContext context) {
    final art = artworkUrl;
    // Dark text on light tiles (yellow, mint, grey), white on deep ones.
    final onColor = color.computeLuminance() > 0.35
        ? const Color(0xFF121212)
        : Colors.white;
    final artFallback = Container(
      width: 46,
      height: 46,
      color: onColor.withValues(alpha: 0.16),
      child: Icon(Icons.music_note_rounded,
          color: onColor.withValues(alpha: 0.7), size: 24),
    );
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: onColor,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Transform.rotate(
                angle: 0.25,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: art == null || art.isEmpty
                      ? artFallback
                      : CachedNetworkImage(
                          cacheManager: AurumImageCache(),
                          imageUrl: art,
                          width: 46,
                          height: 46,
                          fit: BoxFit.cover,
                          memCacheWidth: 138,
                          fadeInDuration: const Duration(milliseconds: 150),
                          placeholder: (_, __) => artFallback,
                          errorWidget: (_, __, ___) => artFallback,
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MoodGenreDetailScreen extends StatefulWidget {
  final MoodGenreCategory category;
  final Color tileColor;

  const MoodGenreDetailScreen({
    super.key,
    required this.category,
    required this.tileColor,
  });

  @override
  State<MoodGenreDetailScreen> createState() => _MoodGenreDetailScreenState();
}

class _MoodGenreDetailScreenState extends State<MoodGenreDetailScreen> {
  List<HomeShelf>? _shelves;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    var shelves = await ApiService.fetchMoodGenreCategory(
      widget.category.browseId,
      widget.category.params,
    );
    if (shelves.isEmpty && mounted) {
      shelves = await ApiService.fetchMoodGenreCategory(
        widget.category.browseId,
        widget.category.params,
        timeout: const Duration(seconds: 15),
      );
    }
    if (!mounted) return;
    setState(() {
      _shelves = shelves;
      _failed = shelves.isEmpty;
    });
  }

  Future<void> _openItem(HomeShelfItem item) async {
    AurumHaptics.selection();
    if (item.isArtist) {
      AurumDepthRoute.to(
        context,
        ArtistScreen(
          artistId: 'yt_${item.browseId}',
          artistName: item.title,
        ),
      );
      return;
    }
    if (item.isAlbum) {
      AurumDepthRoute.to(
        context,
        AlbumScreen(
          albumId: item.browseId,
          albumName: item.title,
          artworkUrl: item.artworkUrl,
        ),
      );
      return;
    }
    AurumDepthRoute.to(
      context,
      MixScreen(
        mixId: item.browseId,
        mixName: item.title,
        artworkUrl: item.artworkUrl,
        emoji: '',
        songs: const [],
        autoLoadMore: () async {
          final firstPage = await ApiService.resolveHomeShelfPlaylist(item);
          if (firstPage.isEmpty) return firstPage;
          final more = await ApiService.fetchHomeShelfPlaylistMore(
            item,
            existingVideoIds: firstPage.map((s) => s.id).toList(),
          );
          return [...firstPage, ...more];
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AurumTheme.bgOf(context),
      appBar: AppBar(
        backgroundColor: widget.tileColor,
        elevation: 0,
        title: Text(
          widget.category.title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final shelves = _shelves;

    if (shelves == null && !_failed) {
      return const Center(child: CircularProgressIndicator());
    }

    if (shelves == null || shelves.isEmpty) {
      return Center(
        child: Text(
          "Couldn't load ${widget.category.title} right now",
          style: TextStyle(color: AurumTheme.textSecondaryOf(context)),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(top: 12, bottom: 32),
      itemCount: shelves.length,
      itemBuilder: (context, i) => _CategoryShelfRow(
        shelf: shelves[i],
        onTapItem: _openItem,
      ),
    );
  }
}

class _CategoryShelfRow extends StatelessWidget {
  final HomeShelf shelf;
  final void Function(HomeShelfItem) onTapItem;

  const _CategoryShelfRow({required this.shelf, required this.onTapItem});

  @override
  Widget build(BuildContext context) {
    if (shelf.isList) return _CategorySongList(shelf: shelf);
    return Padding(
      padding: const EdgeInsets.only(top: 16, left: 16, right: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            shelf.title,
            style: TextStyle(
              color: AurumTheme.textPrimaryOf(context),
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          FadedHorizontalList(
            height: 170,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: shelf.items.length,
              itemBuilder: (context, i) {
                final item = shelf.items[i];
                return Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: _CategoryItemCard(
                    item: item,
                    onTap: () => onTapItem(item),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryItemCard extends StatelessWidget {
  final HomeShelfItem item;
  final VoidCallback onTap;

  const _CategoryItemCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 130,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(item.isArtist ? 65 : 8),
              child: CachedNetworkImage(
                cacheManager: AurumImageCache(),
                imageUrl: item.artworkUrl,
                width: 130,
                height: 130,
                memCacheWidth: 400,
                fit: BoxFit.cover,
                placeholder: (_, __) => Container(
                  width: 130,
                  height: 130,
                  color: AurumTheme.bgCardOf(context),
                ),
                errorWidget: (_, __, ___) => Container(
                  width: 130,
                  height: 130,
                  color: AurumTheme.bgCardOf(context),
                  child: const Icon(Icons.music_note, color: Colors.white24),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AurumTheme.textPrimaryOf(context),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (item.subtitle.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                item.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AurumTheme.textSecondaryOf(context),
                  fontSize: 11,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CategorySongList extends StatelessWidget {
  final HomeShelf shelf;
  const _CategorySongList({required this.shelf});

  @override
  Widget build(BuildContext context) {
    final songs = shelf.songs;
    return Padding(
      padding: const EdgeInsets.only(top: 16, left: 16, right: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            shelf.title,
            style: TextStyle(
              color: AurumTheme.textPrimaryOf(context),
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < songs.length; i++)
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                AurumHaptics.selection();
                context
                    .read<PlayerProvider>()
                    .playSong(songs[i], queue: songs, index: i);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    AurumArtwork(
                      url: songs[i].artworkUrl,
                      size: 52,
                      borderRadius: 8,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            songs[i].title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AurumTheme.textPrimaryOf(context),
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (songs[i].artist.isNotEmpty)
                            Text(
                              songs[i].artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: AurumTheme.textSecondaryOf(context),
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
