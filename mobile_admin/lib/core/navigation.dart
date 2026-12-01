import 'package:flutter/widgets.dart';

/// Clé du navigateur racine, partagée entre l'app native et l'UI web.
/// Elle permet au shell Android (bouton retour) de déléguer la navigation
/// à l'application Flutter Web chargée dans la WebView.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();
