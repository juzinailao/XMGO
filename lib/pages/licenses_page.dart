import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../common/widgets/app_header.dart';

class LicensesPage extends StatefulWidget {
  const LicensesPage({super.key});

  @override
  State<LicensesPage> createState() => _LicensesPageState();
}

class _LicensesPageState extends State<LicensesPage> {
  late Future<Map<String, List<LicenseEntry>>> _licenses = _load();

  Future<Map<String, List<LicenseEntry>>> _load() async {
    final byPackage = <String, List<LicenseEntry>>{};
    await for (final entry in LicenseRegistry.licenses) {
      for (final package in entry.packages) {
        (byPackage[package] ??= []).add(entry);
      }
    }
    return byPackage;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    extendBodyBehindAppBar: true,
    appBar: const AppHeader(title: Text('开源许可证')),
    body: XmGlassPageBody(
      child: FutureBuilder(
        future: _licenses,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => setState(() => _licenses = _load()),
                child: const Text('重试加载许可证'),
              ),
            );
          }
          final licenses = snapshot.data;
          if (licenses == null) {
            return const Center(child: CircularProgressIndicator.adaptive());
          }
          final packages = licenses.keys.toList()
            ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
          return ListView.separated(
            padding: XmGlassPageBody.scrollPadding(
              context,
              const EdgeInsets.all(20),
            ),
            itemCount: packages.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final package = packages[index];
              final entries = licenses[package]!;
              return ListTile(
                title: Text(package),
                subtitle: Text('${entries.length} 份许可证'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        _LicenseTextPage(package: package, entries: entries),
                  ),
                ),
              );
            },
          );
        },
      ),
    ),
  );
}

class _LicenseTextPage extends StatelessWidget {
  const _LicenseTextPage({required this.package, required this.entries});

  final String package;
  final List<LicenseEntry> entries;

  @override
  Widget build(BuildContext context) => Scaffold(
    extendBodyBehindAppBar: true,
    appBar: AppHeader(title: Text(package)),
    body: XmGlassPageBody(
      child: Builder(
        builder: (context) => ListView.separated(
          padding: XmGlassPageBody.scrollPadding(
            context,
            const EdgeInsets.all(20),
          ),
          itemCount: entries.length,
          separatorBuilder: (_, _) => const Divider(height: 30),
          itemBuilder: (context, index) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final paragraph in entries[index].paragraphs)
                Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: paragraph.indent == LicenseParagraph.centeredIndent
                        ? 0
                        : 12.0 * paragraph.indent.clamp(0, 4),
                    bottom: 10,
                  ),
                  child: SelectableText(
                    paragraph.text,
                    textAlign:
                        paragraph.indent == LicenseParagraph.centeredIndent
                        ? TextAlign.center
                        : TextAlign.start,
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
