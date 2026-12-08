import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'core/theme.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'state/app_controller.dart';

class ElyonApp extends StatelessWidget {
  const ElyonApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'إيليون للمحاسبة',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      home: const _Root(),
    );
  }
}

/// يوجّه بين شاشة الدخول والشاشة الرئيسية حسب حالة الجلسة.
class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    if (!controller.initialized) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return controller.user != null ? const HomeScreen() : const LoginScreen();
  }
}
