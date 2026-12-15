import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

import '../models/song.dart';
import '../utils/artwork_palette_cache.dart';

/// Fixed 360x450 (4:5) canvas, captured at 3x = 1080x1350. 4:5 is the tallest
/// shape chat apps show without cropping.
const double kShareCardW = 360;
const double kShareCardH = 450;
const String _font = 'Roboto';

enum ShareCardStyle { solid, dark, vinyl, cover, lyrics }

class ShareCardData {
  final Song song;
  final ImageProvider? art;
  final ArtworkPalette palette;
  final List<String> lyricLines;
  const ShareCardData(this.song, this.art, this.palette,
      {this.lyricLines = const []});
}

/// Wraps every card so it renders identically on every phone: fixed
/// direction, no accessibility text scaling, fixed font.
Widget buildShareCard(ShareCardStyle style, ShareCardData d) {
  return Builder(
    builder: (context) => Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
        child: DefaultTextStyle(
          style: const TextStyle(fontFamily: _font, decoration: TextDecoration.none),
          child: switch (style) {
            ShareCardStyle.solid => _SolidCard(d),
            ShareCardStyle.dark => _DarkCard(d),
            ShareCardStyle.vinyl => _VinylCard(d),
            ShareCardStyle.cover => _CoverCard(d),
            ShareCardStyle.lyrics => _LyricsCard(d),
          },
        ),
      ),
    ),
  );
}

/// Deep, muted colour taken from the artwork. Never neon: saturation and
/// lightness are kept in a narrow, rich band.
Color solidColorFor(ArtworkPalette p) {
  final hsl = HSLColor.fromColor(p.vibrant);
  final sat = hsl.saturation < 0.12
      ? hsl.saturation
      : hsl.saturation.clamp(0.28, 0.52).toDouble();
  return hsl
      .withSaturation(sat)
      .withLightness(hsl.lightness.clamp(0.24, 0.40).toDouble())
      .toColor();
}

Color onColorFor(Color bg) {
  double ratio(Color a, Color b) {
    final la = a.computeLuminance(), lb = b.computeLuminance();
    final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }
  const dark = Color(0xFF121212);
  return ratio(bg, Colors.white) >= ratio(bg, dark) ? Colors.white : dark;
}

Color _tint(Color c, double t) => Color.lerp(c, Colors.white, t)!;
Color _shade(Color c, double t) => Color.lerp(c, Colors.black, t)!;

TextStyle _title(Color c, double size) => TextStyle(
      fontFamily: _font,
      color: c,
      fontSize: size,
      fontWeight: FontWeight.w700,
      height: 1.14,
      letterSpacing: -size * 0.025,
      decoration: TextDecoration.none,
    );

TextStyle _artist(Color c, double size) => TextStyle(
      fontFamily: _font,
      color: c.withAlpha(180),
      fontSize: size,
      fontWeight: FontWeight.w400,
      height: 1.25,
      letterSpacing: 0.15,
      decoration: TextDecoration.none,
    );

class _Art extends StatelessWidget {
  final ShareCardData d;
  final double size;
  final double radius;
  const _Art(this.d, this.size, this.radius);

  @override
  Widget build(BuildContext context) {
    final art = d.art;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: art == null
            ? DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [solidColorFor(d.palette), d.palette.darkMuted],
                  ),
                ),
                child: Icon(Icons.music_note_rounded,
                    size: size * 0.34, color: Colors.white70),
              )
            : Image(image: art, fit: BoxFit.cover, filterQuality: FilterQuality.high),
      ),
    );
  }
}

/// Artwork with layered shadows, a faint top-left highlight, a hairline edge
/// and a soft glow of its own colours behind it.
class _ArtBlock extends StatelessWidget {
  final ShareCardData d;
  final double size;
  final double glow;
  const _ArtBlock(this.d, this.size, {this.glow = 0.45});

