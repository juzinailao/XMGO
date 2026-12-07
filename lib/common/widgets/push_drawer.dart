import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../glass_theme.dart';

class PushDrawer extends StatefulWidget {
  const PushDrawer({required this.page, required this.drawer, super.key});

  final Widget page;
  final WidgetBuilder drawer;

  static PushDrawerState of(BuildContext context) =>
      context.findAncestorStateOfType<PushDrawerState>()!;

  @override
  State<PushDrawer> createState() => PushDrawerState();
}

class PushDrawerState extends State<PushDrawer>
    with SingleTickerProviderStateMixin {
  late final _progress = AnimationController(vsync: this)
    ..addStatusListener(_statusChanged);
  bool _visible = false;
  bool _dragWasOpen = false;
  bool _dragging = false;

  void _statusChanged(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && _visible) {
      setState(() => _visible = false);
    }
  }

  void _show() {
    if (_visible) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _visible = true);
  }

  void open() => _settle(true);
  void close() => _settle(false);

  void _settle(bool open) {
    if (open) _show();
    final target = open ? 1.0 : 0.0;
    final distance = (target - _progress.value).abs();
    if (distance < .002 || MediaQuery.disableAnimationsOf(context)) {
      _progress.value = target;
      if (!open && _visible) setState(() => _visible = false);
      return;
    }
    final duration = Duration(milliseconds: (120 + 150 * distance).round());
    if (open) {
      _progress.animateTo(
        target,
        duration: duration,
        curve: Curves.easeOutCubic,
      );
    } else {
      _progress.animateBack(
        target,
        duration: duration,
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final overlay = theme.brightness == Brightness.dark
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark;
    return PopScope(
      canPop: !_visible,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _visible) close();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlay.copyWith(statusBarColor: Colors.transparent),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = math.min(constraints.maxWidth * .835, 420.0);
            return RawGestureDetector(
              excludeFromSemantics: true,
              gestures: <Type, GestureRecognizerFactory>{
                _DrawerDragRecognizer:
                    GestureRecognizerFactoryWithHandlers<_DrawerDragRecognizer>(
                      _DrawerDragRecognizer.new,
                      (recognizer) => recognizer
                        ..enableFullWidth = _visible
                        ..dragStartBehavior = DragStartBehavior.down
                        ..onStart = (_) {
                          _dragWasOpen = _progress.value > .5;
                          _dragging = true;
                          _progress.stop();
                        }
                        ..onUpdate = (details) {
                          final next =
                              (_progress.value + details.primaryDelta! / width)
                                  .clamp(0.0, 1.0);
                          if (next > 0) _show();
                          _progress.value = next;
                        }
                        ..onEnd = (details) {
                          _dragging = false;
                          final speed = details.primaryVelocity ?? 0;
                          _settle(
                            (_progress.value +
                                    (speed / 2800).clamp(-.22, .22)) >=
                                .5,
                          );
                        }
                        ..onCancel = () {
                          if (!_dragging) return;
                          _dragging = false;
                          _settle(_dragWasOpen);
                        },
                    ),
              },
              child: AnimatedBuilder(
                animation: _progress,
                builder: (context, _) {
                  final distance = width * _progress.value;
                  return ColoredBox(
                    color: theme.scaffoldBackgroundColor,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Transform.translate(
                            key: const ValueKey('shellPageOffset'),
                            offset: Offset(distance, 0),
                            child: ExcludeFocus(
                              excluding: _visible,
                              child: ExcludeSemantics(
                                excluding: _visible,
                                child: IgnorePointer(
                                  ignoring: _visible,
                                  child: widget.page,
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (_visible) ...[
                          Positioned.fill(
                            child: Semantics(
                              label: '关闭侧栏',
                              button: true,
                              child: GestureDetector(
                                key: const ValueKey('drawerBackdrop'),
                                onTap: close,
                                behavior: HitTestBehavior.opaque,
                                child: ColoredBox(
                                  color: GlassColorTokens(theme.colorScheme)
                                      .scrim
                                      .withValues(alpha: _progress.value * .42),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            top: 0,
                            bottom: 0,
                            width: width,
                            child: Transform.translate(
                              key: const ValueKey('drawerPanelOffset'),
                              offset: Offset(distance - width, 0),
                              child: Stack(
                                fit: StackFit.expand,
                                clipBehavior: Clip.none,
                                children: [
                                  const _DrawerLight(),
                                  Shortcuts(
                                    shortcuts: const {
                                      SingleActivator(
                                        LogicalKeyboardKey.escape,
                                      ): DismissIntent(),
                                    },
                                    child: Actions(
                                      actions: {
                                        DismissIntent:
                                            CallbackAction<DismissIntent>(
                                              onInvoke: (_) {
                                                close();
                                                return null;
                                              },
                                            ),
                                      },
                                      child: FocusScope(
                                        autofocus: true,
                                        child: Semantics(
                                          scopesRoute: true,
                                          namesRoute: true,
                                          label: '账号和设置',
                                          explicitChildNodes: true,
                                          child: widget.drawer(context),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            );
          },
        ),
      ),
    );
  }
}

class _DrawerDragRecognizer extends HorizontalDragGestureRecognizer {
  bool enableFullWidth = false;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      (enableFullWidth || event.localPosition.dx <= 28) &&
      super.isPointerAllowed(event);
}

/// Supplies diffuse color where the page has moved out from beneath the glass.
class _DrawerLight extends StatelessWidget {
  const _DrawerLight();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          gradient: LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [
              Color.alphaBlend(
                const Color(0xFF587DA1).withValues(alpha: dark ? .39 : .29),
                colors.surface,
              ),
              colors.surface,
              Color.alphaBlend(
                colors.primary.withValues(alpha: dark ? .19 : .14),
                colors.surface,
              ),
            ],
            stops: const [0, .53, 1],
          ),
        ),
      ),
    );
  }
}
