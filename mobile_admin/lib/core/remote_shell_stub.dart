import 'package:flutter/material.dart';

class RemoteFileSelectorRequest {
  const RemoteFileSelectorRequest({
    required this.isCaptureEnabled,
    required this.acceptTypes,
    this.filenameHint,
  });

  final bool isCaptureEnabled;
  final List<String> acceptTypes;
  final String? filenameHint;
}

typedef RemoteFileSelector =
    Future<List<String>> Function(RemoteFileSelectorRequest request);

/// Sur le Web, l'application est déjà l'UI distante : aucun shell à afficher.
class RemoteShell extends StatelessWidget {
  const RemoteShell({
    super.key,
    required this.url,
    required this.child,
    this.onFallback,
    this.fileSelector,
    this.onSessionToken,
    this.appName = 'AngeValencia Admin',
  });

  final String url;
  final Widget child;
  final VoidCallback? onFallback;
  final RemoteFileSelector? fileSelector;
  final ValueChanged<String?>? onSessionToken;
  final String appName;

  @override
  Widget build(BuildContext context) => child;
}
