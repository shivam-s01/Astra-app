// ─────────────────────────────────────────────────────────────────
// Astra Music (Aurum) — Proprietary Software
// Copyright (c) 2026 Shivam Sharma. All rights reserved.
// Unauthorized copying, modification, distribution, or use of this
// file, via any medium, is strictly prohibited. See LICENSE.
// ─────────────────────────────────────────────────────────────────

import 'song.dart';

enum DownloadStatus { queued, downloading, paused, completed, failed, cancelled }

const Object _keep = Object();

class DownloadItem {
  final Song song;
  final DownloadStatus status;
  final double progress;
  final String? localPath;
  final int? fileSizeBytes;
  final DateTime addedAt;
  final String? resolvedUrl;
  final int bytesDownloaded;

  /// Bytes finished per parallel segment (empty for single-stream downloads).
  /// Persisted so a paused / interrupted download resumes exactly where it was.
  final List<int> segmentDone;

  /// Short human-readable reason shown under the title
  /// (e.g. "Waiting for Wi‑Fi", "No connection"). Persisted.
  final String? note;

  /// Live transfer speed in bytes/sec. Memory only, never persisted.
  final double speedBps;

  DownloadItem({
    required this.song,
    required this.status,
    this.progress = 0.0,
    this.localPath,
    this.fileSizeBytes,
    this.resolvedUrl,
    this.bytesDownloaded = 0,
    this.segmentDone = const [],
    this.note,
    this.speedBps = 0,
    DateTime? addedAt,
  }) : addedAt = addedAt ?? DateTime.now();

  bool get isCompleted => status == DownloadStatus.completed;
  bool get isQueued => status == DownloadStatus.queued;
  bool get isDownloading => status == DownloadStatus.downloading || status == DownloadStatus.queued;
  bool get isPaused => status == DownloadStatus.paused;
  bool get isFailed => status == DownloadStatus.failed;

  /// Seconds left at the current speed, or null when unknown.
  int? get etaSeconds {
    final total = fileSizeBytes;
    if (total == null || total <= 0 || speedBps < 1) return null;
    return ((total - bytesDownloaded) / speedBps).ceil().clamp(0, 359999);
  }

  DownloadItem copyWith({
    DownloadStatus? status,
    double? progress,
    String? localPath,
    int? fileSizeBytes,
    String? resolvedUrl,
    int? bytesDownloaded,
    List<int>? segmentDone,
    Object? note = _keep,
    double? speedBps,
  }) {
    return DownloadItem(
      song: song,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      localPath: localPath ?? this.localPath,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      resolvedUrl: resolvedUrl ?? this.resolvedUrl,
      bytesDownloaded: bytesDownloaded ?? this.bytesDownloaded,
      segmentDone: segmentDone ?? this.segmentDone,
      note: identical(note, _keep) ? this.note : note as String?,
      speedBps: speedBps ?? this.speedBps,
      addedAt: addedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'song': song.toJson(),
    'status': status.name,
    'progress': progress,
    'localPath': localPath,
    'fileSizeBytes': fileSizeBytes,
    'resolvedUrl': resolvedUrl,
    'bytesDownloaded': bytesDownloaded,
    'segmentDone': segmentDone,
    'note': note,
    'addedAt': addedAt.toIso8601String(),
  };

  factory DownloadItem.fromJson(Map<String, dynamic> json) {
    final statusStr = json['status']?.toString();
    final status = DownloadStatus.values.firstWhere(
      (s) => s.name == statusStr,
      orElse: () => DownloadStatus.failed,
    );
    return DownloadItem(
      song: Song.fromJson(Map<String, dynamic>.from(json['song'])),
      status: status,
      progress: (json['progress'] as num?)?.toDouble() ?? 0.0,
      localPath: json['localPath'],
      fileSizeBytes: (json['fileSizeBytes'] as num?)?.toInt(),
      resolvedUrl: json['resolvedUrl'],
      bytesDownloaded: (json['bytesDownloaded'] as num?)?.toInt() ?? 0,
      segmentDone: (json['segmentDone'] as List?)
              ?.map((e) => (e as num).toInt())
              .toList() ??
          const [],
      note: json['note'] as String?,
      addedAt: json['addedAt'] != null
          ? DateTime.tryParse(json['addedAt']) ?? DateTime.now()
          : DateTime.now(),
    );
  }
}
