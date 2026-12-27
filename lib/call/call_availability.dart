import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../platform/adaptive_platform.dart';
import '../platform/ohos_support.dart';
import 'call_manager.dart';

/// Whether to offer calls here. Phones always can; a desktop build can when it
/// ships an engine for this system and processor.
bool callsAvailableIn(BuildContext context) {
  if (isOhosTarget) return false;
  if (!isDesktopTargetPlatform(Theme.of(context).platform)) return true;
  return context.read<CallManager?>()?.supportsMediaCalls ?? false;
}
