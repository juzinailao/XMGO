import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'services/account_service.dart';
import 'services/app_log.dart';
import 'services/app_runtime.dart';
import 'storage/app_storage.dart';
import 'storage/flutter_credential_store.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final entry in const {
      'XMGO / XMPlus': 'LICENSE',
      'XMPlus · 来源与版权': 'NOTICE',
      'PiliPlus': 'licenses/upstream/LICENSE.PiliPlus',
      'HarmonyOS Sans': 'licenses/fonts/HarmonyOS_Sans_SC_LICENSE.txt',
      'OrderedSet': 'licenses/upstream/LICENSE.OrderedSet',
      'Archive · 上游声明': 'licenses/upstream/LICENSE.Archive-extra.md',
    }.entries) {
      yield LicenseEntryWithLineBreaks([
        entry.key,
      ], await rootBundle.loadString(entry.value));
    }
  });
  runApp(XmgoBootstrap(open: openRuntime));
}

Future<AppRuntime> openRuntime() async {
  AppStorage? storage;
  var phase = 'STARTUP-DIRECTORY';
  try {
    final directory = await getApplicationSupportDirectory();
    await AppLog.instance.initialize(
      directory: Directory(p.join(directory.path, 'logs')),
    );
    phase = 'STARTUP-PROFILE';
    storage = await AppStorage.open(directory.path);
    phase = 'STARTUP-SERVICES';
    final runtime = AppRuntime(
      storage: storage,
      secrets: FlutterCredentialStore(),
    );
    await runtime.load();
    return runtime;
  } catch (error, stack) {
    final log = AppLog.instance;
    log.write(
      AppLogLevel.error,
      'startup',
      phase,
      error: error,
      stackTrace: stack,
    );
    try {
      await storage?.close();
    } catch (cleanupError, cleanupStack) {
      log.write(
        AppLogLevel.warning,
        'startup',
        'Closing the profile after failed startup',
        error: cleanupError,
        stackTrace: cleanupStack,
      );
    }
    final failure = switch (error) {
      StorageException(:final code, :final message) => XmgoStartupFailure(
        'PROFILE-$code',
        message,
      ),
      AccountException(:final code, :final message) => XmgoStartupFailure(
        'ACCOUNT-$code',
        message,
      ),
      _ when phase == 'STARTUP-DIRECTORY' => XmgoStartupFailure(
        phase,
        '无法访问 XMGO 的应用资料目录。',
      ),
      _ when phase == 'STARTUP-PROFILE' => XmgoStartupFailure(
        phase,
        '无法打开 XMGO 的本机资料。',
      ),
      _ => XmgoStartupFailure(phase, 'XMGO 无法初始化应用服务。'),
    };
    Error.throwWithStackTrace(failure, stack);
  }
}
