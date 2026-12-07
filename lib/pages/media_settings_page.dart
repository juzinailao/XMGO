import 'package:flutter/material.dart';

import '../common/widgets/glass_menu.dart';

import '../common/widgets/adaptive_text.dart';
import '../common/widgets/app_header.dart';
import '../models/xmly_models.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import '../storage/app_storage.dart';

class MediaSettingsPage extends StatelessWidget {
  const MediaSettingsPage({
    required this.runtime,
    this.embedded = false,
    super.key,
  });

  final AppRuntime runtime;
  final bool embedded;

  Future<void> _update(
    BuildContext context,
    String group,
    String key,
    Object value,
  ) async {
    try {
      await runtime.storage.transaction((state) {
        final settings = state['settings'] as Map;
        final section = xmlyMap(settings[group]);
        section[key] = value;
        settings[group] = section;
      });
      runtime.changed();
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('媒体设置保存失败')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = ListenableBuilder(
      listenable: runtime,
      builder: (context, _) {
        final settings = runtime.storage.state['settings'] as Map;
        final media = xmlyMap(settings['media']);
        final tags = xmlyMap(settings['tags']);
        const formats = {'original': '保留原格式', 'm4a': 'M4A', 'm4b': 'M4B'};
        final format = formats.containsKey(media['format'])
            ? media['format'] as String
            : 'original';
        return ListView(
          padding: XmGlassPageBody.scrollPadding(
            context,
            const EdgeInsets.all(20),
          ),
          children: [
            const PageHeading('媒体格式'),
            const SizedBox(height: 16),
            const Text('下载格式'),
            const SizedBox(height: 6),
            XmGlassSelect<String>(
              key: ValueKey(format),
              value: format,
              items: [
                for (final entry in formats.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: (value) {
                if (value != null) _update(context, 'media', 'format', value);
              },
            ),
            if (format != 'original')
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('写入专辑、主播和标题'),
                value: tags['enabled'] != false,
                onChanged: (value) =>
                    _update(context, 'tags', 'enabled', value),
              ),
          ],
        );
      },
    );
    return embedded
        ? content
        : Scaffold(
            extendBodyBehindAppBar: true,
            appBar: const AppHeader(title: Text('媒体处理')),
            body: XmGlassPageBody(child: content),
          );
  }
}

class AlbumTagsPage extends StatefulWidget {
  const AlbumTagsPage({
    required this.runtime,
    required this.albumId,
    required this.albumTitle,
    this.embedded = false,
    super.key,
  });
  final AppRuntime runtime;
  final String albumId, albumTitle;
  final bool embedded;

  @override
  State<AlbumTagsPage> createState() {
    AppLog.instance.trace(
      "lib/pages/media_settings_page.dart::AlbumTagsPage.createState",
    );
    return _AlbumTagsPageState();
  }
}

class _AlbumTagsPageState extends State<AlbumTagsPage> {
  static const _fields = {
    'titlePrefix': '标题前缀',
    'album': '专辑名',
    'artist': '主播',
    'genre': '类型',
    'description': '简介',
  };
  final _form = GlobalKey<FormState>();
  final _controllers = <String, TextEditingController>{};
  final _overridden = <String>{};
  final _changed = <String>{};
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/pages/media_settings_page.dart::_AlbumTagsPageState.initState",
    );

    super.initState();
    final settings = widget.runtime.storage.state['settings'] as Map;
    final albums = settings['albumTags'];
    final saved = albums is Map && albums[widget.albumId] is Map
        ? albums[widget.albumId] as Map
        : const {};
    for (final key in _fields.keys) {
      final value = saved[key];
      _controllers[key] = TextEditingController(
        text: value is String ? value : '',
      );
      if (value is String) _overridden.add(key);
    }
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/media_settings_page.dart::_AlbumTagsPageState.dispose",
    );

    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _reset(String key) {
    AppLog.instance.trace(
      "lib/pages/media_settings_page.dart::_AlbumTagsPageState._reset",
    );

    _controllers[key]!.clear();
    _overridden.remove(key);
    _changed.add(key);
  }