  @override
  Widget build(BuildContext context) {
    const r = 5.0;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (d.art != null)
            Positioned(
              left: 4,
              right: 4,
              top: 22,
              bottom: -14,
              child: ImageFiltered(
                imageFilter:
                    ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22, tileMode: TileMode.decal),
                child: Opacity(
                  opacity: glow,
                  child: Image(image: d.art!, fit: BoxFit.cover),
                ),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(r),
              boxShadow: const [
                BoxShadow(color: Color(0x4D000000), blurRadius: 2, offset: Offset(0, 1)),
                BoxShadow(color: Color(0x4D000000), blurRadius: 20, spreadRadius: -4, offset: Offset(0, 10)),
                BoxShadow(color: Color(0x8C000000), blurRadius: 54, spreadRadius: -14, offset: Offset(0, 34)),
              ],
            ),
            child: Stack(
              children: [
                _Art(d, size, r),
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(r),
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0x24FFFFFF), Color(0x00FFFFFF)],
                        stops: [0.0, 0.42],
                      ),
                      border: Border.all(color: const Color(0x14FFFFFF), width: 1),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Very fine, fixed noise. Keeps big gradients smooth (no banding).
class _Grain extends StatelessWidget {
  const _Grain();

  @override
  Widget build(BuildContext context) => const Positioned.fill(
        child: IgnorePointer(child: CustomPaint(painter: _GrainPainter())),
      );
}

class _GrainPainter extends CustomPainter {
  const _GrainPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.Random(11);
    final light = <Offset>[], dark = <Offset>[];
    for (var i = 0; i < 1600; i++) {
      light.add(Offset(r.nextDouble() * size.width, r.nextDouble() * size.height));
      dark.add(Offset(r.nextDouble() * size.width, r.nextDouble() * size.height));
    }
    canvas.drawPoints(ui.PointMode.points, light,
        Paint()..strokeWidth = 1.1..color = const Color(0x0FFFFFFF));
    canvas.drawPoints(ui.PointMode.points, dark,
        Paint()..strokeWidth = 1.1..color = const Color(0x0D000000));
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

class _Wordmark extends StatelessWidget {
  final Color color;
  const _Wordmark(this.color);

  @override
  Widget build(BuildContext context) => Image.asset(
        'assets/images/astra_wordmark.png',
        height: 13,
        color: color,
        colorBlendMode: BlendMode.srcIn,
        filterQuality: FilterQuality.high,
      );
}

/// The Astra "code": play button + waveform bars unique to each song.
class _Code extends StatelessWidget {
  final String seed;
  final Color on;
  final Color bg;
  const _Code(this.seed, this.on, this.bg);

