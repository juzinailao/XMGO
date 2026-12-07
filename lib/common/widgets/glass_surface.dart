import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';

import '../glass_theme.dart';

const _glassChannel = MethodChannel('xmgo/glass');

/// Resolves native support once for this app and keeps older systems on Flutter.
class XmGlassHost extends StatefulWidget {
  const XmGlassHost({required this.child, super.key});

  final Widget child;

  @override
  State<XmGlassHost> createState() => _XmGlassHostState();
}

class _XmGlassHostState extends State<XmGlassHost> {
  bool _supported = false;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      unawaited(_detectSupport());
    }
  }

  Future<void> _detectSupport() async {
    try {
      final supported = await _glassChannel.invokeMethod<bool>('isSupported');
      if (mounted && supported == true) setState(() => _supported = true);
    } on MissingPluginException {
      // This Flutter host has no iOS bridge.
    } on PlatformException {
      // Keep the fallback if the platform probe fails.
    }
  }

  @override
  Widget build(BuildContext context) =>
      _GlassSupport(supported: _supported, child: widget.child);
}

class _GlassSupport extends InheritedWidget {
  const _GlassSupport({required this.supported, required super.child});

  final bool supported;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GlassSupport>()?.supported ??
      false;

  @override
  bool updateShouldNotify(_GlassSupport oldWidget) =>
      supported != oldWidget.supported;
}

class _NativeGlassParent extends InheritedWidget {
  const _NativeGlassParent({required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_NativeGlassParent>() != null;

  @override
  bool updateShouldNotify(_NativeGlassParent oldWidget) => false;
}

/// A glass background that leaves hit testing and layout with its Flutter child.
class XmGlassSurface extends StatelessWidget {
  const XmGlassSurface({
    required this.child,
    this.radius = GlassRadius.toolbar,
    this.level = GlassLevel.floating,
    this.allowNative = true,
    this.edgeDrawer = false,
    super.key,
  });

  final Widget child;
  final double radius;
  final GlassLevel level;
  final bool allowNative;
  final bool edgeDrawer;

  @override
  Widget build(BuildContext context) {
    final palette = GlassColorTokens(Theme.of(context).colorScheme);
    final highContrast = MediaQuery.highContrastOf(context);
    final insideNativeGlass = _NativeGlassParent.of(context);
    final materialLevel = insideNativeGlass ? GlassLevel.control : level;
    final useNative =
        allowNative &&
        !insideNativeGlass &&
        level != GlassLevel.control &&
        !highContrast &&
        _GlassSupport.of(context);
    final foreground = Material(type: MaterialType.transparency, child: child);

    if (useNative) {
      // Parent opacity/layer masks can disable UIGlassEffect. UIKit rounds its
      // own corners and only the foreground Flutter controls receive gestures.
      return Stack(
        clipBehavior: Clip.none,
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            // Extend the material beyond the physical edges of a push drawer.
            left: edgeDrawer ? -30 : 0,
            top: edgeDrawer ? -30 : 0,
            bottom: edgeDrawer ? -30 : 0,
            child: IgnorePointer(
              child: _NativeGlass(
                radius: radius,
                dark: palette.dark,
                edgeDrawer: edgeDrawer,
              ),
            ),
          ),
          _NativeGlassParent(child: foreground),
        ],
      );
    }
    final shape = edgeDrawer
        ? BorderRadius.zero
        : BorderRadius.circular(radius);
    final fill = DecoratedBox(
      decoration: BoxDecoration(
        color: highContrast ? palette.scheme.surfaceContainerHigh : null,
        gradient: highContrast
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(
                    palette.highlight.withValues(alpha: .11),
                    edgeDrawer
                        ? palette.drawerFill
                        : palette.top(materialLevel),
                  ),
                  edgeDrawer
                      ? palette.drawerFill.withValues(alpha: .65)
                      : palette.bottom(materialLevel),
                ],
              ),
      ),
      position: DecorationPosition.background,
      child: foreground,
    );
    final blur = materialLevel == GlassLevel.floating ? 20.0 : 12.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: materialLevel == GlassLevel.control
            ? const []
            : [
                BoxShadow(
                  color: palette.shadow,
                  blurRadius: 19,
                  offset: const Offset(0, 5),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: shape,
            border: edgeDrawer
                ? Border(right: BorderSide(color: palette.edge))
                : Border.fromBorderSide(BorderSide(color: palette.edge)),
          ),
          child: highContrast || materialLevel == GlassLevel.control
              ? fill
              : BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                  child: fill,
                ),
        ),
      ),
    );
  }
}

class _NativeGlass extends StatefulWidget {
  const _NativeGlass({
    required this.radius,
    required this.dark,
    required this.edgeDrawer,
  });

  final double radius;
  final bool dark;
  final bool edgeDrawer;

  @override
  State<_NativeGlass> createState() => _NativeGlassState();
}

class _NativeGlassState extends State<_NativeGlass> {
  MethodChannel? _channel;

  Map<String, Object> get _style => {
    'radius': widget.radius,
    'dark': widget.dark,
    'edgeDrawer': widget.edgeDrawer,
  };

  @override
  void didUpdateWidget(_NativeGlass oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.radius != oldWidget.radius ||
        widget.dark != oldWidget.dark ||
        widget.edgeDrawer != oldWidget.edgeDrawer) {
      unawaited(_update());
    }
  }

  Future<void> _update() async {
    try {
      await _channel?.invokeMethod<void>('update', _style);
    } on MissingPluginException {
      // The platform view can disappear before a queued update is delivered.
    }
  }

  @override
  Widget build(BuildContext context) => UiKitView(
    viewType: 'xmgo/glass',
    layoutDirection: Directionality.of(context),
    hitTestBehavior: PlatformViewHitTestBehavior.transparent,
    creationParams: _style,
    creationParamsCodec: const StandardMessageCodec(),
    onPlatformViewCreated: (id) {
      _channel = MethodChannel('xmgo/glass/$id');
      unawaited(_update());
    },
  );
}