  Future<void> _save() {
    AppLog.instance.trace(
      "lib/pages/media_settings_page.dart::_AlbumTagsPageState._save",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/media_settings_page.dart::_AlbumTagsPageState._save.closure#1",
      );

      if (_saving || !_form.currentState!.validate()) return;
      if (widget.albumId.trim().isEmpty) {
        setState(() {
          AppLog.instance.trace(
            "lib/pages/media_settings_page.dart::_AlbumTagsPageState._save.closure#1.closure#1",
          );
          _error = '专辑标识无效';
        });
        return;
      }
      if (_changed.isEmpty) {
        Navigator.of(context).pop();
        return;
      }
      setState(() {
        AppLog.instance.trace(
          "lib/pages/media_settings_page.dart::_AlbumTagsPageState._save.closure#1.closure#2",
        );

        _saving = true;
        _error = null;
      });
      try {
        await widget.runtime.storage.transaction((state) {
          AppLog.instance.trace(
            "lib/pages/media_settings_page.dart::_AlbumTagsPageState._save.closure#1.closure#3",
          );

          final settings = state['settings'] as Map;
          final albums = settings.putIfAbsent('albumTags', () {
            AppLog.instance.trace(
              "lib/pages/media_settings_page.dart::_AlbumTagsPageState._save.closure#1.closure#3.closure#1",
            );
            return <String, dynamic>{};
          }) as Map;
          final values = albums.putIfAbsent(widget.albumId, () {
            AppLog.instance.trace(
              "lib/pages/media_settings_page.dart::_AlbumTagsPageState._save.closure#1.closure#3.closure#2",
            );
            return <String, dynamic>{};
          }) as Map;
          for (final key in _changed) {
            if (_overridden.contains(key)) {
              values[key] = _controllers[key]!.text;
            } else {
              values.remove(key);
            }
          }
          if (values.isEmpty) albums.remove(widget.albumId);
        });
        widget.runtime.changed();
        if (mounted) Navigator.of(context).pop();
      } catch (error, stack) {
        if (!(error is StorageException &&
                const {'too_large', 'secret_in_state'}.contains(error.code)) &&
            !AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.error,
            'settings',
            'Saving album tags failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
        }
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/media_settings_page.dart::_AlbumTagsPageState._save.closure#1.closure#4",
            );
            _error = '标签保存失败，原值已保留';
          });
      } finally {
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/media_settings_page.dart::_AlbumTagsPageState._save.closure#1.closure#5",
            );
            _saving = false;
          });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/media_settings_page.dart::_AlbumTagsPageState.build",
    );
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: widget.embedded
            ? null
            : AppHeader(title: AdaptiveText(widget.albumTitle)),
        body: Form(
          key: _form,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                padding: EdgeInsets.all(
                  MediaQuery.sizeOf(context).width < 320 ? 8 : 16,
                ),
                children: [
                  if (_saving) const LinearProgressIndicator(),
                  if (_error != null)
                    Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  for (final entry in _fields.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: TextFormField(
                        key: ValueKey('albumTag:${entry.key}'),
                        controller: _controllers[entry.key],
                        enabled: !_saving,
                        minLines: 1,
                        maxLines: entry.key == 'description' ? 5 : 1,
                        decoration: InputDecoration(
                          labelText: entry.value,
                          helperText: _overridden.contains(entry.key)
                              ? '已覆盖'
                              : '使用原标签',
                          suffixIcon: IconButton(
                            tooltip: '重置${entry.value}',
                            onPressed: _saving
                                ? null
                                : () {
                                    AppLog.instance.trace(
                                      "lib/pages/media_settings_page.dart::_AlbumTagsPageState.build.closure#1",
                                    );
                                    setState(() {
                                      AppLog.instance.trace(
                                        "lib/pages/media_settings_page.dart::_AlbumTagsPageState.build.closure#1.closure#1",
                                      );
                                      _reset(entry.key);
                                    });
                                  },
                            icon: const Icon(Icons.restart_alt),
                          ),
                        ),
                        validator: (value) {
                          AppLog.instance.trace(
                            "lib/pages/media_settings_page.dart::_AlbumTagsPageState.build.closure#2",
                          );
                          return (value ?? '').contains('\u0000')
                              ? '不能包含空字符'
                              : null;
                        },
                        onChanged: (_) {
                          AppLog.instance.trace(
                            "lib/pages/media_settings_page.dart::_AlbumTagsPageState.build.closure#3",
                          );
                          setState(() {
                            AppLog.instance.trace(
                              "lib/pages/media_settings_page.dart::_AlbumTagsPageState.build.closure#3.closure#1",
                            );

                            _overridden.add(entry.key);
                            _changed.add(entry.key);
                          });
                        },
                      ),
                    ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        key: const ValueKey('saveAlbumTags'),
                        onPressed: _saving ? null : _save,
                        child: const Text('保存'),
                      ),
                      TextButton(
                        onPressed: _saving
                            ? null
                            : () {
                                AppLog.instance.trace(
                                  "lib/pages/media_settings_page.dart::_AlbumTagsPageState.build.closure#4",
                                );
                                Navigator.of(context).pop();
                              },
                        child: const Text('取消'),
                      ),
                      TextButton(
                        onPressed: _saving
                            ? null
                            : () {
                                AppLog.instance.trace(
                                  "lib/pages/media_settings_page.dart::_AlbumTagsPageState.build.closure#5",
                                );
                                setState(() {
                                  AppLog.instance.trace(
                                    "lib/pages/media_settings_page.dart::_AlbumTagsPageState.build.closure#5.closure#1",
                                  );

                                  for (final key in _fields.keys) {
                                    _reset(key);
                                  }
                                });
                              },
                        child: const Text('全部重置'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
