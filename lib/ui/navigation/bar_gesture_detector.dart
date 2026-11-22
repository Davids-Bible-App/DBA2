import 'package:dba2/ui/navigation/bar_gesture_settings.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'bar_action_runner.dart';

/// Wraps a bar and turns swipes / long press / double tap into
/// [BarAction]s, using whatever the user chose in [BarGestureSettings].
///
/// Swipes are tracked with a raw [Listener] (it never competes in the gesture
/// arena), so buttons inside the bar keep working
/// Long press and double tap use a normal GestureDetector;
/// buttons inside the bar still win their own taps.
class BarGestureDetector extends StatefulWidget {
  const BarGestureDetector({
    super.key,
    required this.side,
    required this.runner,
    required this.child,
  });

  final BarSide side;
  final BarActionRunner runner;
  final Widget child;

  @override
  State<BarGestureDetector> createState() => _BarGestureDetectorState();
}

class _BarGestureDetectorState extends State<BarGestureDetector> {
  static const double _minSwipe =
      40; // logical px travelled in the right direction
  static const Duration _maxSwipeTime = Duration(milliseconds: 700);

  final Map<int, Offset> _start = {};
  final Map<int, Offset> _last = {};
  final Set<int> _active = {};
  final Stopwatch _clock = Stopwatch();
  int _maxPointers = 0;

  void _fire(BarGesture gesture) {
    final action = context.read<BarGestureSettings>().actionFor(
      widget.side,
      gesture,
    );
    if (action == BarAction.none) return;
    HapticFeedback.selectionClick();
    widget.runner.run(context, action);
  }

  void _reset() {
    _start.clear();
    _last.clear();
    _active.clear();
    _clock
      ..stop()
      ..reset();
    _maxPointers = 0;
  }

  void _onDown(PointerDownEvent e) {
    if (_active.isEmpty) {
      _reset();
      _clock.start();
    }
    _active.add(e.pointer);
    _start[e.pointer] = e.position;
    _last[e.pointer] = e.position;
    if (_active.length > _maxPointers) _maxPointers = _active.length;
  }

  void _onMove(PointerMoveEvent e) {
    if (_last.containsKey(e.pointer)) _last[e.pointer] = e.position;
  }

  void _onUp(PointerUpEvent e) {
    if (!_last.containsKey(e.pointer)) return;
    _last[e.pointer] = e.position;
    _active.remove(e.pointer);
    if (_active.isEmpty) {
      _evaluate();
      _reset();
    }
  }

  void _onCancel(PointerCancelEvent e) {
    _active.remove(e.pointer);
    if (_active.isEmpty) _reset();
  }

  void _evaluate() {
    // Only single-finger swipes now.
    if (_maxPointers != 1 || _start.isEmpty) return;
    if (_clock.elapsed > _maxSwipeTime) return;

    final id = _start.keys.first;
    final d = _last[id]! - _start[id]!;

    // Top bar swipes down (+dy), bottom bar swipes up (-dy).
    final sign = widget.side == BarSide.top ? 1.0 : -1.0;
    final along = d.dy * sign;

    // 1) Vertical swipe (the "main" one for this bar).
    if (along >= _minSwipe && d.dx.abs() <= along) {
      _fire(BarGesture.swipe);
      return;
    }

    // 2) Horizontal swipe, left or right.
    if (d.dx.abs() >= _minSwipe && d.dy.abs() < d.dx.abs()) {
      _fire(d.dx < 0 ? BarGesture.swipeLeft : BarGesture.swipeRight);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: _onCancel,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onDoubleTap: () => _fire(BarGesture.doubleTap),
        onLongPress: () => _fire(BarGesture.longPress),
        child: widget.child,
      ),
    );
  }
}
