// ─────────────────────────────────────────────────────────────────
// Astra Music (Aurum) — Proprietary Software
// Copyright (c) 2026 Shivam Sharma. All rights reserved.
// Unauthorized copying, modification, distribution, or use of this
// file, via any medium, is strictly prohibited. See LICENSE.
// ─────────────────────────────────────────────────────────────────

import 'package:flutter/services.dart';

class ScreenshotWatcher {
  ScreenshotWatcher._();

  static const EventChannel _channel =
      EventChannel('com.aurum.music/screenshot');

  static final Stream<bool> stream =
      _channel.receiveBroadcastStream().map((_) => true);
}
