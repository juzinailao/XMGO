part of 'account_page.dart';

// Use the same header and glass materials as the other settings screens.
class _AccountFrame extends StatelessWidget {
  const _AccountFrame({
    required this.title,
    required this.child,
    this.action,
    this.maxWidth = 880,
  });
  final String title;
  final Widget child;
  final Widget? action;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final width = MediaQuery.sizeOf(context).width;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppHeader(
        title: AdaptiveText(title),
        centerTitle: false,
        actions: [?action],
      ),
      body: SizedBox.expand(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: dark
                  ? const [
                      Color(0xff1d141f),
                      Color(0xff301b2c),
                      Color(0xff171325),
                      Color(0xff0f0e14),
                    ]
                  : const [
                      Color(0xfffffafc),
                      Color(0xffffe7e7),
                      Color(0xfff6effb),
                      Color(0xfffcf9fc),
                    ],
            ),
          ),
          child: SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, box) {
                final gutter = width < 370
                    ? 13.0
                    : width >= 760
                    ? 32.0
                    : 20.0;
                return SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(
                    gutter,
                    MediaQuery.paddingOf(context).top + 18,
                    gutter,
                    38,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxWidth),
                      child: child,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group(this.child);
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.13 : .05),
            blurRadius: 18,
            offset: const Offset(0, 6),
            spreadRadius: -3,
          ),
        ],
      ),
      child: XmGlassSurface(
        radius: 22,
        level: GlassLevel.control,
        child: child,
      ),
    );
  }
}

class _Coast extends StatelessWidget {
  const _Coast(this.child, {this.compact = false});
  final Widget child;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(GlassRadius.panel);
    final fg = dark ? const Color(0xfffff6ff) : const Color(0xff48172a);
    return Container(
      width: double.infinity,
      constraints: BoxConstraints(minHeight: compact ? 166 : 194),
      alignment: Alignment.centerLeft,
      padding: EdgeInsets.symmetric(
        horizontal: MediaQuery.sizeOf(context).width < 370 ? 15 : 21,
        vertical: compact ? 12 : 16,
      ),
      decoration: BoxDecoration(
        color: dark ? const Color(0xff392842) : const Color(0xffffe0e2),
        borderRadius: radius,
        image: DecorationImage(
          image: AssetImage(
            dark
                ? 'assets/branding/account-dark.png'
                : 'assets/branding/account-light.png',
          ),
          fit: BoxFit.fill,
        ),
        boxShadow: [
          BoxShadow(
            color: dark ? Colors.black38 : const Color(0x35b5395d),
            blurRadius: 16,
            offset: const Offset(0, 7),
            spreadRadius: -4,
          ),
        ],
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(
          color: Colors.white.withValues(alpha: dark ? 0.34 : .8),
          width: 1.15,
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: .13),
            Colors.transparent,
            Colors.transparent,
            Colors.white.withValues(alpha: .08),
          ],
        ),
      ),
      child: DefaultTextStyle(
        style: TextStyle(
          color: fg,
          fontFamily: 'HarmonyOS Sans SC',
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        child: IconTheme(
          data: IconThemeData(color: fg),
          child: child,
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, this.onTap, {this.icon, this.fill = false});
  final String text;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool fill;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final base = primary.toARGB32() == 0xffff789f
        ? const Color(0xffc51650)
        : primary.computeLuminance() > .24
        ? Color.alphaBlend(Colors.black.withValues(alpha: .36), primary)
        : primary;
    return Opacity(
      opacity: onTap == null ? 0.58 : 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(32),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.alphaBlend(Colors.white.withValues(alpha: .2), base),
              base,
              Color.alphaBlend(Colors.black.withValues(alpha: .1), base),
            ],
          ),
          border: Border.all(color: Colors.white.withValues(alpha: .52)),
          boxShadow: [
            BoxShadow(
              color: base.withValues(alpha: .32),
              blurRadius: 10,
              offset: const Offset(0, 4),
              spreadRadius: -2,
            ),
          ],
        ),
        child: TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            foregroundColor: Colors.white,
            disabledForegroundColor: Colors.white,
            minimumSize: Size(fill ? double.infinity : 0, fill ? 49 : 44),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: 19, vertical: 9),
            shape: const StadiumBorder(),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 19),
                const SizedBox(width: 7),
              ],
              Flexible(
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: fill ? 16 : 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text, {this.error = false});
  final String text;
  final bool error;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(3, 10, 3, 4),
      child: Semantics(
        liveRegion: error,
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13,
            height: 1.5,
            color: error ? scheme.error : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