  List<double> _bars() {
    var h = seed.hashCode & 0x7fffffff;
    final out = <double>[];
    for (var i = 0; i < 34; i++) {
      h = (h * 1103515245 + 12345) & 0x7fffffff;
      final env = 0.4 + 0.6 * (0.5 + 0.5 * math.sin(i / 34 * 6.9 + 1));
      out.add((0.25 + 0.75 * ((h % 1000) / 1000) * env).clamp(0.16, 1.0));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: on,
              shape: BoxShape.circle,
              boxShadow: const [
                BoxShadow(color: Color(0x59000000), blurRadius: 12, spreadRadius: -2, offset: Offset(0, 4)),
              ],
            ),
            child: Icon(Icons.play_arrow_rounded, color: bg, size: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                for (final v in _bars())
                  Expanded(
                    child: Center(
                      child: Container(
                        height: 38 * v,
                        margin: const EdgeInsets.symmetric(horizontal: 1.5),
                        decoration: BoxDecoration(
                          color: on,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Tonal background: soft light from the top corner into a deeper shade.
class _TonalBg extends StatelessWidget {
  final Color color;
  final Alignment light;
  final Widget child;
  const _TonalBg(this.color, this.light, this.child);

  @override
  Widget build(BuildContext context) {
    final glow = _tint(color, 0.38);
    return SizedBox(
      width: kShareCardW,
      height: kShareCardH,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [color, _shade(color, 0.42)],
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: light,
              radius: 1.15,
              colors: [glow, glow.withAlpha(0)],
              stops: const [0.0, 0.62],
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              const _Grain(),
              Padding(padding: const EdgeInsets.all(26), child: child),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shared layout for the Solid and Dark cards.
class _SongColumn extends StatelessWidget {
  final ShareCardData d;
  final Color on;
  final Widget code;
  final double glow;
  const _SongColumn(this.d, this.on, this.code, {this.glow = 0.45});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Align(alignment: Alignment.centerLeft, child: _Wordmark(on)),
        const SizedBox(height: 20),
        _ArtBlock(d, 216, glow: glow),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Text(d.song.title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _title(on, 26)),
        ),
        const SizedBox(height: 8),
        Text(d.song.artist,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _artist(on, 15)),
        const Spacer(),
        code,
      ],
    );
  }
}

// 1. Solid: deep artwork colour, centred artwork, Astra code at the bottom.
class _SolidCard extends StatelessWidget {
  final ShareCardData d;
  const _SolidCard(this.d);

  @override
  Widget build(BuildContext context) {
    final bg = solidColorFor(d.palette);
    final on = onColorFor(bg);
    return _TonalBg(
      bg,
      const Alignment(-0.8, -1.2),
      _SongColumn(d, on, _Code(d.song.id + d.song.title, on, _shade(bg, 0.2))),
    );
  }
}

// 2. Dark: near-black, a breath of artwork colour from the top.
class _DarkCard extends StatelessWidget {
  final ShareCardData d;
  const _DarkCard(this.d);

  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFF0E0E11);
    final c = solidColorFor(d.palette);
    final bar = _tint(c, 0.55);
    return SizedBox(
      width: kShareCardW,
      height: kShareCardH,
      child: DecoratedBox(
        decoration: const BoxDecoration(color: bg),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0, -1.15),
              radius: 1.0,
              colors: [c.withAlpha(107), c.withAlpha(0)],
              stops: const [0.0, 0.7],
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              const _Grain(),
              Padding(
                padding: const EdgeInsets.all(26),
                child: _SongColumn(
                  d,
                  Colors.white,
                  _Code(d.song.id + d.song.title, bar, bg),
                  glow: 0.34,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// 3. Vinyl: artwork sleeve with the record sliding out from behind it.
class _VinylCard extends StatelessWidget {
  final ShareCardData d;
  const _VinylCard(this.d);

  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFF0E0E11);
    final c = solidColorFor(d.palette);
    final bar = _tint(c, 0.55);
    return SizedBox(
      width: kShareCardW,
      height: kShareCardH,
      child: DecoratedBox(
        decoration: const BoxDecoration(color: bg),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0, -1.15),
              radius: 1.0,
              colors: [c.withAlpha(107), c.withAlpha(0)],
              stops: const [0.0, 0.7],
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              const _Grain(),
              Padding(
                padding: const EdgeInsets.all(26),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _Wordmark(Colors.white),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: 308,
                      height: 190,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(right: 0, top: 0, child: _Record(d, 190)),
                          Positioned(left: 0, top: 0, child: _ArtBlock(d, 190, glow: 0.3)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                    Text(d.song.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: _title(Colors.white, 26)),
                    const SizedBox(height: 8),
                    Text(d.song.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _artist(Colors.white, 15)),
                    const Spacer(),
                    _Code(d.song.id + d.song.title, bar, bg),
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

class _Record extends StatelessWidget {
  final ShareCardData d;
  final double size;
  const _Record(this.d, this.size);

  @override
  Widget build(BuildContext context) {
    final label = size * 0.36;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(color: Color(0xFF000000), blurRadius: 34, spreadRadius: -10, offset: Offset(0, 18)),
                ],
              ),
            ),
          ),
          CustomPaint(size: Size.square(size), painter: const _RecordPainter()),
          DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0x66000000), width: 2),
            ),
            child: _Art(d, label, label / 2),
          ),
          Container(
            width: size * 0.07,
            height: size * 0.07,
            decoration: const BoxDecoration(color: Color(0xFF0E0E11), shape: BoxShape.circle),
          ),
        ],
      ),
    );
  }
}

class _RecordPainter extends CustomPainter {
  const _RecordPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    canvas.drawCircle(c, r, Paint()..color = const Color(0xFF131317));
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    var i = 0;
    for (double x = r * 0.38; x < r - 1; x += 2.6) {
      ring.color = (i++ % 3 == 0) ? const Color(0x14FFFFFF) : const Color(0x0A000000);
      canvas.drawCircle(c, x, ring);
    }
    final sheen = Paint()
      ..shader = const SweepGradient(
        colors: [
          Color(0x00FFFFFF),
          Color(0x1FFFFFFF),
          Color(0x00FFFFFF),
          Color(0x00FFFFFF),
          Color(0x17FFFFFF),
          Color(0x00FFFFFF),
          Color(0x00FFFFFF),
        ],
        stops: [0.0, 0.1, 0.3, 0.5, 0.62, 0.85, 1.0],
      ).createShader(Rect.fromCircle(center: c, radius: r));
    canvas.drawCircle(c, r, sheen);
    canvas.drawCircle(
        c,
        r - 0.5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = const Color(0x1FFFFFFF));
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

// 4. Cover: artwork fills the whole card, title sits on a smooth dark fade.
class _CoverCard extends StatelessWidget {
  final ShareCardData d;
  const _CoverCard(this.d);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: kShareCardW,
      height: kShareCardH,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (d.art == null)
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [solidColorFor(d.palette), d.palette.darkMuted],
                ),
              ),
            )
          else
            Image(image: d.art!, fit: BoxFit.cover, filterQuality: FilterQuality.high),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Color(0xE6000000), Color(0xA8000000), Color(0x42000000), Color(0x00000000)],
                stops: [0.0, 0.24, 0.52, 0.74],
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x4D000000), Color(0x00000000)],
                stops: [0.0, 0.24],
              ),
            ),
          ),
          const _Grain(),
          Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _Wordmark(Colors.white),
                const Spacer(),
                Text(d.song.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: _title(Colors.white, 35)
                        .copyWith(letterSpacing: -1.2, height: 1.1)),
                const SizedBox(height: 8),
                Text(d.song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _artist(Colors.white, 16).copyWith(color: Colors.white.withAlpha(219))),
                const SizedBox(height: 22),
                _Code(d.song.id + d.song.title, Colors.white, const Color(0xFF111111)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// 5. Lyrics: header like Spotify's lyric card, the lines you picked, logo below.
class _LyricsCard extends StatelessWidget {
  final ShareCardData d;
  const _LyricsCard(this.d);

  @override
  Widget build(BuildContext context) {
    final bg = solidColorFor(d.palette);
    final on = onColorFor(bg);
    return _TonalBg(
      bg,
      const Alignment(1.0, -1.2),
      Padding(
        padding: const EdgeInsets.all(2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(5),
                    boxShadow: const [
                      BoxShadow(color: Color(0x80000000), blurRadius: 16, spreadRadius: -6, offset: Offset(0, 8)),
                    ],
                  ),
                  child: _Art(d, 52, 5),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(d.song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _title(on, 15).copyWith(letterSpacing: -0.1, height: 1.2)),
                      const SizedBox(height: 2),
                      Text(d.song.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _artist(on, 13)),
                    ],
                  ),
                ),
              ],
            ),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: SizedBox(
                    width: 304,
                    child: Text(
                      d.lyricLines.join('\n'),
                      style: _title(on, 28).copyWith(
                        height: 1.17,
                        letterSpacing: -0.85,
                        shadows: const [Shadow(color: Color(0x24000000), blurRadius: 18, offset: Offset(0, 2))],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            _Wordmark(on),
          ],
        ),
      ),
    );
  }
}
