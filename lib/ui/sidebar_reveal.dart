import 'dart:math' as math;

import 'package:dba2/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:dba2/ui/widgets/overlay_lock.dart';

enum SidebarSide { left, right }

class SidebarReveal extends StatefulWidget {
  const SidebarReveal({
    super.key,
    required this.child,
    this.leftSidebar,
    this.rightSidebar,
    this.openFraction = 0.85,
    this.dragZoneWidth = 50,
    this.sidebarSpeedFactor = 1 / 3,
    this.showHint = false,
    this.dragZoneTopInset = kToolbarHeight,
    this.dragZoneBottomInset = 0,

    this.fadeIn = false,
    this.fadeStartOpacity = 0.3,
    this.fadeEndOpacity = 1.0,
  });

  final Widget child;
  final Widget? leftSidebar;
  final Widget? rightSidebar;
  final double openFraction;
  final double dragZoneWidth; // clamped to 50
  final double sidebarSpeedFactor;
  final bool showHint;
  final double dragZoneTopInset;
  final double dragZoneBottomInset;

  final bool fadeIn;
  final double fadeStartOpacity; // opacity when the sidebar starts to open
  final double fadeEndOpacity; // opacity when fully open

  static SidebarRevealState of(BuildContext context) {
    final state = context.findAncestorStateOfType<SidebarRevealState>();
    assert(state != null, 'No SidebarReveal found in context');
    return state!;
  }

  @override
  State<SidebarReveal> createState() => SidebarRevealState();
}

