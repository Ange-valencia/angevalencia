import 'package:flutter/material.dart';

import 'api_client.dart';

/// Version Web : la mise à jour APK est gérée par le shell natif.
class AppUpdater {
  AppUpdater(this.context, this.api);

  final BuildContext context;
  final ApiClient api;

  Future<void> checkForUpdate({bool silent = true}) async {}
}
