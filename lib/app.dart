import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'shell/app_shell.dart';
import 'theme/app_theme.dart';

class ZaletApp extends StatelessWidget {
  const ZaletApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ZALET',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      locale: const Locale('uk'),
      supportedLocales: const [Locale('uk')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const AppShell(),
    );
  }
}