class SidebarRevealState extends State<SidebarReveal>
    with SingleTickerProviderStateMixin {
  // progress: 0 = closed, 1 = fully open. _side says which sidebar.
  late final AnimationController _controller;
  SidebarSide _side = SidebarSide.left;
  SidebarSide? _dragSide;
  double _openWidth = 0;
  int _request = 0; // invalidates stale async sequences

  /// True while a sidebar is open or opening. Used by the Android back button.
  final ValueNotifier<bool> isOpen = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, value: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    isOpen.dispose();
    super.dispose();
  }

  double _dir(SidebarSide s) => s == SidebarSide.left ? 1.0 : -1.0;

  // ---- Public API ----
  void openLeft() => _open(SidebarSide.left);
  void openRight() => _open(SidebarSide.right);
  void close() {
    _request++;
    _animateTo(0);
  }

  void toggleLeft() => _toggle(SidebarSide.left);
  void toggleRight() => _toggle(SidebarSide.right);

  bool _isOpenOrOpening(SidebarSide s) =>
      _side == s && (_controller.value > 0.01) && _targetIsOpen;

  bool _targetIsOpen = false;

  void _toggle(SidebarSide s) {
    if (_isOpenOrOpening(s)) {
      close();
    } else {
      _open(s);
    }
  }

  Future<void> _open(SidebarSide s) async {
    // if (overlayLocks.value > 0) return;
    if (isSidebarLocked(left: s == SidebarSide.left)) return;
    final request = ++_request;
    if (_side != s && _controller.value > 0.001) {
      // Other sidebar is showing: glide back to center first.
      await _animateTo(0);
      if (request != _request || !mounted) return;
    }
    if (_side != s) setState(() => _side = s);
    await _animateTo(1);
  }

  void _hideKeyboard() {
    FocusManager.instance.primaryFocus?.unfocus();
    SystemChannels.textInput.invokeMethod(
      'TextInput.hide',
    ); // stubborn Android keyboards
  }

  TickerFuture _animateTo(double target) {
    _targetIsOpen = target == 1;
    isOpen.value = target == 1;
    if (target == 0 && _controller.value > 0.01) {
      _hideKeyboard();
    }
    final remaining = (target - _controller.value).abs();
    if (remaining < 0.001) {
      _controller.value = target;
      return TickerFuture.complete();
    }
    return _controller.animateTo(
      target,
      duration: Duration(
        milliseconds: (320 * remaining).clamp(120.0, 320.0).round(),
      ),
      curve: Curves.easeOutCubic,
    );
  }

  // ---- Shared drag logic ----
  void _onDragStart(SidebarSide s) {
    // if (overlayLocks.value > 0) return;
    if (isSidebarLocked(left: s == SidebarSide.left)) return;
    // Ignore a grab on the far strip while the other sidebar is open.
    if (_controller.value > 0.01 && _side != s) {
      _dragSide = null;
      return;
    }
    _request++;
    _controller.stop();
    _dragSide = s;
    _hideKeyboard();
    if (_side != s) setState(() => _side = s);
  }

  void _onDragUpdate(SidebarSide s, DragUpdateDetails d) {
    if (_dragSide != s || _openWidth == 0) return;
    _controller.value = (_controller.value + d.delta.dx * _dir(s) / _openWidth)
        .clamp(0.0, 1.0);
  }

  void _onDragEnd(SidebarSide s, DragEndDetails d) {
    if (_dragSide != s) return;
    _dragSide = null;
    final velocity = (d.primaryVelocity ?? 0) * _dir(s); // + = opening
    final open = velocity.abs() > 300 ? velocity > 0 : _controller.value > 0.5;
    _animateTo(open ? 1 : 0);
  }

  void _onDragCancel(SidebarSide s) {
    if (_dragSide != s) return;
    _dragSide = null;
    _animateTo(_controller.value > 0.5 ? 1 : 0);
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyB, control: true):
              toggleLeft,
          const SingleActivator(
            LogicalKeyboardKey.keyB,
            control: true,
            shift: true,
          ): toggleRight,
          const SingleActivator(LogicalKeyboardKey.escape): close,
        },
        child: LayoutBuilder(builder: _buildLayers),
      ),
    );
  }

  Widget _buildLayers(BuildContext context, BoxConstraints constraints) {
    _openWidth = math.min(constraints.maxWidth * widget.openFraction, 500);
    final isWindows = defaultTargetPlatform == TargetPlatform.windows;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ColoredBox(
      color: isWindows ? Colors.black : Colors.transparent,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final p = _controller.value; // 0..1
          final dir = _dir(_side);
          final isOpen = p > 0.01;
          const shadowWidth = 12.0;

          return Stack(
            children: [
              if (widget.leftSidebar != null)
                _sidebar(SidebarSide.left, widget.leftSidebar!, p),
              if (widget.rightSidebar != null)
                _sidebar(SidebarSide.right, widget.rightSidebar!, p),

              Transform.translate(
                offset: Offset(p * _openWidth * dir, 0),
                child: RepaintBoundary(
                  child: SizedBox(
                    width: constraints.maxWidth,
                    height: constraints.maxHeight,
                    child: Stack(
                      clipBehavior: Clip.none, // lets the shadow sit outside
                      children: [
                        Positioned.fill(
                          child: AbsorbPointer(
                            absorbing: isOpen,
                            child: widget.child,
                          ),
                        ),
                        Positioned.fill(
                          child: IgnorePointer(
                            ignoring: !isOpen,
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onTap: close,
                            ),
                          ),
                        ),
                        if (widget.leftSidebar != null)
                          _edgeStrip(SidebarSide.left),
                        if (widget.rightSidebar != null)
                          _edgeStrip(SidebarSide.right),

                        // Cheap replacement for the blurred BoxShadow.
                        Positioned(
                          key: const ValueKey('edge-shadow'),
                          top: 0,
                          bottom: 0,
                          left: dir > 0 ? -shadowWidth : null,
                          right: dir < 0 ? -shadowWidth : null,
                          width: shadowWidth,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: dir > 0
                                      ? Alignment.centerLeft
                                      : Alignment.centerRight,
                                  end: dir > 0
                                      ? Alignment.centerRight
                                      : Alignment.centerLeft,
                                  colors: isDark
                                      ? [
                                          Color(0x00000000),
                                          Color(0x40000000),
                                        ]
                                      : [
                                          Color(0x00000000),
                                          Color(0x20000000),
                                        ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _sidebar(SidebarSide side, Widget content, double p) {
    final isLeft = side == SidebarSide.left;
    final show = _side == side && p > 0;

    // Parallax: the sidebar travels slower than the app.
    final slack = (1 - p) * _openWidth * widget.sidebarSpeedFactor;

    final opacity = widget.fadeIn
        ? (widget.fadeStartOpacity +
                  (widget.fadeEndOpacity - widget.fadeStartOpacity) * p)
              .clamp(0.0, 1.0)
        : 1.0;

    return Positioned(
      key: ValueKey(isLeft ? 'left-sidebar' : 'right-sidebar'),
      left: isLeft ? 0 : null,
      right: isLeft ? null : 0,
      top: 0,
      bottom: 0,
      width: _openWidth,
      child: TickerMode(
        enabled: isLeft ? show : true, // same behaviour as before
        child: Offstage(
          offstage: !show,
          child: Transform.translate(
            offset: Offset(isLeft ? -slack : slack, 0),
            child: Stack(
              fit: StackFit.expand,
              children: [
                RepaintBoundary(child: content),
                // Fade effect without the Opacity widget.
                IgnorePointer(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 1 - opacity),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _edgeStrip(SidebarSide side) {
    final width = widget.dragZoneWidth.clamp(0.0, 50.0);
    return Positioned(
      key: ValueKey('strip-$side'),
      left: side == SidebarSide.left ? 0 : null,
      right: side == SidebarSide.right ? 0 : null,
      top: widget.dragZoneTopInset,
      bottom: widget.dragZoneBottomInset,
      width: width,
      child: ListenableBuilder(
        listenable: overlayLockChanges,
        builder: (_, child) => IgnorePointer(
          ignoring: isSidebarLocked(left: side == SidebarSide.left),
          child: child,
        ),
        child: MouseRegion(
          cursor: SystemMouseCursors.basic,
          opaque: false,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragStart: (_) => _onDragStart(side),
            onHorizontalDragUpdate: (d) => _onDragUpdate(side, d),
            onHorizontalDragEnd: (d) => _onDragEnd(side, d),
            onHorizontalDragCancel: () => _onDragCancel(side),
            child: widget.showHint
                ? const _DragHint()
                : const SizedBox.expand(),
          ),
        ),
      ),
    );
  }
}

class _DragHint extends StatelessWidget {
  const _DragHint();

  @override
  Widget build(BuildContext context) {
    final color = context.colorScheme.onSurface.withValues(alpha: 0.35);

    return IgnorePointer(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.only(top: kToolbarHeight + 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.swap_horiz, size: 28, color: color),
              const SizedBox(height: 8),
              for (final letter in 'DRAG'.split(''))
                Text(
                  letter,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.4,
                    letterSpacing: 1,
                    color: color,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
