import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'common/theme.dart';
import 'common/widgets/glass_surface.dart';
import 'pages/download_page.dart';
import 'pages/shell_page.dart';
import 'services/app_runtime.dart';

class XmgoStartupFailure implements Exception {
  const XmgoStartupFailure(this.code, this.message);

  final String code, message;
}

class XmgoBootstrap extends StatefulWidget {
  const XmgoBootstrap({required this.open, super.key});

  final Future<AppRuntime> Function() open;

  @override
  State<XmgoBootstrap> createState() => _XmgoBootstrapState();
}

class _XmgoBootstrapState extends State<XmgoBootstrap> {
  late var _startup = Future<AppRuntime>.sync(widget.open);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AppRuntime>(
      future: _startup,
      builder: (context, snapshot) {
        if (snapshot.data case final runtime?) return MyApp(runtime: runtime);
        final failure = snapshot.error;
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: getThemeData(
            seedColor: const Color(AppAppearance.defaultSeedColor),
            brightness: Brightness.light,
          ),
          darkTheme: getThemeData(
            seedColor: const Color(AppAppearance.defaultSeedColor),
            brightness: Brightness.dark,
          ),
          home: Scaffold(
            body: SafeArea(
              child: Center(
                child: snapshot.connectionState != ConnectionState.done
                    ? const CircularProgressIndicator.adaptive()
                    : Padding(
                        padding: const EdgeInsets.all(20),
                        child: XmGlassSurface(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  failure is XmgoStartupFailure
                                      ? failure.message
                                      : 'XMGO 启动失败，请重试。',
                                  textAlign: TextAlign.center,
                                ),
                                if (failure is XmgoStartupFailure) ...[
                                  const SizedBox(height: 8),
                                  SelectableText(
                                    '诊断编号 ${failure.code}',
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                                TextButton(
                                  onPressed: () {
                                    final attempt = Future<AppRuntime>.sync(
                                      widget.open,
                                    );
                                    setState(() {
                                      _startup = attempt;
                                    });
                                  },
                                  child: const Text('重试'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class MyApp extends StatefulWidget {
  const MyApp({required this.runtime, super.key});

  final AppRuntime runtime;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late final _appearance = AppAppearance(widget.runtime.storage);
  final _navigator = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    widget.runtime.confirmDownload = (batch) async {
      final context = _navigator.currentContext;
      return context != null && await confirmDownloadBatch(context, batch);
    };
  }

  @override
  void dispose() {
    widget.runtime.confirmDownload = null;
    _appearance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _appearance,
      builder: (context, child) => MaterialApp(
        title: 'XMGO',
        debugShowCheckedModeBanner: false,
        navigatorKey: _navigator,
        theme: getThemeData(
          seedColor: _appearance.seedColor,
          brightness: Brightness.light,
          oledBlack: _appearance.oledBlack,
        ),
        darkTheme: getThemeData(
          seedColor: _appearance.seedColor,
          brightness: Brightness.dark,
          oledBlack: _appearance.oledBlack,
        ),
        themeMode: _appearance.themeMode,
        locale: const Locale('zh', 'CN'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        builder: (context, child) => XmGlassHost(
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: AppTextScaler(
                MediaQuery.textScalerOf(context),
                _appearance.textScale,
              ),
            ),
            child: child!,
          ),
        ),
        home: ShellPage(appearance: _appearance, runtime: widget.runtime),
      ),
    );
  }
}
