// Mise à jour APK : réservée aux plateformes natives (dart:io).
// Le Web ne compile donc jamais les plugins natifs (open_filex, permissions…).
export 'app_updater_stub.dart'
    if (dart.library.io) 'app_updater_io.dart';
