// ─────────────────────────────────────────────────────────────────
// Astra Music (Aurum) — Proprietary Software
// Copyright (c) 2026 Shivam Sharma. All rights reserved.
// Unauthorized copying, modification, distribution, or use of this
// file, via any medium, is strictly prohibited. See LICENSE.
// ─────────────────────────────────────────────────────────────────

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/song.dart';
import '../models/download_item.dart';
import '../services/analytics_service.dart';
import '../services/notification_service.dart';
import '../services/api_service.dart';
import '../services/audio_prefs.dart';
import '../services/native_engine_bridge.dart';

// ── Internal control-flow exceptions ────────────────────────────────────────
class _Aborted implements Exception {}

class _UrlExpired implements Exception {}

class _WaitNetwork implements Exception {
  final String note;
  _WaitNetwork(this.note);
}

class _Fail implements Exception {
  final String message;
  _Fail(this.message);
  @override
  String toString() => message;
}

class _GiveUp implements Exception {
  final Object cause;
  _GiveUp(this.cause);
}

class _Probe {
  final int total; // -1 when unknown
  final bool rangeOk;
  final String? contentType;
  final ResponseBody? body; // only set when the server ignored Range (HTTP 200)
  _Probe(this.total, this.rangeOk, this.contentType, this.body);
}

/// Per-transfer state shared by all segment workers of one song.
class _Ctx {
  _Ctx({
    required this.url,
    required this.total,
    required this.segStart,
    required this.segEnd,
    required this.dirPath,
    required this.idSafe,
  }) : done = List<int>.filled(segStart.length, 0);

  String url;
  final int total;
  final List<int> segStart;
  final List<int> segEnd;
  final List<int> done;
  final String dirPath;
  final String idSafe;
  int refreshCount = 0;
  Future<void>? refreshing;
  Object? failure;

  int get segCount => segStart.length;
  int get received => done.fold(0, (a, b) => a + b);
  int segLen(int i) => segEnd[i] - segStart[i] + 1;
  String partPath(int i) => '$dirPath/$idSafe.part$i';
}

class _Job {
  _Job(this.song, {required this.resume});
  final Song song;
  final bool resume;
  final Completer<bool> done = Completer<bool>();
  CancelToken? token;
  bool paused = false;
  bool cancelled = false;
  _Ctx? ctx;
  int lastRecv = 0;
  double speed = 0;
}

/// Download manager.
///
/// * global queue (max [_maxConcurrentSongs] songs at once)
/// * each song is split into parallel HTTP Range segments (big speed-up on
///   throttled CDNs such as googlevideo)
/// * real pause / resume — segment files are kept on disk and continue from the
///   exact byte, also after an app restart
/// * automatic retry with back-off, automatic re-resolve when a link expires,
///   automatic pause + resume when the network drops / returns
/// * a native foreground service keeps everything alive in the background
class DownloadProvider extends ChangeNotifier {
  static const _boxName = 'aurum_downloads';
  static const int _maxConcurrentSongs = 3;
  static const int _maxSegmentRetries = 6;

  static const _browserUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36';

