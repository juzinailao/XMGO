// Wide/narrow settings layout adapted from PiliPlus
// lib/pages/setting/view.dart, commit
// d9e9626f1a3f89cd9ca85e18f61aaba02634e12a (GNU GPL v3).
// Source: https://github.com/bggRGjQaUbCoE/PiliPlus

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../common/theme.dart';
import '../common/widgets/adaptive_text.dart';
import '../common/widgets/app_header.dart';
import '../services/account_profiles.dart';
import '../services/app_runtime.dart';
import '../services/app_log.dart';
import '../storage/app_storage.dart';
import 'account_page.dart';
import 'backup_page.dart';
import 'download_settings_page.dart';
import 'media_settings_page.dart';
import 'licenses_page.dart';
import 'playback_settings_page.dart';
import 'theme_color_editor.dart';

enum SettingsDestination {
  account('账号', Icons.person_outline_rounded),
  download('下载设置', Icons.tune_rounded),
  playback('播放', Icons.headphones_outlined),
  appearance('外观', Icons.palette_outlined),
  discovery('搜索与发现', Icons.explore_outlined),
  media('媒体处理', Icons.equalizer_rounded),
  backup('备份与恢复', Icons.settings_backup_restore_rounded),
  about('关于', Icons.info_outline_rounded);

  const SettingsDestination(this.label, this.icon);

  final String label;
  final IconData icon;

  Route<void> route({
    required AppAppearance appearance,
    required AppRuntime runtime,
    required AccountProfiles profiles,
  }) => MaterialPageRoute<void>(
    settings: RouteSettings(name: '/settings/$name'),
    builder: (context) => this == account
        ? _detail(appearance, runtime, profiles)
        : Scaffold(
            extendBodyBehindAppBar: true,
            appBar: AppHeader(title: AdaptiveText(label)),
            body: XmGlassPageBody(
              child: _detail(appearance, runtime, profiles),
            ),
          ),
  );

  Widget _detail(
    AppAppearance appearance,
    AppRuntime runtime,
    AccountProfiles profiles,
  ) => switch (this) {
    download => DownloadSettingsPage(runtime: runtime),
    media => MediaSettingsPage(runtime: runtime, embedded: true),
    playback => PlaybackSettingsPage(runtime: runtime, embedded: true),
    discovery => _DiscoverySettings(runtime: runtime),
    account => AccountPage(
      storage: runtime.storage,
      accounts: runtime.accounts,
      profiles: profiles,
      onChanged: runtime.changed,
      updates: runtime,
      queryQuota: runtime.ledger.queryQuota,
      latestQuota: runtime.ledger.latestQuota,
      usageStatus: runtime.usageStatus,
    ),
    backup => BackupPage(runtime: runtime, onChanged: appearance.reload),
    SettingsDestination.appearance => _AppearanceSettings(
      appearance: appearance,
      runtime: runtime,
    ),
    about => const _AboutSettings(),
  };
}

class _DiscoverySettings extends StatefulWidget {
  const _DiscoverySettings({required this.runtime});

  final AppRuntime runtime;

  @override
  State<_DiscoverySettings> createState() {
    AppLog.instance.trace(
      'lib/pages/settings_page.dart::_DiscoverySettings.createState',
    );
    return _DiscoverySettingsState();
  }
}

class _DiscoverySettingsState extends State<_DiscoverySettings> {
  bool _saving = false;
  String? _error;
  bool? _draft;

