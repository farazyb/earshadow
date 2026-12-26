import 'package:material_ui/material_ui.dart';

import 'ui/app_services.dart';
import 'ui/app_shell.dart';
import 'ui/common.dart';

/// The app around its screens: name, theme (light and dark with the phone) and
/// the navigator the services push onto.
class EarshadowApp extends StatelessWidget {
  const EarshadowApp({
    super.key,
    required this.services,
    this.navigatorKey,
  });

  final AppServices services;
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  Widget build(BuildContext context) => MaterialApp(
        navigatorKey: navigatorKey,
        title: appName,
        theme: appTheme(Brightness.light),
        darkTheme: appTheme(Brightness.dark),
        home: AppShell(services: services),
      );
}