  static final Dio _client = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
      sendTimeout: const Duration(seconds: 15),
      headers: {
        'User-Agent': _browserUserAgent,
        'Accept-Encoding': 'identity',
      },
    ),
  )..httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient()
          ..maxConnectionsPerHost = 16
          ..connectionTimeout = const Duration(seconds: 15)
          ..idleTimeout = const Duration(seconds: 30)
          ..autoUncompress = false;
        return client;
      },
    );

  final NativeAudioEngine _engine;
  DownloadProvider(this._engine);

  Box<Map>? _box;
  final Completer<Box<Map>> _boxReady = Completer<Box<Map>>();
  final Map<String, DownloadItem> _items = {};

  final Map<String, _Job> _jobs = {}; // queued + running
  final Map<String, _Job> _running = {};
  final List<_Job> _queue = [];
  final Set<String> _autoPaused = {}; // paused by network, resume automatically

  Timer? _ticker;
  int _tickCount = 0;
  final Stopwatch _tickWatch = Stopwatch();
  DateTime _lastServiceSync = DateTime.fromMillisecondsSinceEpoch(0);
  int _sessionTotal = 0;
  int _sessionDone = 0;

  StreamSubscription<List<ConnectivityResult>>? _connSub;
  bool _initialized = false;
  bool _disposed = false;

  final Set<String> _activePlaylistDownloads = {};

  // ── Public read API (unchanged) ───────────────────────────────────────────
  bool isPlaylistDownloading(String playlistId) =>
      _activePlaylistDownloads.contains(playlistId);

  (int, int) playlistDownloadProgress(List<Song> songs) {
    final total = songs.length;
    final done = songs.where((s) => isDownloaded(s.id)).length;
    return (done, total);
  }

  List<DownloadItem> get items =>
      _items.values.toList()..sort((a, b) => b.addedAt.compareTo(a.addedAt));

  List<DownloadItem> get completed =>
      items.where((d) => d.status == DownloadStatus.completed).toList();

  List<DownloadItem> get inProgress =>
      items.where((d) => d.isDownloading || d.isPaused).toList();

  List<DownloadItem> get failed => items.where((d) => d.isFailed).toList();

  bool isDownloaded(String songId) =>
      _items[songId]?.status == DownloadStatus.completed;

  bool isDownloading(String songId) => _items[songId]?.isDownloading ?? false;

  bool isPaused(String songId) => _items[songId]?.isPaused ?? false;

  DownloadItem? statusOf(String songId) => _items[songId];

  /// Combined live speed of all running downloads (bytes/sec).
  double get totalSpeedBps =>
      _running.values.fold(0.0, (a, j) => a + j.speed);

  bool get hasActive => _jobs.isNotEmpty;

  Song? offlineSongFor(String songId) {
    final item = _items[songId];
    if (item != null && item.isCompleted && item.localPath != null) {
      return item.song.copyWith(localPath: item.localPath);
    }
    return null;
  }

  int get totalBytesUsed =>
      completed.fold(0, (sum, d) => sum + (d.fileSizeBytes ?? 0));

  // ── Lifecycle ─────────────────────────────────────────────────────────────
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    final box = await Hive.openBox<Map>(_boxName);
    _box = box;
    if (!_boxReady.isCompleted) _boxReady.complete(box);

    final interrupted = <String>[];
    final stale = <String>[];
    for (final raw in box.values) {
      try {
        final item = DownloadItem.fromJson(Map<String, dynamic>.from(raw));
        final id = item.song.id;
        switch (item.status) {
          case DownloadStatus.downloading:
          case DownloadStatus.queued:
            // App was killed mid-download: keep the partial data and continue.
            _items[id] = item.copyWith(
                status: DownloadStatus.paused, note: null, speedBps: 0);
            interrupted.add(id);
            break;
          case DownloadStatus.cancelled:
            stale.add(id);
            break;
          case DownloadStatus.paused:
            _items[id] = item;
            if (item.note != null) interrupted.add(id); // auto-paused earlier
            break;
          default:
            _items[id] = item;
        }
      } catch (_) {}
    }
    notifyListeners();

    _connSub = Connectivity().onConnectivityChanged.listen((results) {
      if (results.isEmpty || results.every((r) => r == ConnectivityResult.none)) {
        return;
      }
      unawaited(_resumeAutoPaused());
    });

    unawaited(_postInit(interrupted, stale));
  }

  Future<void> _postInit(List<String> interrupted, List<String> stale) async {
    try {
      final box = _box ?? await _boxReady.future;
      for (final id in stale) {
        await box.delete(id);
        await _deleteParts(id);
      }

      // Drop "completed" entries whose file vanished (cleared storage, etc.).
      for (final item in List<DownloadItem>.from(_items.values)) {
        if (!item.isCompleted) continue;
        final path = item.localPath;
        if (path == null || path.isEmpty || path.startsWith('content://')) {
          continue;
        }
        if (!await File(path).exists()) {
          _items.remove(item.song.id);
          await box.delete(item.song.id);
        }
      }

      await _cleanOrphans();
      if (!_disposed) notifyListeners();
    } catch (_) {}

    await Future.delayed(const Duration(seconds: 2));
    for (final id in interrupted) {
      final item = _items[id];
      if (item == null || !item.isPaused) continue;
      unawaited(_enqueue(item.song, resume: true));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    _connSub?.cancel();
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  // ── Public control API ────────────────────────────────────────────────────
  /// Queues [song]. The future completes when the transfer ends: `true` for
  /// success / paused / cancelled / waiting for network, `false` only when the
  /// download really failed.
  Future<bool> download(Song song) async {
    if (isDownloaded(song.id) || isDownloading(song.id)) return true;
    if (song.isLocal) return false;
    final prev = _items[song.id];
    if (prev != null && prev.isPaused) return resumeDownload(song);
    AnalyticsService.instance.logDownload(song);
    return _enqueue(song, resume: false);
  }

  Future<bool> resumeDownload(Song song) async {
    final item = _items[song.id];
    if (item == null || !item.isPaused) return download(song);
    _autoPaused.remove(song.id);
    return _enqueue(song, resume: true);
  }

  Future<void> pauseDownload(String songId) async {
    final job = _jobs[songId];
    if (job == null) return;
    job.paused = true;
    if (_queue.remove(job)) {
      _jobs.remove(songId);
      _sessionTotal = math.max(0, _sessionTotal - 1);
      final item = _items[songId];
      if (item != null) {
        _setItem(item.copyWith(
            status: DownloadStatus.paused, note: null, speedBps: 0),
            persist: true);
      }
      if (!job.done.isCompleted) job.done.complete(true);
      return;
    }
    job.token?.cancel('paused');
  }

  Future<void> pauseAll() async {
    for (final id in List<String>.from(_jobs.keys)) {
      await pauseDownload(id);
    }
  }

  Future<void> resumeAll() async {
    for (final item in List<DownloadItem>.from(_items.values)) {
      if (item.isPaused) unawaited(resumeDownload(item.song));
    }
  }

  Future<void> cancelDownload(String songId) async {
    final job = _jobs[songId];
    if (job != null) {
      job.cancelled = true;
      if (_queue.remove(job)) {
        _jobs.remove(songId);
        _sessionTotal = math.max(0, _sessionTotal - 1);
        await _removeItem(songId, deleteParts: true);
        if (!job.done.isCompleted) job.done.complete(true);
        return;
      }
      job.token?.cancel('cancelled'); // _execute() cleans up
      return;
    }
    final item = _items[songId];
    if (item != null && item.isPaused) {
      _autoPaused.remove(songId);
      await _removeItem(songId, deleteParts: true);
    }
  }

  Future<void> dismissFailed(String songId) async {
    final item = _items[songId];
    if (item == null || !item.isFailed) return;
    await _removeItem(songId, deleteParts: true);
  }

  Future<void> retry(Song song) async {
    await _removeItem(song.id, deleteParts: true);
    await download(song);
  }

  Future<bool> deleteDownload(String songId) async {
    final item = _items[songId];
    if (item?.localPath != null && item!.localPath!.isNotEmpty) {
      final deleted = await _engine.deletePublicDownload(item.localPath!);
      if (!deleted) {
        if (kDebugMode) {
          debugPrint('[Aurum] DownloadProvider: failed to delete file for $songId at ${item.localPath}');
        }
        return false;
      }
    }
    if (_jobs.containsKey(songId)) await cancelDownload(songId);
    _autoPaused.remove(songId);
    await _removeItem(songId, deleteParts: true);
    try {
      await NotificationService.instance.cancelProgress(songId);
    } catch (_) {}
    return true;
  }

  Future<void> downloadPlaylist({
    required String playlistId,
    required List<Song> songs,
    int maxConcurrent = 4,
  }) async {
    if (songs.isEmpty) return;
    if (_activePlaylistDownloads.contains(playlistId)) return;

    _activePlaylistDownloads.add(playlistId);
    notifyListeners();
    try {
      final pending =
          songs.where((s) => !s.isLocal && !isDownloaded(s.id)).toList();
      if (pending.isEmpty) return;
      final futures = <Future<bool>>[];
      for (final song in pending) {
        if (!_activePlaylistDownloads.contains(playlistId)) break;
        // Global queue limits real concurrency; just enqueue everything.
        futures.add(download(song));
      }
      await Future.wait(futures);
    } finally {
      _activePlaylistDownloads.remove(playlistId);
      notifyListeners();
    }
  }

  void cancelPlaylistDownload(String playlistId, List<Song> songs) {
    _activePlaylistDownloads.remove(playlistId);
    for (final song in songs) {
      if (isDownloading(song.id)) unawaited(cancelDownload(song.id));
    }
    notifyListeners();
  }

  // ── Queue ─────────────────────────────────────────────────────────────────
  Future<bool> _enqueue(Song song, {required bool resume}) {
    final existing = _jobs[song.id];
    if (existing != null) return existing.done.future;

    final job = _Job(song, resume: resume);
    _jobs[song.id] = job;
    final prev = _items[song.id];
    _setItem(
      DownloadItem(
        song: song,
        status: DownloadStatus.queued,
        progress: resume ? (prev?.progress ?? 0.0) : 0.0,
        resolvedUrl: resume ? prev?.resolvedUrl : null,
        bytesDownloaded: resume ? (prev?.bytesDownloaded ?? 0) : 0,
        fileSizeBytes: resume ? prev?.fileSizeBytes : null,
        segmentDone: resume ? (prev?.segmentDone ?? const []) : const [],
        addedAt: prev?.addedAt,
      ),
      persist: true,
    );
    _queue.add(job);
    _sessionTotal++;
    _pump();
    return job.done.future;
  }

  void _pump() {
    while (_running.length < _maxConcurrentSongs && _queue.isNotEmpty) {
      final job = _queue.removeAt(0);
      if (job.paused || job.cancelled) continue;
      _running[job.song.id] = job;
      unawaited(_runJob(job));
    }
    if (_running.isNotEmpty) {
      _ensureTicker();
      _syncService(force: true);
    }
  }

  Future<void> _runJob(_Job job) async {
    final id = job.song.id;
    var ok = true;
    try {
      ok = await _execute(job);
    } catch (e) {
      ok = false;
      if (kDebugMode) debugPrint('[Aurum] DownloadProvider: job $id crashed: $e');
    }
    _running.remove(id);
    _jobs.remove(id);
    if (!job.done.isCompleted) job.done.complete(ok);
    _pump();
    if (_running.isEmpty && _queue.isEmpty) {
      if (_sessionDone >= 2) {
        try {
          await NotificationService.instance.showCompleted(
              songId: '__batch__', title: '$_sessionDone songs downloaded');
        } catch (_) {}
      }
      _sessionDone = 0;
      _sessionTotal = 0;
      _ticker?.cancel();
      _ticker = null;
      unawaited(_engine.downloadServiceStop());
    }
  }

  Future<void> _resumeAutoPaused() async {
    for (final id in List<String>.from(_autoPaused)) {
      final item = _items[id];
      _autoPaused.remove(id);
      if (item == null || !item.isPaused) continue;
      unawaited(_enqueue(item.song, resume: true));
    }
  }

  // ── Execution ─────────────────────────────────────────────────────────────
  /// Returns false only for a real failure.
  Future<bool> _execute(_Job job) async {
    final id = job.song.id;
    try {
      await _transfer(job);
      _sessionDone++;
      return true;
    } catch (e) {
      _sessionTotal = math.max(_sessionDone, _sessionTotal - 1);
      if (e is _Aborted && !job.cancelled && !job.paused) {
        return true; // item was removed underneath us; nothing to report
      }
      if (job.cancelled) {
        await _removeItem(id, deleteParts: true);
        return true;
      }
      if (job.paused) {
        await _markPaused(job, note: null);
        return true;
      }
      if (e is _WaitNetwork) {
        _autoPaused.add(id);
        await _markPaused(job, note: e.note);
        return true;
      }
      if (e is _GiveUp) {
        final net = await _networkStatus(applyWifiPref: false);
        if (net != null) {
          _autoPaused.add(id);
          await _markPaused(job, note: net);
          return true;
        }
      }
      if (kDebugMode) debugPrint('[Aurum] DownloadProvider: $id failed: $e');
      await _deleteParts(id);
      final cur = _items[id];
      if (cur != null) {
        _setItem(cur.copyWith(status: DownloadStatus.failed, speedBps: 0, note: null),
            persist: true);
      }
      try {
        await NotificationService.instance
            .showFailed(songId: id, title: job.song.title);
      } catch (_) {}
      return false;
    }
  }

  Future<void> _markPaused(_Job job, {required String? note}) async {
    final id = job.song.id;
    final cur = _items[id];
    if (cur == null) return;
    final ctx = job.ctx;
    var done = cur.segmentDone;
    var bytes = cur.bytesDownloaded;
    if (ctx != null) {
      done = List<int>.from(ctx.done);
      bytes = ctx.received;
    }
    final total = cur.fileSizeBytes ?? 0;
    _setItem(
      cur.copyWith(
        status: DownloadStatus.paused,
        segmentDone: done,
        bytesDownloaded: bytes,
        progress: total > 0 ? (bytes / total).clamp(0.0, 1.0) : cur.progress,
        speedBps: 0,
        note: note,
      ),
      persist: true,
    );
  }

  Future<void> _transfer(_Job job) async {
    final song = job.song;
    final id = song.id;
    final token = job.token = CancelToken();
    void check() {
      if (job.cancelled || job.paused) throw _Aborted();
    }

    final net = await _networkStatus();
    if (net != null) throw _WaitNetwork(net);
    check();

    final dir = await _downloadsDir();
    final idSafe = _idSafe(id);
    if (!job.resume) await _deleteParts(id);

    final startItem = _items[id];
    if (startItem == null) throw _Aborted();
    final prevTotal = startItem.fileSizeBytes;
    _setItem(startItem.copyWith(status: DownloadStatus.downloading, note: null));

    // 1. Resolve the link.
    String? url = job.resume ? startItem.resolvedUrl : null;
    if (url == null || url.isEmpty) url = await _resolveUrl(song);
    check();
    if (url == null || url.isEmpty) throw _Fail('Could not resolve a download link');

    // 2. Probe size + Range support (re-resolve when the link is stale).
    _Probe? probe;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        probe = await _probe(url!, song, token);
        break;
      } on _UrlExpired {
        check();
        final fresh = await _resolveUrl(song, forceRefresh: true);
        check();
        if (fresh == null || fresh.isEmpty) throw _Fail('Link expired');
        url = fresh;
      } catch (e) {
        if (e is DioException && CancelToken.isCancel(e)) throw _Aborted();
        if (e is _Aborted) rethrow;
        if (attempt == 2 || !_isRetryable(e)) {
          throw _GiveUp(e);
        }
        await _sleep(job, 800 * (attempt + 1));
      }
    }
    if (probe == null) throw _Fail('Could not reach the server');
    check();

    final total = probe.total;
    final cur0 = _items[id];
    if (cur0 == null) throw _Aborted();
    _setItem(cur0.copyWith(
      resolvedUrl: url,
      fileSizeBytes: total > 0 ? total : null,
    ), persist: true);

    final String finalUrl = url!;
    final ext = _extFor(probe.contentType, finalUrl);

    // 3. Transfer.
    if (probe.rangeOk && total > 0) {
      // Stored progress is only valid for the same file size.
      if (job.resume && prevTotal != null && prevTotal != total) {
        await _deleteParts(id);
      }
      await _downloadSegmented(job, dir, idSafe, finalUrl, total, token);
    } else {
      await _downloadSingle(job, dir, idSafe, finalUrl, probe, token);
    }
    check();

    // 4. Assemble + validate + publish.
    final ctx = job.ctx!;
    final finalPath = await _assemble(job, ctx, dir, ext);
    final size = await File(finalPath).length();

    final cur = _items[id];
    if (cur == null) {
      try { await File(finalPath).delete(); } catch (_) {}
      throw _Aborted();
    }
    _setItem(
      cur.copyWith(
        status: DownloadStatus.completed,
        progress: 1.0,
        localPath: finalPath,
        fileSizeBytes: size,
        bytesDownloaded: size,
        speedBps: 0,
        note: null,
      ),
      persist: true,
    );
    // Batch / playlist downloads show ONE summary when the queue drains
    // (see _runJob) instead of a notification per song.
    if (_sessionTotal <= 1) {
      try {
        await NotificationService.instance
            .showCompleted(songId: id, title: song.title);
      } catch (_) {}
    }
  }

  Future<_Probe> _probe(String url, Song song, CancelToken token) async {
    final resp = await _client.get<ResponseBody>(
      url,
      cancelToken: token,
      options: Options(
        responseType: ResponseType.stream,
        receiveTimeout: const Duration(seconds: 20),
        headers: {..._headersFor(song), 'Range': 'bytes=0-0'},
        validateStatus: (_) => true,
      ),
    );
    final code = resp.statusCode ?? 0;
    if (code == 401 || code == 403 || code == 404 || code == 410) {
      throw _UrlExpired();
    }
    if (code >= 400) throw SocketException('HTTP $code');

    final ctype = resp.headers.value('content-type');
    if (code == 206) {
      final cr = resp.headers.value('content-range') ?? '';
      final m = RegExp(r'/(\d+)\s*$').firstMatch(cr);
      final total = m != null ? int.parse(m.group(1)!) : -1;
      try {
        await resp.data!.stream.drain<void>().timeout(const Duration(seconds: 5));
      } catch (_) {}
      return _Probe(total, total > 0, ctype, null);
    }
    // Server ignored Range: reuse this very response as the single stream.
    final len = int.tryParse(resp.headers.value('content-length') ?? '') ?? -1;
    return _Probe(len, false, ctype, resp.data);
  }

  Future<void> _downloadSegmented(
    _Job job,
    Directory dir,
    String idSafe,
    String url,
    int total,
    CancelToken token,
  ) async {
    final segCount = total < 1024 * 1024 ? 1 : (total < 3 * 1024 * 1024 ? 2 : 4);
    final size = (total / segCount).ceil();
    final starts = <int>[];
    final ends = <int>[];
    for (var i = 0; i < segCount; i++) {
      final s = i * size;
      final e = math.min(total, (i + 1) * size) - 1;
      if (s > e) break;
      starts.add(s);
      ends.add(e);
    }
    final ctx = _Ctx(
      url: url,
      total: total,
      segStart: starts,
      segEnd: ends,
      dirPath: dir.path,
      idSafe: idSafe,
    );
    // Continue from whatever is already on disk.
    for (var i = 0; i < ctx.segCount; i++) {
      final f = File(ctx.partPath(i));
      if (await f.exists()) {
        final len = await f.length();
        if (len > ctx.segLen(i)) {
          await f.delete();
        } else {
          ctx.done[i] = len;
        }
      }
    }
    job.ctx = ctx;
    job.lastRecv = ctx.received;

    Future<void> guarded(int i) async {
      try {
        await _segment(job, ctx, i);
      } catch (e) {
        final isCancel =
            (e is DioException && CancelToken.isCancel(e)) || e is _Aborted;
        if (!isCancel) {
          ctx.failure ??= e;
          if (!token.isCancelled) token.cancel('segment-failed');
        }
        rethrow;
      }
    }

    try {
      await Future.wait(
        List.generate(ctx.segCount, guarded),
        eagerError: true,
      );
    } catch (e) {
      if (job.cancelled || job.paused) throw _Aborted();
      final f = ctx.failure ?? e;
      if (f is _Fail || f is _GiveUp || f is _WaitNetwork) throw f;
      throw _GiveUp(f);
    }
  }

  Future<void> _segment(_Job job, _Ctx ctx, int i) async {
    final file = File(ctx.partPath(i));
    final segLen = ctx.segLen(i);
    var failures = 0;
    while (true) {
      if (job.cancelled || job.paused) throw _Aborted();
      if (ctx.done[i] >= segLen) return;
      final from = ctx.segStart[i] + ctx.done[i];
      final reqUrl = ctx.url;
      IOSink? sink;
      try {
        final resp = await _client.get<ResponseBody>(
          reqUrl,
          cancelToken: job.token,
          options: Options(
            responseType: ResponseType.stream,
            headers: {
              ..._headersFor(job.song),
              'Range': 'bytes=$from-${ctx.segEnd[i]}',
            },
          ),
        );
        if (resp.statusCode != 206) {
          throw _Fail('Server stopped supporting ranged downloads');
        }
        sink = file.openWrite(mode: FileMode.append);
        await for (final chunk in resp.data!.stream) {
          final room = segLen - ctx.done[i];
          if (chunk.length >= room) {
            sink.add(room == chunk.length ? chunk : chunk.sublist(0, room));
            ctx.done[i] += room;
            break;
          }
          sink.add(chunk);
          ctx.done[i] += chunk.length;
          failures = 0;
        }
        await sink.flush();
        await sink.close();
        sink = null;
        if (ctx.done[i] >= segLen) return;
        throw const SocketException('Segment ended early');
      } catch (e) {
        if (sink != null) {
          try { await sink.flush(); } catch (_) {}
          try { await sink.close(); } catch (_) {}
          sink = null;
        }
        if (e is _Aborted || e is _Fail) rethrow;
        if (e is DioException && CancelToken.isCancel(e)) throw _Aborted();
        if (e is DioException) {
          final code = e.response?.statusCode;
          if (code == 401 || code == 403 || code == 404 || code == 410) {
            await _refreshUrl(job, ctx, reqUrl);
            continue;
          }
        }
        if (!_isRetryable(e)) rethrow;
        failures++;
        if (failures > _maxSegmentRetries) throw _GiveUp(e);
        await _sleep(job, math.min(500 * (1 << (failures - 1)), 8000));
      }
    }
  }

  Future<void> _downloadSingle(
    _Job job,
    Directory dir,
    String idSafe,
    String url,
    _Probe probe,
    CancelToken token,
  ) async {
    await _deleteParts(job.song.id);
    final ctx = _Ctx(
      url: url,
      total: probe.total,
      segStart: [0],
      segEnd: [probe.total > 0 ? probe.total - 1 : -1],
      dirPath: dir.path,
      idSafe: idSafe,
    );
    job.ctx = ctx;
    job.lastRecv = 0;
    final file = File(ctx.partPath(0));
    ResponseBody? body = probe.body;
    var failures = 0;

    while (true) {
      if (job.cancelled || job.paused) throw _Aborted();
      IOSink? sink;
      final reqUrl = ctx.url;
      try {
        if (body == null) {
          final resp = await _client.get<ResponseBody>(
            reqUrl,
            cancelToken: token,
            options: Options(
              responseType: ResponseType.stream,
              headers: _headersFor(job.song),
            ),
          );
          body = resp.data;
        }
        ctx.done[0] = 0;
        sink = file.openWrite(mode: FileMode.write);
        await for (final chunk in body!.stream) {
          sink.add(chunk);
          ctx.done[0] += chunk.length;
        }
        await sink.flush();
        await sink.close();
        sink = null;
        return;
      } catch (e) {
        body = null;
        if (sink != null) {
          try { await sink.close(); } catch (_) {}
          sink = null;
        }
        if (e is _Aborted || e is _Fail) rethrow;
        if (e is DioException && CancelToken.isCancel(e)) throw _Aborted();
        if (e is DioException) {
          final code = e.response?.statusCode;
          if (code == 401 || code == 403 || code == 404 || code == 410) {
            await _refreshUrl(job, ctx, reqUrl);
            continue;
          }
        }
        if (!_isRetryable(e)) rethrow;
        failures++;
        if (failures > 3) throw _GiveUp(e);
        await _sleep(job, 800 * failures);
      }
    }
  }

  Future<void> _refreshUrl(_Job job, _Ctx ctx, String stale) async {
    if (ctx.url != stale) return; // another segment already refreshed it
    final inFlight = ctx.refreshing;
    if (inFlight != null) {
      await inFlight;
      return;
    }
    if (ctx.refreshCount >= 3) throw _Fail('Download link expired');
    ctx.refreshCount++;
    final f = () async {
      final fresh = await _resolveUrl(job.song, forceRefresh: true);
      if (fresh == null || fresh.isEmpty) throw _Fail('Download link expired');
      ctx.url = fresh;
      final cur = _items[job.song.id];
      if (cur != null) _setItem(cur.copyWith(resolvedUrl: fresh), notify: false);
    }();
    ctx.refreshing = f;
    try {
      await f;
    } finally {
      ctx.refreshing = null;
    }
  }

  Future<String> _assemble(_Job job, _Ctx ctx, Directory dir, String ext) async {
    final song = job.song;
    final tmp = File('${dir.path}/${ctx.idSafe}.assembling');
    if (await tmp.exists()) await tmp.delete();
    final out = tmp.openWrite();
    try {
      for (var i = 0; i < ctx.segCount; i++) {
        await out.addStream(File(ctx.partPath(i)).openRead());
      }
    } finally {
      await out.close();
    }
    final len = await tmp.length();
    if (ctx.total > 0 && len != ctx.total) {
      await tmp.delete();
      await _deleteParts(song.id);
      throw _Fail('Downloaded file is incomplete');
    }
    if (len < 4096) {
      await tmp.delete();
      await _deleteParts(song.id);
      throw _Fail('Downloaded file is too small');
    }
    // An error page saved as audio would otherwise "complete" and never play.
    final head = await tmp.openRead(0, 16).first;
    if (head.isNotEmpty && (head.first == 0x3C || head.first == 0x7B)) {
      await tmp.delete();
      await _deleteParts(song.id);
      throw _Fail('Server returned an error page');
    }

    final dest = File(_finalPath(dir, song, ext));
    if (await dest.exists()) await dest.delete();
    await tmp.rename(dest.path);
    await _deleteParts(song.id);
    return dest.path;
  }

  // ── Ticker: progress, speed, notification ────────────────────────────────
  void _ensureTicker() {
    if (_ticker != null) return;
    _tickWatch
      ..reset()
      ..start();
    _tickCount = 0;
    _ticker = Timer.periodic(const Duration(milliseconds: 1000), (_) => _tick());
  }

  void _tick() {
    final seconds = _tickWatch.elapsedMilliseconds / 1000.0;
    _tickWatch
      ..reset()
      ..start();
    if (seconds <= 0) return;
    _tickCount++;
    final persistNow = _tickCount % 4 == 0;

    for (final job in _running.values) {
      final ctx = job.ctx;
      final item = _items[job.song.id];
      if (ctx == null || item == null || item.status != DownloadStatus.downloading) {
        continue;
      }
      final recv = ctx.received;
      final inst = math.max(0, recv - job.lastRecv) / seconds;
      job.lastRecv = recv;
      job.speed = job.speed == 0 ? inst : job.speed * 0.6 + inst * 0.4;
      final progress = ctx.total > 0
          ? (recv / ctx.total).clamp(0.0, 1.0).toDouble()
          : item.progress;
      final updated = item.copyWith(
        progress: progress,
        bytesDownloaded: recv,
        speedBps: job.speed,
        segmentDone: List<int>.from(ctx.done),
      );
      _items[job.song.id] = updated;
      if (persistNow) _persistBox(updated);
    }
    notifyListeners();
    if (_tickCount % 2 == 0) _syncService();
  }

  void _syncService({bool force = false}) {
    if (_running.isEmpty) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastServiceSync).inMilliseconds < 900) return;
    _lastServiceSync = now;

    var frac = _sessionDone.toDouble();
    var speed = 0.0;
    for (final j in _running.values) {
      final c = j.ctx;
      if (c != null && c.total > 0) frac += c.received / c.total;
      speed += j.speed;
    }
    final total = math.max(1, _sessionTotal);
    final pct = (frac / total * 100).clamp(0, 100).floor();
    final single = total == 1;
    final title = single ? _running.values.first.song.title : 'Downloading songs';
    final parts = <String>[
      if (!single) '${math.min(_sessionDone + 1, total)} of $total',
      '$pct%',
      if (speed > 1) _fmtSpeed(speed),
    ];
    unawaited(_engine.downloadServiceUpdate(
      title: title,
      text: parts.join(' · '),
      progress: pct,
    ));
  }

  static String _fmtSpeed(double bps) {
    const mb = 1024 * 1024;
    if (bps >= mb) return '${(bps / mb).toStringAsFixed(1)} MB/s';
    return '${(bps / 1024).round()} KB/s';
  }

  // ── Helpers ──────────────────────────────────────────────────────────────
  void _setItem(DownloadItem item, {bool persist = false, bool notify = true}) {
    _items[item.song.id] = item;
    if (persist) _persistBox(item);
    if (notify) notifyListeners();
  }

  void _persistBox(DownloadItem item) {
    unawaited(() async {
      try {
        final box = _box ?? await _boxReady.future;
        await box.put(item.song.id, item.toJson());
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[Aurum] DownloadProvider: failed to persist ${item.song.id}: $e');
        }
      }
    }());
  }

  Future<void> _removeItem(String songId, {bool deleteParts = false}) async {
    _items.remove(songId);
    notifyListeners();
    if (deleteParts) await _deleteParts(songId);
    try {
      final box = _box ?? await _boxReady.future;
      await box.delete(songId);
    } catch (_) {}
  }

  Future<Directory> _downloadsDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/downloads');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  String _idSafe(String id) => id.replaceAll(RegExp(r'[^\w\-]'), '_');

  Future<void> _deleteParts(String songId) async {
    try {
      final dir = await _downloadsDir();
      final prefix = _idSafe(songId);
      await for (final e in dir.list(followLinks: false)) {
        if (e is! File) continue;
        final name = e.uri.pathSegments.last;
        if (name.startsWith('$prefix.part') || name == '$prefix.assembling') {
          try { await e.delete(); } catch (_) {}
        }
      }
    } catch (_) {}
  }

  Future<void> _cleanOrphans() async {
    final keep = <String>{
      for (final i in _items.values)
        if (i.isPaused) _idSafe(i.song.id),
    };
    final dir = await _downloadsDir();
    await for (final e in dir.list(followLinks: false)) {
      if (e is! File) continue;
      final name = e.uri.pathSegments.last;
      final isTemp = name.contains('.part') || name.endsWith('.assembling');
      if (!isTemp) continue;
      final owner = name.substring(0, name.indexOf('.'));
      if (!keep.contains(owner)) {
        try { await e.delete(); } catch (_) {}
      }
    }
  }

  String _safeBase(Song song) {
    final safe = '${song.title}_${song.artist}'
        .replaceAll(RegExp(r'[^\w\s\-]'), '')
        .trim()
        .replaceAll(RegExp(r'\s+'), '_');
    final base = safe.isEmpty ? _idSafe(song.id) : safe;
    return base.length > 120 ? base.substring(0, 120) : base;
  }

  String _finalPath(Directory dir, Song song, String ext) {
    final base = _safeBase(song);
    final candidate = '${dir.path}/$base.$ext';
    final takenByOther = _items.values.any((i) =>
        i.song.id != song.id && i.isCompleted && i.localPath == candidate);
    return takenByOther
        ? '${dir.path}/${base}_${_idSafe(song.id)}.$ext'
        : candidate;
  }

  String _extFor(String? contentType, String url) {
    final c = (contentType ?? '').toLowerCase();
    if (c.contains('webm')) return 'webm';
    if (c.contains('ogg') || c.contains('opus')) return 'ogg';
    if (c.contains('mp4') || c.contains('m4a') || c.contains('aac')) return 'm4a';
    if (c.contains('mpeg') || c.contains('mp3')) return 'mp3';
    final u = url.toLowerCase();
    if (u.contains('mime=audio%2fwebm') || u.contains('mime=audio/webm')) return 'webm';
    if (u.contains('mime=audio%2fmp4') || u.contains('mime=audio/mp4')) return 'm4a';
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    if (path.endsWith('.mp4') || path.endsWith('.m4a')) return 'm4a';
    if (path.endsWith('.webm')) return 'webm';
    return 'mp3';
  }

  Map<String, String> _headersFor(Song song) => {
        if (song.source == SongSource.youtube) 'Referer': 'https://www.youtube.com/',
      };

  bool _isRetryable(Object e) {
    if (e is FileSystemException) return false;
    if (e is DioException) {
      switch (e.type) {
        case DioExceptionType.cancel:
        case DioExceptionType.badCertificate:
          return false;
        case DioExceptionType.badResponse:
          final c = e.response?.statusCode ?? 0;
          return c >= 500 || c == 429 || c == 408;
        default:
          return true;
      }
    }
    return e is SocketException ||
        e is HttpException ||
        e is TimeoutException ||
        e is HandshakeException ||
        e is TlsException;
  }

  /// Sleeps but wakes up quickly when the user pauses / cancels.
  Future<void> _sleep(_Job job, int ms) async {
    var left = ms;
    while (left > 0) {
      if (job.cancelled || job.paused) throw _Aborted();
      final step = math.min(200, left);
      await Future.delayed(Duration(milliseconds: step));
      left -= step;
    }
  }

  /// null = OK to download now, otherwise the reason to show to the user.
  Future<String?> _networkStatus({bool applyWifiPref = true}) async {
    List<ConnectivityResult> r;
    try {
      r = await Connectivity().checkConnectivity();
    } catch (_) {
      return null;
    }
    if (r.isEmpty || r.every((x) => x == ConnectivityResult.none)) {
      return 'No connection · resumes automatically';
    }
    if (!applyWifiPref) return null;
    final prefs = await SharedPreferences.getInstance();
    final wifiOnly = prefs.getBool('download_wifi_only') ?? true;
    if (wifiOnly &&
        !r.contains(ConnectivityResult.wifi) &&
        !r.contains(ConnectivityResult.ethernet)) {
      return 'Waiting for Wi‑Fi';
    }
    return null;
  }

  Future<String?> _resolveUrl(Song song, {bool forceRefresh = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final rawQuality = prefs.getString('download_quality') ?? '320kbps';
    final List<String> qualityOrder = rawQuality == '160kbps'
        ? const ['160kbps', '320kbps']
        : const ['320kbps', '160kbps'];

    String? url = (forceRefresh || song.source == SongSource.saavn)
        ? null
        : song.streamUrl;
    if (url != null && url.isNotEmpty && url.startsWith('http')) return url;

    url = null;
    try {
      if (song.source == SongSource.youtube) {
        for (var attempt = 0; attempt < 3 && url == null; attempt++) {
          if (attempt > 0) {
            await Future.delayed(Duration(milliseconds: 800 * attempt));
          }
          url = await _engine.resolveForDownload(song, forceRefresh: forceRefresh);
        }
      }
      for (var attempt = 0; attempt < 2 && (url == null || url.isEmpty); attempt++) {
        if (attempt > 0) await Future.delayed(const Duration(seconds: 1));
        url = (forceRefresh && song.source != SongSource.saavn)
            ? await ApiService.resolveStreamUrl(song, forceRefresh: true)
            : await ApiService.resolveDownloadUrl(song, qualityOrder: qualityOrder);
      }
    } catch (_) {
      url = null;
    }

    if (song.source == SongSource.saavn &&
        url != null &&
        AudioPrefs.lastResolvedKbps != null &&
        AudioPrefs.lastResolvedKbps! < 160) {
      url = null;
    }
    return url;
  }
}