  Future<void> _save(bool value) {
    AppLog.instance.trace(
      'lib/pages/settings_page.dart::_DiscoverySettingsState._save',
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        'lib/pages/settings_page.dart::_DiscoverySettingsState._save.closure#1',
      );
      if (_saving) return;
      setState(() {
        AppLog.instance.trace(
          'lib/pages/settings_page.dart::_DiscoverySettingsState._save.closure#1.closure#1',
        );
        _saving = true;
        _draft = value;
        _error = null;
      });
      try {
        await widget.runtime.setShowHotWords(value);
      } catch (error, stack) {
        if (!(error is StorageException &&
                const {'too_large', 'secret_in_state'}.contains(error.code)) &&
            !AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.error,
            'settings',
            'Saving discovery preference failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
        }
        if (mounted) {
          setState(() {
            AppLog.instance.trace(
              'lib/pages/settings_page.dart::_DiscoverySettingsState._save.closure#1.closure#2',
            );
            _error = '设置保存失败，原设置已保留';
          });
        }
      } finally {
        if (mounted) {
          setState(() {
            AppLog.instance.trace(
              'lib/pages/settings_page.dart::_DiscoverySettingsState._save.closure#1.closure#3',
            );
            _saving = false;
            _draft = null;
          });
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/settings_page.dart::_DiscoverySettingsState.build',
    );
    return ListenableBuilder(
      listenable: widget.runtime,
      builder: (context, _) {
        AppLog.instance.trace(
          'lib/pages/settings_page.dart::_DiscoverySettingsState.build.closure#1',
        );
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: ListView(
              padding: XmGlassPageBody.scrollPadding(
                context,
                EdgeInsets.all(
                  MediaQuery.sizeOf(context).width < 700 ? 12 : 24,
                ),
              ),
              children: [
                const PageHeading('搜索偏好'),
                const SizedBox(height: 24),
                Card(
                  child: SwitchListTile.adaptive(
                    key: const ValueKey('showHotWords'),
                    title: const Text('显示热搜'),
                    value: _draft ?? widget.runtime.showHotWords,
                    onChanged: _saving ? null : _save,
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _AppearanceSettings extends StatefulWidget {
  const _AppearanceSettings({required this.appearance, required this.runtime});

  final AppAppearance appearance;
  final AppRuntime runtime;

  @override
  State<_AppearanceSettings> createState() {
    AppLog.instance.trace(
      "lib/pages/settings_page.dart::_AppearanceSettings.createState",
    );
    return _AppearanceSettingsState();
  }
}

class _AppearanceSettingsState extends State<_AppearanceSettings> {
  bool _editingColor = false;
  AppAppearance get appearance {
    AppLog.instance.trace(
      "lib/pages/settings_page.dart::_AppearanceSettingsState.appearance.get",
    );
    return widget.appearance;
  }

  AppRuntime get runtime {
    AppLog.instance.trace(
      "lib/pages/settings_page.dart::_AppearanceSettingsState.runtime.get",
    );
    return widget.runtime;
  }

  static const _colors = [
    (label: '莓红', color: Color(AppAppearance.defaultSeedColor)),
    (label: '松绿', color: Color(0xFF245C56)),
    (label: '浅红', color: Color(0xFFE57373)),
    (label: '青绿', color: Color(0xFF006A67)),
    (label: '蓝色', color: Color(0xFF295EA6)),
    (label: '紫色', color: Color(0xFF7054A2)),
    (label: '橙色', color: Color(0xFF9C4324)),
    (label: '粉色', color: Color(0xFF994568)),
  ];

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/settings_page.dart::_AppearanceSettingsState.build",
    );

    return ListenableBuilder(
      listenable: appearance,
      builder: (context, _) {
        AppLog.instance.trace(
          "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1",
        );
        final theme = Theme.of(context);
        return ListView(
          padding: XmGlassPageBody.scrollPadding(
            context,
            const EdgeInsets.all(20),
          ),
          children: [
            const PageHeading('外观偏好'),
            const SizedBox(height: 8),
            if (appearance.error != null)
              Text(
                appearance.error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 24),
            _SettingsCard(
              title: '主题',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final option in const [
                        (label: '跟随系统', mode: ThemeMode.system),
                        (label: '浅色', mode: ThemeMode.light),
                        (label: '深色', mode: ThemeMode.dark),
                      ])
                        ChoiceChip(
                          showCheckmark: false,
                          label: Text(
                            option.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          backgroundColor: Colors.transparent,
                          selectedColor: Colors.transparent,
                          side: BorderSide.none,
                          labelStyle: TextStyle(
                            color: appearance.themeMode == option.mode
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                          selected: appearance.themeMode == option.mode,
                          onSelected: (_) {
                            AppLog.instance.trace(
                              "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#1",
                            );
                            appearance.themeMode = option.mode;
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('OLED 纯黑'),
                    subtitle: const Text('仅深色主题生效，主背景使用纯黑色'),
                    value: appearance.oledBlack,
                    onChanged: (value) {
                      AppLog.instance.trace(
                        "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#2",
                      );
                      appearance.oledBlack = value;
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _SettingsCard(
              title: '主题色',
              child: AnimatedSize(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final option in _colors)
                          ChoiceChip(
                            showCheckmark: false,
                            label: Text(
                              option.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            avatar: CircleAvatar(
                              backgroundColor: option.color,
                              radius: 8,
                            ),
                            selected: appearance.seedColor == option.color,
                            onSelected: (_) {
                              AppLog.instance.trace(
                                "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#3",
                              );

                              setState(() {
                                AppLog.instance.trace(
                                  "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#3.closure#1",
                                );
                                _editingColor = false;
                              });
                              appearance.seedColor = option.color;
                            },
                          ),
                        ChoiceChip(
                          key: const ValueKey('customThemeColor'),
                          showCheckmark: false,
                          avatar: const Icon(Icons.colorize_outlined, size: 18),
                          label: const Text('自定义'),
                          selected:
                              _editingColor ||
                              !_colors.any((option) {
                                AppLog.instance.trace(
                                  "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#4",
                                );
                                return option.color == appearance.seedColor;
                              }),
                          onSelected: (_) {
                            AppLog.instance.trace(
                              "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#5",
                            );

                            setState(() {
                              AppLog.instance.trace(
                                "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#5.closure#1",
                              );
                              _editingColor = !_editingColor;
                            });
                          },
                        ),
                      ],
                    ),
                    if (_editingColor)
                      Padding(
                        padding: const EdgeInsets.only(top: 20),
                        child: ThemeColorEditor(
                          initialColor: appearance.seedColor,
                          oledBlack: appearance.oledBlack,
                          onCancel: () {
                            AppLog.instance.trace(
                              "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#6",
                            );
                            setState(() {
                              AppLog.instance.trace(
                                "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#6.closure#1",
                              );
                              _editingColor = false;
                            });
                          },
                          onApply: (color) {
                            AppLog.instance.trace(
                              "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#7",
                            );

                            appearance.seedColor = color;
                            setState(() {
                              AppLog.instance.trace(
                                "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#7.closure#1",
                              );
                              _editingColor = false;
                            });
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            _SettingsCard(
              title: '字号 ${(appearance.textScale * 100).round()}%',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Slider(
                    label: '${(appearance.textScale * 100).round()}%',
                    semanticFormatterCallback: (value) {
                      AppLog.instance.trace(
                        "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#8",
                      );
                      return '字号 ${(value * 100).round()}%';
                    },
                    min: 0.8,
                    max: 1.5,
                    divisions: 14,
                    value: appearance.textScale,
                    onChanged: (value) {
                      AppLog.instance.trace(
                        "lib/pages/settings_page.dart::_AppearanceSettingsState.build.closure#1.closure#9",
                      );
                      appearance.textScale = value;
                    },
                  ),
                  const Text('文字预览 0123456789'),
                  const SizedBox(height: 8),
                  const Text('在系统字号基础上调整，仍保留系统无障碍文字缩放。'),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace("lib/pages/settings_page.dart::_SettingsCard.build");

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHeading(title, section: true),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

class _AboutSettings extends StatefulWidget {
  const _AboutSettings();

  @override
  State<_AboutSettings> createState() => _AboutSettingsState();
}

class _AboutSettingsState extends State<_AboutSettings> {
  // Read the installed iOS bundle once when this page opens.
  late final _version = const MethodChannel('com.xmgo.player/app')
      .invokeMapMethod<String, String>('version');

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: XmGlassPageBody.scrollPadding(context, const EdgeInsets.all(20)),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Image.asset('assets/branding/xmgo.png', width: 64, height: 64),
        ),
        const SizedBox(height: 12),
        const PageHeading('XMGO'),
        FutureBuilder<Map<String, String>?>(
          future: _version,
          builder: (context, snapshot) {
            final version = snapshot.data?['version'];
            final build = snapshot.data?['build'];
            if (version == null || build == null) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '版本 $version（Build $build）',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        const Text('独立的喜马拉雅音频客户端，基于 XMPlus 开源源码。'),
        const SizedBox(height: 4),
        const Text('界面字体采用 HarmonyOS Sans SC。'),
        const SizedBox(height: 16),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.description_outlined),
          title: const Text('开源许可证'),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const LicensesPage())),
        ),
      ],
    );
  }
}
